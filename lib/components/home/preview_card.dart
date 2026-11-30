import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:badnotes/components/home/documents_grid.dart';
import 'package:flutter/services.dart';
import 'package:badnotes/data/pro/pro.dart';
import 'package:badnotes/components/home/delete_note_button.dart';
import 'package:badnotes/components/home/move_note_button.dart';
import 'package:badnotes/components/home/rename_note_button.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:badnotes/components/canvas/inner_canvas.dart';
import 'package:badnotes/components/canvas/invert_widget.dart';
import 'package:badnotes/components/editor/note_tabs.dart';
import 'package:badnotes/components/home/cover_designs.dart';
import 'package:badnotes/components/home/desk.dart';
import 'package:badnotes/components/home/documents_widgets.dart';
import 'package:badnotes/components/home/folder_info.dart';
import 'package:badnotes/components/home/home_actions.dart';
import 'package:badnotes/components/home/home_menus.dart';
import 'package:badnotes/components/home/home_shell.dart';
import 'package:badnotes/components/ui/ui.dart';
import 'package:badnotes/components/home/notebook_cover.dart';
import 'package:badnotes/components/home/note_tags.dart';
import 'package:badnotes/components/home/sync_indicator.dart';
import 'package:badnotes/components/lock/lock_ui.dart';
import 'package:badnotes/data/locks.dart';
import 'package:badnotes/components/theming/badnotes_theme.dart';
import 'package:badnotes/data/editor/thumbnail_marks.dart';
import 'package:badnotes/data/favorites.dart';
import 'package:badnotes/data/file_manager/file_manager.dart';
import 'package:badnotes/data/is_this_a_test.dart';
import 'package:badnotes/data/prefs.dart';
import 'package:badnotes/data/routes.dart';
import 'package:badnotes/i18n/strings.g.dart';
import 'package:badnotes/pages/editor/editor.dart';

class PreviewCard extends StatefulWidget {
  new({
    required this.filePath,
    required this.toggleSelection,
    required this.selected,
    required this.isAnythingSelected,
    this.asRow = false,
    this.rowCaption,
    this.rowTrailing,
  }) : super(key: ValueKey('PreviewCard$filePath'));

  final String filePath;
  final bool selected;
  final bool isAnythingSelected;
  final void Function(String, bool) toggleSelection;

  /// A row in a list, instead of a page in a grid.
  final bool asRow;

  /// In a row: the line under the name, instead of when it was edited.
  final String? rowCaption;

  /// In a row: what's at its end, instead of the star and the menu button.
  final Widget? rowTrailing;

  @override
  State<PreviewCard> createState() => _PreviewCardState();
}

class _PreviewCardState extends State<PreviewCard> {
  final thumbnail = _ThumbnailState();

  /// Notebook cover, or null to show the first page.
  CoverDesign? cover;

  /// Whether the name is on the cover; null for the design's default.
  bool? _showName;

  @override
  void initState() {
    fileWriteSubscription = FileManager.fileWriteStream.stream.listen(
      fileWriteListener,
    );
    _load();
    super.initState();
  }

  @override
  void didUpdateWidget(PreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) _load();
  }

  /// When the note was last changed, as shown under its name.
  /// Null until read, off the first frame.
  DateTime? _editedAt;

  /// Reads what the card shows from disk. Done once and on changes: it was in
  /// build and didChangeDependencies, so every card read its files again on
  /// every rebuild, theme change and keyboard opening.
  void _load() {
    cover = NotebookCovers.read(widget.filePath);
    _showName = NotebookCovers.showsName(widget.filePath);
    unawaited(_readEdited());

    final imageFile = FileManager.getFile(
      '${widget.filePath}${Editor.extension}.p',
    );
    if (isThisATest) {
      // Avoid FileImages in tests
      thumbnail.image = imageFile.existsSync()
          ? MemoryImage(imageFile.readAsBytesSync())
          : null;
    } else {
      thumbnail.image = FileImage(imageFile);
    }
  }

  StreamSubscription? fileWriteSubscription;
  void fileWriteListener(FileOperation event) {
    // The thumbnail is written a moment after the note: a card made for a
    // new note in between showed no preview until the app was restarted.
    if (event.filePath == '${widget.filePath}${Editor.extension}.p') {
      thumbnail.refresh();
      if (mounted) setState(() {});
      return;
    }
    if (event.filePath != widget.filePath) return;
    if (event.type == .delete) {
      thumbnail.image = null;
    } else if (event.type == .write) {
      if (!mounted) return;
      // read again, whichever listener heard of the change first
      NotebookCovers.forget();
      setState(() {
        cover = NotebookCovers.read(widget.filePath);
        _showName = NotebookCovers.showsName(widget.filePath);
      });
      unawaited(_readEdited());
      thumbnail.refresh();
    } else {
      throw Exception('Unknown file operation type: ${event.type}');
    }
  }

  Future<void> _readEdited() async {
    final path = widget.filePath;
    if (isThisATest) {
      // widget tests' fake clock never finishes real file reads
      _editedAt = FileManager.lastModified(path + Editor.extension);
      return;
    }
    final file = FileManager.getFile(path + Editor.extension);
    final at = await file.exists()
        ? await file.lastModified()
        : DateTime(2023);
    if (mounted && path == widget.filePath) setState(() => _editedAt = at);
  }

  void _toggleSelection() =>
      widget.toggleSelection(widget.filePath, !widget.selected);

  Timer? _refreshThumbnailTimer;
  void _refreshThumbnailAfterDelay() {
    _refreshThumbnailTimer?.cancel();
    _refreshThumbnailTimer = Timer(
      const Duration(milliseconds: 500),
      thumbnail.refresh,
    );
  }

  Future<void> _open() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: RoutePaths.editFilePath(widget.filePath)),
        builder: (context) => TabbedEditor(path: widget.filePath),
      ),
    );
    if (mounted) _refreshThumbnailAfterDelay();
  }

  void _onTap() => widget.isAnythingSelected ? _toggleSelection() : _open();

  void _onLongPress() {
    if (widget.isAnythingSelected) return _toggleSelection();
    HapticFeedback.mediumImpact();
    _showMenu();
  }

  /// Everything that can be done with this notebook, right where it is
  /// (design N02): it lifts, and the menu opens beside it.
  void _showMenu() {
    final page = context;
    final coverContext = _coverKey.currentContext ?? context;
    showLiftedMenu<void>(
      context,
      anchor: globalRect(coverContext),
      lifted: _cover(context, lifted: true),
      menu: (menu) => _NotebookMenu(
        path: widget.filePath,
        page: page,
        menu: menu,
        open: _open,
        select: _toggleSelection,
        edited: _edited,
      ),
    );
  }

  String get _name =>
      widget.filePath.substring(widget.filePath.lastIndexOf('/') + 1);

  final _coverKey = GlobalKey();

  /// A locked notebook, or one in a shut locked folder: no page shows.
  bool get _hidePage =>
      NoteLocks.isLocked(widget.filePath) ||
      NoteLocks.needsUnlock(widget.filePath);

  bool get _showsPage => thumbnail.doesImageExist && !_hidePage;

  /// The cover or the first page, in the notebook frame.
  Widget _cover(BuildContext context, {bool lifted = false}) {
    final theme = Theme.of(context);
    final art = ListenableBuilder(
      listenable: Listenable.merge([thumbnail, NoteLocks.changes]),
      builder: (context, _) => cover != null
          ? NotebookCover(
              design: cover!,
              // too small to read in a row
              title: widget.asRow ? '' : _name,
              showTitle: _showName,
            )
          : InvertWidget(
              // looked up again: a save can change it
              invert:
                  theme.brightness == .dark &&
                  stows.editorAutoInvert.value &&
                  !thumbnail.keepsColors,
              child: _showsPage
                  ? Image(
                      key: ValueKey(thumbnail.updateCount),
                      image: thumbnail.resized!,
                      alignment: .topCenter,
                      fit: .cover,
                      gaplessPlayback: true,
                      // thin lines broke up when scaled down
                      filterQuality: .medium,
                    )
                  : const ColoredBox(color: InnerCanvas.defaultBackgroundColor),
            ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([stows.favoriteNotes, NoteLocks.changes]),
      builder: (context, _) => BnCoverFrame(
        key: lifted ? null : _coverKey,
        // a blank first page: its name, as on a plain cover
        label: !widget.asRow && cover == null && !_showsPage
            ? _name
            : null,
        favorite:
            !widget.asRow &&
            stows.favoriteNotes.value.contains(widget.filePath),
        // a blank page shows inverted (black) in dark mode
        dark: cover != null
            ? coverColor(cover).computeLuminance() < 0.3
            : !_showsPage &&
                  theme.brightness == .dark &&
                  stows.editorAutoInvert.value,
        outlined: cover == null,
        selected: !lifted && widget.selected,
        selecting: !lifted && widget.isAnythingSelected,
        child: Stack(
          fit: StackFit.expand,
          children: [
            art,
            Align(
              alignment: .topRight,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: LockBadge(
                  path: widget.filePath,
                  size: widget.asRow ? 14 : 22,
                ),
              ),
            ),
            if (!lifted)
              Align(
                alignment: .bottomRight,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: SyncBadge(
                    path: widget.filePath,
                    size: widget.asRow ? 14 : 22,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);

    if (widget.asRow) {
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: _onTap,
          onLongPress: _onLongPress,
          onSecondaryTap: _showMenu,
          hoverColor: colors.rowHover,
          // as big as the cover size chosen, as the grid's covers are
          child: SizedBox(
            height: DocumentRowSize.current().rowHeight,
            child: Row(
              children: [
                const SizedBox(width: 16),
                SizedBox(
                  width: DocumentRowSize.current().width,
                  height: DocumentRowSize.current().height,
                  child: _cover(context),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: .center,
                    crossAxisAlignment: .start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              _name,
                              maxLines: 1,
                              overflow: .ellipsis,
                              style: BnType.body.copyWith(
                                color: colors.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TagDots(widget.filePath),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.rowCaption ??
                            (_editedAt == null
                                ? ''
                                : 'Edited ${homeMeta(_edited, withTime: true)}'),
                        maxLines: 1,
                        style: BnType.caption.copyWith(color: colors.muted),
                      ),
                    ],
                  ),
                ),
                if (widget.rowTrailing != null) ...[
                  widget.rowTrailing!,
                  const SizedBox(width: 16),
                ] else ...[
                  _FavoriteStar(filePath: widget.filePath),
                  BnIconButton(
                    icon: BnIcons.more,
                    tooltip: 'More',
                    onPressed: _showMenu,
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTap: _showMenu,
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Pressable(
            onTap: _onTap,
            onLongPress: _onLongPress,
            child: AspectRatio(aspectRatio: 3 / 4, child: _cover(context)),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Flexible(
                child: Text(
                  _name,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: BnType.body.copyWith(
                    color: colors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TagDots(widget.filePath),
            ],
          ),
          Text(
            _editedAt == null ? '' : homeMeta(_edited),
            maxLines: 1,
            overflow: .ellipsis,
            style: BnType.caption.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }

  /// When the note was last changed.
  DateTime get _edited => _editedAt ?? DateTime(2023);

  @override
  void dispose() {
    _refreshThumbnailTimer?.cancel();
    fileWriteSubscription?.cancel();
    thumbnail.dispose();
    super.dispose();
  }
}

class _FavoriteStar extends HookWidget {
  const _FavoriteStar({required this.filePath});

  final String filePath;

  @override
  Widget build(BuildContext context) {
    final favorites = useValueListenable(stows.favoriteNotes);
    final favorite = favorites.contains(filePath);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Favorites.toggle(filePath),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: AnimatedScale(
          scale: favorite ? 1.08 : 1,
          duration: BnMotion.fast,
          curve: BnMotion.curve,
          child: Icon(
            favorite ? Icons.star_rounded : Icons.star_outline_rounded,
            size: 21,
            color: favorite
                ? BadNotesColors.of(context).accent
                : BadNotesColors.of(context).faint,
          ),
        ),
      ),
    );
  }
}

class _ThumbnailState extends ChangeNotifier {
  /// Thumbnails are small on screen, but were decoded at full size, which is
  /// most of the memory the home screen used.
  static const _decodedWidth = 540;

  var updateCount = 0;
  ImageProvider? _image;
  ResizeImage? _resized;

  void markAsChanged() {
    if (_disposed) return;
    ++updateCount;
    notifyListeners();
  }

  var _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// The file changed: forget the old decoded picture.
  void refresh() {
    final resized = _resized;
    if (resized == null) return _recheck();
    // The new picture decoded first, then swapped in: evicted and shown at
    // once, the cover went blank for a frame (a flicker on coming home,
    // as the thumbnail was written after leaving the note).
    unawaited(resized.evict().then((_) {
      if (_disposed) return;
      final stream = resized.resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (_, _) {
          stream.removeListener(listener);
          if (!_disposed) _recheck();
        },
        onError: (_, _) {
          stream.removeListener(listener);
          if (!_disposed) _recheck();
        },
      );
      stream.addListener(listener);
    }));
  }

  ImageProvider? get image => _image;
  ResizeImage? get resized => _resized;
  set image(ImageProvider? image) {
    _image = image;
    _resized = image == null
        ? null
        : ResizeImage(image, width: _decodedWidth, allowUpscaling: false);
    _recheck();
  }

  /// Each thumbnail file's last check: whether it's there, and whether it
  /// keeps its colors.
  static final _known = <String, (bool, bool)>{};

  /// Checks the picture's file off the UI thread: done for each card as it
  /// scrolled in, the file checks made scrolling the covers stutter. The
  /// last answer for the file shows meanwhile, so a card doesn't blink.
  void _recheck() {
    final image = _image;
    if (image is! FileImage) {
      _exists = image != null;
      _keepsColors = false;
      markAsChanged();
      return;
    }
    final file = image.file;
    // a file not seen yet is checked at once (a blank cover, then the
    // picture, flickered); after that the last answer shows while it's
    // checked again off the UI thread
    final (exists, keeps) = _known[file.path] ??= () {
      final there = file.existsSync();
      return (there, there && ThumbnailMarks.keepsColors(file));
    }();
    _exists = exists;
    _keepsColors = keeps;
    markAsChanged();
    () async {
      final exists = await file.exists();
      final keeps = exists && await ThumbnailMarks.keepsColorsAsync(file);
      _known[file.path] = (exists, keeps);
      if (identical(_image, image) &&
          (exists != _exists || keeps != _keepsColors) &&
          !_disposed) {
        _exists = exists;
        _keepsColors = keeps;
        // the same picture: not counted as a new one (that rekeys the Image
        // and blanked the cover for a frame: a flicker on coming home)
        notifyListeners();
      }
    }();
  }

  /// Looked up when the picture changes, not on every build.
  bool get doesImageExist => _exists;
  var _exists = false;

  /// Whether the note's first page keeps its paper color in dark mode.
  bool get keepsColors => _keepsColors;
  var _keepsColors = false;
}

/// The long-press menu of a notebook (design N02).
class _NotebookMenu extends HookWidget {
  const _NotebookMenu({
    required this.path,
    required this.page,
    required this.menu,
    required this.open,
    required this.select,
    required this.edited,
  });

  final String path;

  /// The desk, to open dialogs from after the menu closes.
  final BuildContext page;
  final BuildContext menu;
  final VoidCallback open, select;
  final DateTime edited;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final favorites = useValueListenable(stows.favoriteNotes);
    final favorite = favorites.contains(path);
    final size = useMemoized(() => noteSizeLabel(path), [path]);
    void nothing() {}
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        Row(
          spacing: 6,
          children: [
            MenuQuickAction(
              icon: BnIcons.favorites,
              label: favorite ? 'Starred' : 'Star',
              active: favorite,
              onTap: () => Favorites.toggle(path),
            ),
            MenuQuickAction(
              icon: BnIcons.share,
              label: 'Share',
              onTap: closeThen(menu, () async {
                if (await ensureUnlocked(page, path) && page.mounted) {
                  await showNotesShareCard(page, [path]);
                }
              }),
            ),
            MenuQuickAction(
              icon: BnIcons.copy,
              label: 'Copy',
              // a copy has no lock: only after the password
              onTap: closeThen(menu, () async {
                if (await ensureUnlocked(page, path) &&
                    page.mounted &&
                    await Pro.mayDuplicate(page, [path])) {
                  await duplicateNotes([path]);
                }
              }),
            ),
            MenuQuickAction(
              icon: BnIcons.selectCircle,
              label: 'Select',
              onTap: closeThen(menu, select),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: SizedBox(height: 1, child: ColoredBox(color: colors.divider)),
        ),
        MenuRow(icon: BnIcons.open, label: 'Open', onTap: closeThen(menu, open)),
        MenuRow(
          icon: BnIcons.rename,
          label: t.home.renameNote.renameNote,
          onTap: closeThen(
            menu,
            () => RenameNoteButton(
              existingPath: path,
              unselectNotes: nothing,
            ).open(page),
          ),
        ),
        MenuRow(
          icon: BnIcons.palette,
          label: 'Change cover',
          onTap: closeThen(
            menu,
            () => CoverNoteButton(
              selectedFiles: [path],
              unselectNotes: nothing,
            ).open(page),
          ),
          trailing: Row(
            spacing: 4,
            children: [
              for (final color in const [
                Color(0xFFF08A5D),
                BnColors.lavender,
                BnColors.surface,
              ])
                Container(
                  width: 14,
                  height: 18,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(2),
                      right: Radius.circular(4),
                    ),
                    border: Border.all(color: BnColors.text.withValues(alpha: 0.5)),
                  ),
                ),
            ],
          ),
        ),
        for (final action in LockAction.of(path, .note))
          MenuRow(
            icon: action.icon,
            label: action.label,
            onTap: closeThen(menu, () => action.run(page)),
          ),
        MenuRow(
          icon: tagIcon,
          label: 'Tags',
          onTap: closeThen(menu, () => showTagsSheet(page, path)),
        ),
        MenuRow(
          icon: BnIcons.move,
          label: t.home.moveNote.moveNote,
          trailing: Icon(BnIcons.forward, size: 16, color: colors.muted),
          onTap: closeThen(
            menu,
            () => MoveNoteButton(
              filesToMove: [path],
              unselectNotes: nothing,
            ).open(page),
          ),
        ),
        MenuRow(
          icon: BnIcons.file,
          label: 'Export as PDF',
          onTap: closeThen(menu, () async {
            if (await ensureUnlocked(page, path) && page.mounted) {
              await exportNotes(page, [path]);
            }
          }),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: SizedBox(height: 1, child: ColoredBox(color: colors.divider)),
        ),
        MenuRow(
          icon: BnIcons.trash,
          label: 'Move to Trash',
          destructive: true,
          onTap: closeThen(
            menu,
            () => DeleteNoteButton(
              filesToDelete: [path],
              unselectNotes: nothing,
            ).open(page),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Text(
            [
              if (size.isNotEmpty) size,
              'edited ${homeMeta(edited, withTime: true).toLowerCase()}',
            ].join(' · '),
            style: BnType.micro.copyWith(color: colors.muted),
          ),
        ),
      ],
    );
  }
}
