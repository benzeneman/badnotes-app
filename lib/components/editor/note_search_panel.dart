import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:badnotes/components/editor/handwriting_ocr.dart';
import 'package:badnotes/components/theming/apple_ui.dart';
import 'package:badnotes/components/theming/badnotes_theme.dart';
import 'package:badnotes/components/theming/badnotes_tokens.dart';
import 'package:badnotes/components/ui/bn_controls.dart';
import 'package:badnotes/data/editor/page.dart';
import 'package:badnotes/components/ui/ui.dart';
import 'package:badnotes/pages/home/search.dart' show PageChip, markedSpans;

/// One place a search term was found.
class const SearchHit({
  required final int pageIndex,
  required final String source,
  required final String snippet,
  required final int matchStart,
  required final int matchLength,

  /// On the page: the handwritten line it was read from. Null for typed and
  /// pdf text.
  final Rect? bounds,

  /// The matched words' part of [bounds].
  final Rect? word,
});

/// Finds every case-insensitive match of [query] in [pages], where each page
/// maps a source (like "PDF") to its text. Line breaks count as spaces, so a
/// phrase split over two lines of a pdf is still found.
List<SearchHit> findInPages(List<Map<String, String>> pages, String query) {
  const maxHits = 5000, before = 30, after = 50;
  final q = query.trim().replaceAll(RegExp(r'\s+'), ' ');
  final hits = <SearchHit>[];
  if (q.isEmpty) return hits;
  final pattern = RegExp(RegExp.escape(q), caseSensitive: false);
  for (final (pageIndex, sources) in pages.indexed) {
    for (final MapEntry(key: source, value: text) in sources.entries) {
      final flat = text.replaceAll(RegExp(r'\s+'), ' ');
      for (final match in pattern.allMatches(flat)) {
        if (hits.length == maxHits) return hits;
        final start = max(0, match.start - before);
        hits.add(
          SearchHit(
            pageIndex: pageIndex,
            source: source,
            snippet: flat.substring(start, min(flat.length, match.end + after)),
            matchStart: match.start - start,
            matchLength: match.end - match.start,
          ),
        );
      }
    }
  }
  return hits;
}

/// Every match of [query] in [pages], page by page: each handwritten line
/// with it in any reading (with where the line is), then typed and pdf text.
List<SearchHit> searchNote(List<OcrPage> pages, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final texts = findInPages([
    for (final page in pages) {'Text': page.typed, 'PDF': page.pdf},
  ], query);
  return [
    for (final (i, page) in pages.indexed) ...[
      for (final line in page.lines) ?_handwritingHit(i, line, q),
      for (final hit in texts)
        if (hit.pageIndex == i) hit,
    ],
  ];
}

SearchHit? _handwritingHit(int pageIndex, OcrLine line, String q) {
  for (final read in line.texts) {
    if (read.isEmpty || !matchesQuery(read, q)) continue;
    // matched with a misread letter: the whole line
    var at = read.toLowerCase().indexOf(q);
    final length = at < 0 ? read.length : q.length;
    if (at < 0) at = 0;
    // ponytail: the word's place guessed from its letters' share of the
    // line; per-word stroke bounds in the index if it's visibly off
    final r = line.rect;
    return SearchHit(
      pageIndex: pageIndex,
      source: 'Handwriting',
      snippet: read,
      matchStart: at,
      matchLength: length,
      bounds: r,
      word: Rect.fromLTRB(
        r.left + r.width * at / read.length,
        r.top,
        r.left + r.width * (at + length) / read.length,
        r.bottom,
      ),
    );
  }
  return null;
}

/// The open note's search, as home's: a card dropped from the top with the
/// query, a chip per kind of text, and the results page by page. Picking
/// one closes it and goes there ([onPick]); the editor then shows a small
/// bar to step through the rest.
class NoteSearchPanel extends StatefulWidget {
  const new({
    super.key,
    required this.texts,
    required this.pages,
    required this.onPick,
    required this.chooseLanguages,
    this.initialQuery = '',
    this.hasPdf = false,
    this.initialSelected = 0,
  });

  /// Each page's text. Can give newer text more than once.
  final Stream<List<OcrPage>> Function() texts;

  /// The note's pages, to show handwriting results' ink.
  final List<EditorPage> pages;

  /// A result picked: every result shown, which one, and the query.
  final void Function(List<SearchHit> hits, int index, String query) onPick;

  /// Lets the user change the handwriting languages. Then the texts are read
  /// again.
  final Future<void> Function() chooseLanguages;

  final String initialQuery;

  /// The note has a PDF in it.
  final bool hasPdf;
  final int initialSelected;

  @override
  State<NoteSearchPanel> createState() => _NoteSearchPanelState();
}

class _NoteSearchPanelState extends State<NoteSearchPanel> {
  late var _texts = widget.texts();
  late var _query = widget.initialQuery;
  late final _controller = TextEditingController(text: widget.initialQuery);
  late var _selected = widget.initialSelected;

  /// The source shown, or null for all.
  String? _kind;

  static const _chips = {
    'Handwriting': 'Handwriting',
    'Text': 'Typed',
    'PDF': 'PDF text',
  };

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _chooseLanguages() async {
    await widget.chooseLanguages();
    if (mounted) setState(() => _texts = widget.texts());
  }

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final size = MediaQuery.sizeOf(context);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          MediaQuery.paddingOf(context).top + 64,
          12,
          16,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 720,
            maxHeight: size.height - 100,
          ),
          child: BnPopover(
            padding: EdgeInsets.zero,
            child: StreamBuilder(
              stream: _texts,
              builder: (context, snapshot) {
                final all = searchNote(snapshot.data ?? const [], _query);
                final counts = <String, int>{};
                for (final hit in all) {
                  counts[hit.source] = (counts[hit.source] ?? 0) + 1;
                }
                final hits = [
                  for (final hit in all)
                    if (_kind == null || hit.source == _kind) hit,
                ];
                // page by page: where each page's hits start, and how many
                final groups = <(int, int)>[];
                for (final (i, hit) in hits.indexed) {
                  if (i == 0 || hits[i - 1].pageIndex != hit.pageIndex) {
                    groups.add((i, 1));
                  } else {
                    groups.last = (groups.last.$1, groups.last.$2 + 1);
                  }
                }
                final loading =
                    snapshot.connectionState != ConnectionState.done;
                // read to the end and not a word: a scan, only pictures
                final pdfEmpty =
                    !loading &&
                    widget.hasPdf &&
                    (snapshot.data ?? const []).every((p) => p.pdf.isEmpty);
                final q = _query.trim().toLowerCase();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: .stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 8, 10),
                      child: Row(
                        children: [
                          Icon(BnIcons.search, size: 20, color: colors.text),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _controller,
                              autofocus: true,
                              onChanged: (query) => setState(() {
                                _query = query;
                                _kind = null;
                                _selected = 0;
                              }),
                              style: BnType.body.copyWith(
                                color: colors.text,
                                fontSize: 18,
                              ),
                              decoration: InputDecoration(
                                filled: false,
                                isCollapsed: true,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                hintText: 'Search this note and its PDF',
                                hintStyle: BnType.body.copyWith(
                                  color: colors.faint,
                                  fontSize: 18,
                                ),
                              ),
                            ),
                          ),
                          Builder(
                            builder: (context) => IconButton(
                              tooltip: 'More',
                              icon: const Icon(Icons.more_horiz),
                              onPressed: () => showAppleMenu(
                                context,
                                anchor: rectOf(context),
                                entries: [
                                  AppleMenuItem(
                                    'Handwriting languages',
                                    icon: Icons.translate,
                                    onTap: _chooseLanguages,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Cancel'),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 1,
                      child: ColoredBox(color: colors.divider),
                    ),
                    if (loading) const LinearProgressIndicator(minHeight: 2),
                    if (all.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            BnChip(
                              label: 'All',
                              selected: _kind == null,
                              onTap: () => setState(() {
                                _kind = null;
                                _selected = 0;
                              }),
                            ),
                            for (final MapEntry(key: source, value: label)
                                in _chips.entries)
                              if (counts[source] != null)
                                BnChip(
                                  label: label,
                                  selected: _kind == source,
                                  onTap: () => setState(() {
                                    _kind = source;
                                    _selected = 0;
                                  }),
                                ),
                          ],
                        ),
                      ),
                    if (hits.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${hits.length} '
                                'match${hits.length == 1 ? '' : 'es'}',
                                style: BnType.caption.copyWith(
                                  color: colors.muted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              '${groups.length} '
                              'page${groups.length == 1 ? '' : 's'}',
                              style: BnType.caption.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    Flexible(
                      child: hits.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 40,
                              ),
                              child: Text(
                                q.isEmpty
                                    ? 'Type to search this notebook'
                                    : loading
                                    ? 'Searching… (reading the PDF)'
                                    : 'Nothing found for “${_query.trim()}”'
                                          '${pdfEmpty ? '\n\nThis PDF has no text in it '
                                                    '(a scan or pictures), so its '
                                                    'words can\'t be searched yet.' : ''}',
                                textAlign: TextAlign.center,
                                style: BnType.body.copyWith(
                                  color: colors.muted,
                                ),
                              ),
                            )
                          // built as it scrolls: 1000s of matches stay quick
                          : ListView.builder(
                              shrinkWrap: true,
                              padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                              itemCount: groups.length,
                              itemBuilder: (context, g) => _PageGroup(
                                hits: hits,
                                from: groups[g].$1,
                                count: groups[g].$2,
                                query: q,
                                selected: _selected,
                                onTap: (i) {
                                  Navigator.pop(context);
                                  widget.onPick(hits, i, _query.trim());
                                },
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// A page's results: its number, up to three matched lines, how many more
/// there are on it, and the count.
class _PageGroup extends StatelessWidget {
  const new({
    required this.hits,
    required this.from,
    required this.count,
    required this.query,
    required this.selected,
    required this.onTap,
  });

  final List<SearchHit> hits;
  final int from, count, selected;
  final String query;
  final void Function(int index) onTap;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PageChip(hits[from].pageIndex),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: .stretch,
              children: [
                for (var i = from; i < from + min(count, 3); i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Material(
                      color: i == selected
                          ? const Color(0xFFFFE9C2)
                          : colors.sunkenSoft,
                      shape: RoundedRectangleBorder(
                        borderRadius: const BorderRadius.all(
                          Radius.circular(8),
                        ),
                        side: i == selected
                            ? const BorderSide(color: Color(0xFFFFB547))
                            : BorderSide.none,
                      ),
                      child: InkWell(
                        borderRadius: const BorderRadius.all(Radius.circular(8)),
                        onTap: () => onTap(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Text.rich(
                            TextSpan(
                              style: BnType.caption.copyWith(
                                color: colors.text2,
                              ),
                              children: markedSpans(
                                hits[i].snippet,
                                query,
                                colors,
                              ),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (count > 3)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => onTap(from + 3),
                      child: Text('+${count - 3} more on this page'),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '$count',
              style: BnType.caption.copyWith(color: colors.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// The small bar over the page while going through a search's results: the
/// query, which result of how many, up and down, the list again, and close.
class SearchPill extends StatelessWidget {
  const new({
    super.key,
    required this.query,
    required this.index,
    required this.total,
    required this.onStep,
    required this.onList,
    required this.onClose,
  });

  final String query;
  final int index, total;
  final void Function(int by) onStep;
  final VoidCallback onList, onClose;

  @override
  Widget build(BuildContext context) {
    Widget button(IconData icon, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(backgroundColor: const Color(0x1FFFFFFF)),
      icon: Icon(icon, size: 18, color: Colors.white),
    );
    return Material(
      color: const Color(0xFF1C1C1E),
      shape: const StadiumBorder(),
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            GestureDetector(
              onTap: onList,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  '$query · ${index + 1} / $total',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BnType.caption.copyWith(color: Colors.white),
                ),
              ),
            ),
            const SizedBox(width: 4),
            button(Icons.keyboard_arrow_up, 'Previous', () => onStep(-1)),
            button(Icons.keyboard_arrow_down, 'Next', () => onStep(1)),
            button(Icons.list, 'All results', onList),
            button(Icons.close, 'Close search', onClose),
          ],
        ),
      ),
    );
  }
}
