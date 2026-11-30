import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:badnotes/components/editor/handwriting_ocr.dart';
import 'package:badnotes/components/home/folder_info.dart';
import 'package:badnotes/components/home/home_actions.dart';
import 'package:badnotes/components/home/home_shell.dart';
import 'package:badnotes/components/home/quick_board.dart';
import 'package:badnotes/components/home/quick_board_view.dart';
import 'package:badnotes/components/theming/badnotes_theme.dart';
import 'package:badnotes/components/ui/ui.dart';
import 'package:badnotes/data/locks.dart';
import 'package:badnotes/data/file_manager/file_manager.dart';
import 'package:badnotes/data/prefs.dart';
import 'package:badnotes/pages/editor/editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:badnotes/data/routes.dart';

/// A note's name and its recognized handwriting, page by page.
class SearchDoc {
  const new(
    this.path,
    this.pages,
    this.modified, {
    this.shown = const [],
    this.ocr = const [],
  });

  final String path;

  /// Each page's words to search, every reading of the handwriting.
  final List<String> pages;

  /// Each page's words as shown, the best reading only.
  final List<String> shown;

  /// Each page's read handwriting with where each line is, to ring a match
  /// on the page's picture.
  final List<OcrPage> ocr;
  final DateTime modified;

  String get name => noteName(path);
}

/// Every note's name and handwriting, read off the UI thread the first time
/// search opens, and again after notes change (design §7.4).
abstract final class SearchIndex {
  static Future<List<SearchDoc>>? _docs;
  static StreamSubscription<FileOperation>? _changes;

  static Future<List<SearchDoc>> get docs {
    _changes ??= FileManager.fileWriteStream.stream.listen((event) {
      // a note or its handwriting changed: read again next time
      if (!event.isNoteAsset) _docs = null;
    });
    if (!_listening) {
      _listening = true;
      HandwritingOcr.written.addListener(() => _docs = null);
    }
    return _docs ??= _build();
  }

  static var _listening = false;

  static Future<List<SearchDoc>> _build() async {
    final files = [
      for (final f in await FileManager.getAllFiles())
        if (isVisiblePath(f)) f,
    ];
    final root = FileManager.documentsDirectory;
    final extension = Editor.extension;
    return Isolate.run(() {
      final docs = <SearchDoc>[];
      for (final path in files) {
        // each page's handwriting, typed text and PDF text; older notes
        // only had their handwriting, in a text file
        final index = File('$root$path.ocr.json');
        final old = File('$root$path.ocr.txt');
        final read = index.existsSync()
            ? HandwritingOcr.parseIndex(index.readAsStringSync())
            : const <OcrPage>[];
        final pages = index.existsSync()
            ? [for (final page in read) page.searchText]
            : old.existsSync()
            ? old.readAsStringSync().split('\n\n')
            : const <String>[];
        final note = File('$root$path$extension');
        docs.add(
          SearchDoc(
            path,
            pages,
            note.existsSync() ? note.lastModifiedSync() : DateTime(0),
            shown: [for (final page in read) page.previewText],
            ocr: read,
          ),
        );
      }
      return docs;
    });
  }
}

/// Opens the search across all notes (design N08).
void openHomeSearch(BuildContext context) {
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close search',
    barrierColor: BadNotesColors.of(context).scrim,
    transitionDuration: BnMotion.normal,
    // on phones the keyboard covers the lower half: the results end above it
    pageBuilder: (context, _, _) =>
        const BnAboveKeyboard(child: _SearchPanel()),
    transitionBuilder: (context, animation, _, child) =>
        bnPopIn(context, animation, child, alignment: Alignment.topCenter),
  );
}

enum _Kind { all, notebooks, folders, handwriting, pins }

/// How often [q] is in [text] (lowercase), at least once: a misread letter
/// still matched.
int _count(String text, String q) =>
    max(1, q.allMatches(text.toLowerCase()).length);

class _SearchPanel extends HookWidget {
  const _SearchPanel();

  static void _remember(String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    stows.recentSearches.value = [
      q,
      for (final r in stows.recentSearches.value)
        if (r.toLowerCase() != q.toLowerCase()) r,
    ].take(8).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final controller = useTextEditingController();
    final query = useState('');
    final kind = useState(_Kind.all);
    // read again when a note's writing has just been read, search open or not
    final written = useValueListenable(HandwritingOcr.written);
    final docs = useFuture(useMemoized(() => SearchIndex.docs, [written]));
    useEffect(() {
      QuickBoard.load();
      return null;
    }, const []);
    final board = useValueListenable(QuickBoard.items);
    final recent = useValueListenable(stows.recentSearches);
    // typing settles for a moment before searching
    final searched = useState('');
    useEffect(() {
      final timer = Timer(
        const Duration(milliseconds: 150),
        () => searched.value = query.value.trim().toLowerCase(),
      );
      return timer.cancel;
    }, [query.value]);

    final q = searched.value;
    // inside notes: each notebook once, with the pages it was found on
    final inNotes = <(SearchDoc, List<(int, String, int)>)>[];
    final notebooks = <SearchDoc>[];
    final folders = <String>{};
    if (q.isNotEmpty) {
      for (final doc in docs.data ?? const <SearchDoc>[]) {
        // locked notebooks, and those in locked folders, stay out of search
        if (NoteLocks.isProtected(doc.path)) continue;
        if (doc.name.toLowerCase().contains(q)) notebooks.add(doc);
        // the folders it's in, by their own name
        final parts = doc.path.split('/')..removeLast();
        for (var i = 1; i < parts.length; i++) {
          if (parts[i].toLowerCase().contains(q)) {
            folders.add(parts.sublist(0, i + 1).join('/'));
          }
        }
        final found = <(int, String, int)>[];
        for (final (i, text) in doc.pages.indexed) {
          // a misread letter in the handwriting still matches
          if (matchesQuery(text, q)) {
            final ocr = i < doc.ocr.length ? doc.ocr[i] : null;
            found.add((i, _matchedLine(ocr, doc, i, q), _count(text, q)));
          }
        }
        if (found.isNotEmpty) inNotes.add((doc, found));
      }
      inNotes.sort((a, b) => b.$1.modified.compareTo(a.$1.modified));
    }
    final pins = q.isEmpty
        ? const <BoardItem>[]
        : [
            for (final item in board)
              if ([
                item.text,
                for (final c in item.checklist) c.text,
                ...item.labels,
              ].any((t) => t.toLowerCase().contains(q)))
                item,
          ];
    final matches = inNotes.fold(0, (n, e) => n + e.$2.fold(0, (m, p) => m + p.$3));
    final total = inNotes.length + notebooks.length + folders.length + pins.length;

    void open(String path, {int? page}) {
      _remember(query.value);
      if (page != null) {
        Editor.openAtPage[path] = page;
        Editor.searchOnOpen[path] = query.value.trim();
      }
      Navigator.of(context).pop();
      openNote(context, path);
    }

    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 760;
    final show = kind.value;

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      child: Text(
        title.toUpperCase(),
        style: BnType.micro.copyWith(
          color: colors.muted,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );

    final results = q.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: ValueListenableBuilder(
              valueListenable: HandwritingOcr.progress,
              builder: (context, progress, _) => Text(
                [
                  docs.hasData
                      ? 'Type to search names, handwriting and text'
                      : 'Reading your notes…',
                  if (progress case (final done, final all))
                    'Reading handwriting in the background: $done of $all notes',
                  ?HandwritingOcr.modelStatus.value,
                ].join('\n'),
                textAlign: TextAlign.center,
                style: BnType.body.copyWith(color: colors.muted),
              ),
            ),
          )
        : total == 0
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Text(
              [
                'Nothing found for “${query.value.trim()}”',
                ?HandwritingOcr.modelStatus.value,
              ].join('\n\n'),
              textAlign: TextAlign.center,
              style: BnType.body.copyWith(color: colors.muted),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (folders.isNotEmpty &&
                  (show == _Kind.all || show == _Kind.folders)) ...[
                section('Folders'),
                for (final f in folders.take(20))
                  BnMenuRow(
                    icon: BnIcons.folder,
                    label: f.split('/').last,
                    trailingText: f.split('/').length > 2
                        ? 'in ${f.split('/').sublist(1, f.split('/').length - 1).join(' › ')}'
                        : 'Desk',
                    onTap: () {
                      _remember(query.value);
                      Navigator.of(context).pop();
                      context.go(HomeRoutes.browseFilePath(f));
                    },
                  ),
                const SizedBox(height: 18),
              ],
              if (notebooks.isNotEmpty &&
                  (show == _Kind.all || show == _Kind.notebooks)) ...[
                section('Notebooks'),
                for (final doc in notebooks.take(20))
                  BnMenuRow(
                    icon: BnIcons.notebook,
                    label: doc.name,
                    trailingText: [
                      _where(doc.path),
                      homeMeta(doc.modified),
                    ].join(' · '),
                    onTap: () => open(doc.path),
                  ),
                const SizedBox(height: 18),
              ],
              if (inNotes.isNotEmpty &&
                  (show == _Kind.all || show == _Kind.handwriting)) ...[
                section('Inside notes · $matches matches in ${inNotes.length} notebooks'),
                // ponytail: first 30 notebooks; a "more" if anyone has more hits
                for (final (doc, found) in inNotes.take(30))
                  _NotebookHits(
                    key: ValueKey(doc.path),
                    doc: doc,
                    found: found,
                    query: q,
                    onPage: (page) => open(doc.path, page: page),
                  ),
                const SizedBox(height: 18),
              ],
              if (pins.isNotEmpty &&
                  (show == _Kind.all || show == _Kind.pins)) ...[
                section('Quick notes'),
                for (final item in pins)
                  BnMenuRow(
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: item.paper,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(6),
                        ),
                      ),
                    ),
                    label: item.text.isEmpty
                        ? item.checklist.firstOrNull?.text ?? ''
                        : item.text,
                    trailingText: 'Pinned ${homeShortDate(item.createdAt)}',
                    onTap: () {
                      _remember(query.value);
                      Navigator.of(context).pop();
                      showQuickNote(context, item);
                    },
                  ),
              ],
            ],
          );

    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (recent.isNotEmpty) ...[
          section('Recent searches'),
          for (final r in recent)
            BnMenuRow(
              icon: BnIcons.recent,
              label: r,
              onTap: () {
                controller.text = r;
                query.value = r;
              },
            ),
          const SizedBox(height: 14),
        ],
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.sunkenSoft,
            borderRadius: const BorderRadius.all(Radius.circular(14)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'tip',
                style: TextStyle(
                  fontFamily: 'Caveat',
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Search reads your handwriting too. Notes are read once '
                "they're saved.",
                style: BnType.caption.copyWith(
                  color: colors.text2,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 24, 16, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 842,
            maxHeight: size.height - 80,
          ),
          child: BnPopover(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 14, 16, 14),
                  child: Row(
                    children: [
                      Icon(BnIcons.search, size: 22, color: colors.text),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: controller,
                          autofocus: true,
                          onChanged: (v) => query.value = v,
                          onSubmitted: _remember,
                          style: BnType.title.copyWith(
                            color: colors.text,
                            fontSize: 26,
                          ),
                          decoration: InputDecoration(
                            filled: false,
                            isCollapsed: true,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: 'Search notes, handwriting, quick notes',
                            hintStyle: BnType.title.copyWith(
                              color: colors.faint,
                              fontSize: 22,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      Material(
                        color: colors.sunkenSoft,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: () => Navigator.of(context).pop(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Text(
                              'Cancel',
                              style: BnType.body.copyWith(
                                color: colors.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 1, child: ColoredBox(color: colors.divider)),
                if (q.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (k, label, n) in [
                          (_Kind.all, 'All', total),
                          (_Kind.notebooks, 'Notebooks', notebooks.length),
                          (_Kind.folders, 'Folders', folders.length),
                          (_Kind.handwriting, 'Inside notes', inNotes.length),
                          (_Kind.pins, 'Quick notes', pins.length),
                        ])
                          // nothing there: faint, so the ones with results stand out
                          Opacity(
                            opacity: n == 0 && show != k ? 0.45 : 1,
                            child: BnChip(
                              label: '$label · $n',
                              selected: show == k,
                              onTap: () => kind.value = k,
                            ),
                          ),
                      ],
                    ),
                  ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: results),
                              const SizedBox(width: 20),
                              SizedBox(
                                width: 210,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 20),
                                  child: side,
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [results, const SizedBox(height: 20), side],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The line that matched on page [index] of [doc]: the best reading of a
/// handwritten line with [q] in any reading, else a line of its typed or
/// PDF text. Only that line: the lines round it were the reader's guesses
/// at scribbles nearby ("mes", "li"), shown as if they'd been written.
String _matchedLine(OcrPage? ocr, SearchDoc doc, int index, String q) {
  for (final line in ocr?.lines ?? const <OcrLine>[]) {
    if (line.texts.any((t) => matchesQuery(t, q))) return line.texts.first;
  }
  final shown = index < doc.shown.length ? doc.shown[index] : '';
  for (final line in shown.split('\n')) {
    if (matchesQuery(line, q)) return line.trim();
  }
  return '';
}

/// Where a note is: its folders, or the desk.
String _where(String path) {
  final parts = path.split('/')..removeLast();
  return parts.length < 2 ? 'Desk' : parts.skip(1).join(' › ');
}

/// [text] with each [query] in it marked.
List<TextSpan> markedSpans(String text, String query, BadNotesColors colors) {
  final lower = text.toLowerCase();
  final spans = <TextSpan>[];
  var from = 0;
  while (query.isNotEmpty) {
    final i = lower.indexOf(query, from);
    if (i < 0) break;
    spans
      ..add(TextSpan(text: text.substring(from, i)))
      ..add(
        TextSpan(
          text: text.substring(i, i + query.length),
          style: const TextStyle(
            backgroundColor: Color(0xFFFFE58A),
            color: Color(0xFF1C1C1E),
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    from = i + query.length;
  }
  spans.add(TextSpan(text: text.substring(from)));
  return spans;
}

/// A page number chip, "p 12".
class PageChip extends StatelessWidget {
  const PageChip(this.page, {super.key});

  /// From 0.
  final int page;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.accentTint,
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
      child: Text(
        'p ${page + 1}',
        style: BnType.micro.copyWith(
          color: colors.accentStrong,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// A notebook the words were found in, once: its name, where it is and how
/// many matches on how many pages, then its first pages that matched with
/// the line highlighted. More pages a few at a time, or all of them in the
/// notebook's own search.
class _NotebookHits extends HookWidget {
  const _NotebookHits({
    super.key,
    required this.doc,
    required this.found,
    required this.query,
    required this.onPage,
  });

  final SearchDoc doc;

  /// Each page: its index, the line that matched, and how many matches.
  final List<(int, String, int)> found;
  final String query;
  final void Function(int page) onPage;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final shown = useState(2);
    final matches = found.fold(0, (n, p) => n + p.$3);
    final count = matches > 999
        ? '${(matches / 1000).toStringAsFixed(1)}k'
        : '$matches';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(BnIcons.notebook, size: 22, color: colors.text2),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  doc.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BnType.body.copyWith(
                    color: colors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${_where(doc.path)} · $matches '
                  'match${matches == 1 ? '' : 'es'} on ${found.length} '
                  'page${found.length == 1 ? '' : 's'}',
                  style: BnType.caption.copyWith(color: colors.muted),
                ),
                const SizedBox(height: 6),
                for (final (page, line, n) in found.take(shown.value))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Material(
                      color: colors.sunkenSoft,
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                      child: InkWell(
                        borderRadius: const BorderRadius.all(Radius.circular(8)),
                        onTap: () => onPage(page),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 8,
                            children: [
                              PageChip(page),
                              Expanded(
                                child: Text.rich(
                                  TextSpan(
                                    style: BnType.caption.copyWith(
                                      color: colors.text2,
                                    ),
                                    children: markedSpans(line, query, colors),
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (n > 1)
                                Text(
                                  '$n×',
                                  style: BnType.micro.copyWith(
                                    color: colors.muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (found.length > shown.value)
                  Wrap(
                    spacing: 6,
                    children: [
                      TextButton(
                        onPressed: () => shown.value = min(
                          shown.value + 5,
                          found.length,
                        ),
                        child: Text(
                          '+${min(5, found.length - shown.value)} more pages',
                        ),
                      ),
                      TextButton(
                        onPressed: () => onPage(found.first.$1),
                        child: Text('Open all $matches in notebook ›'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Text(count, style: BnType.caption.copyWith(color: colors.muted)),
        ],
      ),
    );
  }
}
