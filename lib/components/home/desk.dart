import 'dart:math';
import 'package:badnotes/data/pro/pro.dart';
import 'package:badnotes/components/home/cloud_status.dart';
import 'package:badnotes/components/home/delete_folder_button.dart';
import 'package:badnotes/components/home/delete_note_button.dart';
import 'package:badnotes/components/home/documents_grid.dart';
import 'package:badnotes/components/home/documents_widgets.dart';
import 'package:badnotes/components/home/home_actions.dart';
import 'package:badnotes/components/home/home_shell.dart';
import 'package:badnotes/components/home/move_note_button.dart';
import 'package:badnotes/components/home/notebook_cover.dart';
import 'package:badnotes/components/home/note_tags.dart';
import 'package:badnotes/components/home/rename_note_button.dart';
import 'package:badnotes/components/home/folder_info.dart';
import 'package:badnotes/components/home/home_menus.dart';
import 'package:badnotes/components/theming/badnotes_theme.dart';
import 'package:badnotes/components/ui/ui.dart';
import 'package:badnotes/data/favorites.dart';
import 'package:badnotes/components/lock/lock_ui.dart';
import 'package:badnotes/data/prefs.dart';
import 'package:badnotes/i18n/strings.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

/// What can be done with the folders on the desk.
class FolderActions {
  const new({
    required this.onTap,
    required this.doesFolderExist,
    required this.rename,
    required this.isEmpty,
    required this.delete,
  });

  final void Function(String) onTap;
  final bool Function(String) doesFolderExist;
  final Future<void> Function(String oldName, String newName) rename;
  final Future<bool> Function(String) isEmpty;
  final Future<void> Function(String) delete;
}

/// A folder on the desk: its colour, icon, count and the covers peeking out,
/// each filled in as soon as it's known. Long press for its menu.
class DeskFolderTile extends HookWidget {
  const new({
    super.key,
    required this.name,
    required this.path,
    required this.actions,
    this.height = 104,
  });

  /// How tall the folder is drawn.
  final double height;

  final String name;

  /// e.g. `/College`.
  final String path;
  final FolderActions actions;

  @override
  Widget build(BuildContext context) {
    final info = useValueListenable(FolderInfos.of(path));
    final style = useValueListenable(FolderStyles.of(path));
    return Builder(
      builder: (context) => Stack(
        children: [
          AnimatedSwitcher(
        duration: BnMotion.fast,
        child: BnFolderTile(
          key: ValueKey(style),
          name: name,
          count: info?.itemsLabel ?? '',
          color: style.shades,
          icon: style.icon,
          height: height,
          peeks: info?.peeks ?? const [],
          onTap: () => actions.onTap(name),
          onLongPress: () {
            HapticFeedback.mediumImpact();
            showFolderMenu(context, name: name, path: path, actions: actions);
          },
        ),
          ),
          Positioned(top: 6, right: 6, child: LockBadge(path: path, size: 20)),
        ],
      ),
    );
  }
}

/// A folder as a card beside notebooks' covers (folders and notebooks in
/// one grid): drawn as a cover with sheets and a tab behind it
/// ([StackFolder]), its name and count under it as theirs are, with the same
/// tap and long press as [DeskFolderTile].
class DeskFolderCard extends HookWidget {
  const new({
    super.key,
    required this.name,
    required this.path,
    required this.actions,
  });

  final String name, path;
  final FolderActions actions;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final info = useValueListenable(FolderInfos.of(path));
    final style = useValueListenable(FolderStyles.of(path));
    return Builder(
      builder: (context) {
        void menu() {
          HapticFeedback.mediumImpact();
          showFolderMenu(context, name: name, path: path, actions: actions);
        }

        // the name and count under it open it too, not just the folder
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => actions.onTap(name),
          onLongPress: menu,
          onSecondaryTap: () =>
              showFolderMenu(context, name: name, path: path, actions: actions),
          child: Column(
            crossAxisAlignment: .start,
            children: [
              Pressable(
                onTap: () => actions.onTap(name),
                onLongPress: menu,
                child: AspectRatio(
                  aspectRatio: 3 / 4,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: StackFolder(
                          color: style.shades,
                          icon: style.icon,
                        ),
                      ),
                      Positioned(
                        bottom: 8,
                        right: 16,
                        child: LockBadge(path: path, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                name,
                maxLines: 1,
                overflow: .ellipsis,
                style: BnType.body.copyWith(
                  color: colors.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                info?.itemsLabel ?? '',
                maxLines: 1,
                overflow: .ellipsis,
                style: BnType.caption.copyWith(color: colors.muted),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A folder drawn as a notebook's cover in its colour, with two sheets and
/// a tab behind it and its icon in the middle, filling the space it's given:
/// it sits in a cover's place in a grid of notebooks.
class StackFolder extends StatelessWidget {
  const new({super.key, required this.color, this.icon});

  final BnFolderShades color;
  final BnFolderIcon? icon;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final top = h * 0.06;
      const sheet = BorderRadius.only(
        topLeft: Radius.circular(6),
        bottomLeft: Radius.circular(6),
        topRight: Radius.circular(12),
        bottomRight: Radius.circular(12),
      );
      final chip = w * 0.3;
      return Stack(
        children: [
          Positioned(
            right: w * 0.14,
            top: 0,
            width: w * 0.3,
            height: top + 12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.back,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(8),
                ),
              ),
            ),
          ),
          Positioned.fill(
            left: 8,
            top: top,
            bottom: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color.lerp(color.front, const Color(0xFF000000), 0.04),
                borderRadius: sheet,
              ),
            ),
          ),
          Positioned.fill(
            left: 4,
            top: top + 4,
            right: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(color: color.front, borderRadius: sheet),
            ),
          ),
          Positioned.fill(
            top: top + 8,
            right: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.back,
                borderRadius: sheet,
                boxShadow: BnShadows.cover,
              ),
              child: Stack(
                children: [
                  const Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 10,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0x0F000000),
                        borderRadius: BorderRadius.horizontal(
                          left: Radius.circular(6),
                        ),
                      ),
                    ),
                  ),
                  if (icon != null)
                    Center(
                      child: Container(
                        width: chip,
                        height: chip,
                        decoration: BoxDecoration(
                          color: const Color(0xB3FFFFFF),
                          borderRadius: BorderRadius.circular(chip * 0.3),
                        ),
                        alignment: Alignment.center,
                        child: BnPathIcon(
                          icon!.path,
                          size: chip * 0.5,
                          color: color.ink,
                          strokeWidth: 2,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// A folder as a row of the list view, like a notebook's: a small standing
/// folder as big as the covers in the list, its name and count, and "More".
class DeskFolderRow extends HookWidget {
  const new({
    super.key,
    required this.name,
    required this.path,
    required this.actions,
  });

  final String name, path;
  final FolderActions actions;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final info = useValueListenable(FolderInfos.of(path));
    final style = useValueListenable(FolderStyles.of(path));
    final thumb = DocumentRowSize.current();
    return Builder(
      builder: (context) {
        void menu() =>
            showFolderMenu(context, name: name, path: path, actions: actions);
        return Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => actions.onTap(name),
            onLongPress: () {
              HapticFeedback.mediumImpact();
              menu();
            },
            onSecondaryTap: menu,
            hoverColor: colors.rowHover,
            child: SizedBox(
              height: thumb.rowHeight,
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  SizedBox(
                    width: thumb.width,
                    height: thumb.height,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: AspectRatio(
                        aspectRatio: 1.08 / 1.12,
                        child: StandingFolder(color: style.shades, icon: style.icon),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: .center,
                      crossAxisAlignment: .start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: .ellipsis,
                          style: BnType.body.copyWith(
                            color: colors.text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          info?.itemsLabel ?? '',
                          maxLines: 1,
                          style: BnType.caption.copyWith(color: colors.muted),
                        ),
                      ],
                    ),
                  ),
                  LockBadge(path: path, size: 18),
                  BnIconButton(icon: BnIcons.more, tooltip: 'More', onPressed: menu),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A folder standing up: its tab, the back, a sheet peeking out and the
/// front, filling the space it's given (a folder's row in the list).
class StandingFolder extends StatelessWidget {
  const new({super.key, required this.color, this.icon});

  final BnFolderShades color;
  final BnFolderIcon? icon;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final r = w * 0.09;
      return Stack(
        children: [
          Positioned(
            left: w * 0.06,
            top: 0,
            width: w * 0.4,
            height: h * 0.1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.back,
                borderRadius: BorderRadius.vertical(top: Radius.circular(r * 0.8)),
              ),
            ),
          ),
          Positioned.fill(
            top: h * 0.06,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.back,
                borderRadius: BorderRadius.circular(r),
              ),
            ),
          ),
          Positioned(
            left: w * 0.07,
            right: w * 0.07,
            top: h * 0.1,
            height: h * 0.3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFFFFFFF),
                borderRadius: BorderRadius.circular(r * 0.4),
                boxShadow: const [
                  BoxShadow(color: Color(0x14000000), blurRadius: 2, offset: Offset(0, 1)),
                ],
              ),
            ),
          ),
          Positioned.fill(
            top: h * 0.18,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.front,
                borderRadius: BorderRadius.circular(r),
                boxShadow: const [
                  BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, -2)),
                ],
              ),
              child: icon == null
                  ? null
                  : Center(
                      child: BnPathIcon(
                        icon!.path,
                        // still seen on a list row's small folder
                        size: max(w * 0.28, 14),
                        color: color.ink,
                        strokeWidth: 2,
                      ),
                    ),
            ),
          ),
        ],
      );
    },
  );
}

/// A small folder drawn in [color]'s two tones, e.g. beside a folder's title.
class FolderGlyph extends StatelessWidget {
  const new({
    super.key,
    this.color = BnFolderColor.lavender,
    this.width = 52,
    this.height,
    this.icon,
  });

  final BnFolderShades color;
  final double width;

  /// How tall; 0.78 of [width] when null. Taller, the tab and the back keep
  /// their size and the front grows: a folder as tall as a notebook's cover.
  final double? height;

  /// Drawn on the folder's front, in its ink.
  final BnFolderIcon? icon;

  @override
  Widget build(BuildContext context) {
    final w = width, h = height ?? width * 0.78;
    // the parts as tall as on a folder 0.78 of its width, at most
    final s = min(h, w * 0.78);
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: w * 0.42,
            height: s * 0.3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.back,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(w * 0.1),
                ),
              ),
            ),
          ),
          Positioned.fill(
            top: s * 0.16,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.back,
                borderRadius: BorderRadius.circular(w * 0.12),
              ),
            ),
          ),
          Positioned.fill(
            top: s * 0.42,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.front,
                borderRadius: BorderRadius.circular(w * 0.12),
              ),
              child: icon == null
                  ? null
                  : Center(
                      child: BnPathIcon(
                        icon!.path,
                        size: s * 0.3,
                        color: color.ink,
                        strokeWidth: 2,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The rect of [context]'s widget on screen.
Rect globalRect(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// The menu of a long-pressed folder (design N03): open, rename, its colour,
/// star, delete.
void showFolderMenu(
  BuildContext context, {
  required String name,
  required String path,
  required FolderActions actions,
}) {
  final anchor = globalRect(context);
  showLiftedMenu<void>(
    context,
    anchor: anchor,
    width: 310,
    tilt: -2,
    raise: 12,
    lifted: _LiftedFolder(name: name, path: path),
    menu: (menu) => _FolderMenu(
      name: name,
      path: path,
      actions: actions,
      page: context,
      menu: menu,
    ),
  );
}

class _LiftedFolder extends HookWidget {
  const _LiftedFolder({required this.name, required this.path});

  final String name, path;

  @override
  Widget build(BuildContext context) {
    final info = useValueListenable(FolderInfos.of(path));
    final style = useValueListenable(FolderStyles.of(path));
    return BnFolderTile(
      name: name,
      count: info?.itemsLabel ?? '',
      color: style.shades,
      icon: style.icon,
      peeks: info?.peeks ?? const [],
    );
  }
}

class _FolderMenu extends HookWidget {
  const _FolderMenu({
    required this.name,
    required this.path,
    required this.actions,
    required this.page,
    required this.menu,
  });

  final String name, path;
  final FolderActions actions;

  /// The desk, to open dialogs from after the menu closes.
  final BuildContext page;
  final BuildContext menu;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final info = useValueListenable(FolderInfos.of(path));
    final style = useValueListenable(FolderStyles.of(path));
    final favorites = useValueListenable(stows.favoriteNotes);
    final starred = favorites.contains(Favorites.folderKey(path));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: style.shades.front,
                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                ),
                alignment: Alignment.center,
                child: style.icon == null
                    ? Icon(BnIcons.folder, size: 17, color: style.shades.ink)
                    : BnPathIcon(
                        style.icon!.path,
                        size: 17,
                        color: style.shades.ink,
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BnType.section.copyWith(color: colors.text),
                    ),
                    if (info != null)
                      Text(
                        info.summary,
                        style: BnType.micro.copyWith(color: colors.muted),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        MenuRow(
          icon: BnIcons.folderOpen,
          label: 'Open',
          onTap: closeThen(menu, () => actions.onTap(name)),
        ),
        MenuRow(
          icon: BnIcons.rename,
          label: 'Edit folder',
          onTap: closeThen(
            menu,
            () => showEditFolder(page, name: name, path: path, actions: actions),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: Text(
            'Folder color',
            style: BnType.caption.copyWith(
              color: colors.muted,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
          child: Wrap(
            spacing: 2,
            children: [
              for (final color in BnFolderColor.values)
                BnColorDot(
                  color: color.back,
                  size: 30,
                  label: color.name,
                  selected: style.custom == null && color == style.color,
                  onTap: () =>
                      FolderStyles.save(path, style.copyWith(color: color)),
                ),
              if (style.custom case final custom?)
                BnColorDot(
                  color: Color(custom),
                  size: 30,
                  label: 'custom',
                  selected: true,
                  onTap: () {},
                ),
              FolderColorPlus(
                current: style.custom == null ? null : Color(style.custom!),
                onChanged: (c) => FolderStyles.save(
                  path,
                  FolderStyles.of(path).value.copyWith(custom: c.toARGB32()),
                ),
              ),
            ],
          ),
        ),
        MenuRow(
          icon: BnIcons.favorites,
          label: starred ? 'Remove from Favorites' : 'Add to Favorites',
          onTap: closeThen(menu, () => Favorites.toggleFolder(path)),
        ),
        for (final action in LockAction.of(path, .folder))
          MenuRow(
            icon: action.icon,
            label: action.label,
            onTap: closeThen(menu, () => action.run(page)),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: SizedBox(height: 1, child: ColoredBox(color: colors.divider)),
        ),
        MenuRow(
          icon: BnIcons.trash,
          label: t.home.deleteFolder.deleteFolder,
          destructive: true,
          onTap: closeThen(
            menu,
            () => DeleteFolderButton(
              folderName: name,
              deleteFolder: actions.delete,
              isFolderEmpty: actions.isEmpty,
              folderPath: path,
            ).open(page),
          ),
        ),
      ],
    );
  }
}

/// A dashed tile that adds something, e.g. "New notebook" at the end of a
/// folder's notebooks.
class DashedAddTile extends StatelessWidget {
  const new({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: BnNewFolderTile(
            label: label,
            onTap: onTap,
            height: double.infinity,
          ),
        ),
      ],
    );
  }
}

/// The desk with nothing on it yet (design N22).
class EmptyDesk extends StatelessWidget {
  const new({
    super.key,
    required this.onCreate,
    required this.onImport,
    required this.onTemplate,
  });

  final VoidCallback onCreate, onImport;

  /// 0 lecture notes, 1 daily planner, 2 sketchbook.
  final ValueChanged<int> onTemplate;

  static const _templates = [
    ('Lecture notes', 'Cornell layout', BnColors.sky),
    ('Daily planner', 'Week + to-dos', BnColors.blush),
    ('Sketchbook', 'Blank cream paper', BnColors.sand),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 36),
            const _EmptyIllustration(),
            const SizedBox(height: 26),
            Text(
              'Your desk is empty',
              textAlign: TextAlign.center,
              style: BnType.display.copyWith(color: colors.text),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                'Create your first notebook, or bring in a PDF to start '
                'writing on it.',
                textAlign: TextAlign.center,
                style: BnType.bodyLarge.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w400,
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                BnButton.primary(
                  label: 'Create notebook',
                  icon: BnIcons.add,
                  onPressed: onCreate,
                ),
                BnButton(
                  label: 'Import PDF',
                  icon: BnIcons.file,
                  onPressed: onImport,
                ),
              ],
            ),
            const SizedBox(height: 46),
            Text(
              'Or start from a template',
              style: BnType.caption.copyWith(
                color: colors.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              alignment: WrapAlignment.center,
              children: [
                for (final (i, (title, caption, color)) in _templates.indexed)
                  SizedBox(
                    width: 240,
                    child: Material(
                      color: colors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: const BorderRadius.all(
                          Radius.circular(BnRadius.card),
                        ),
                        side: BorderSide(color: colors.hairline),
                      ),
                      child: InkWell(
                        onTap: () => onTemplate(i),
                        borderRadius: const BorderRadius.all(
                          Radius.circular(BnRadius.card),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 44,
                                height: 58,
                                child: BnCoverFrame(
                                  child: ColoredBox(color: color),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      style: BnType.body.copyWith(
                                        color: colors.text,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      caption,
                                      style: BnType.caption.copyWith(
                                        color: colors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class const _EmptyIllustration() extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 200,
      height: 160,
      child: Stack(
        children: [
          Positioned(
            left: 18,
            top: 10,
            width: 108,
            height: 144,
            child: Transform.rotate(
              angle: -0.1,
              child: const BnCoverFrame(
                child: ColoredBox(color: BnColors.lavender),
              ),
            ),
          ),
          Positioned(
            left: 78,
            top: 2,
            width: 108,
            height: 144,
            child: Transform.rotate(
              angle: 0.07,
              child: BnCoverFrame(
                outlined: true,
                child: ColoredBox(
                  color: Colors.white,
                  child: Align(
                    alignment: const Alignment(0.6, 0.55),
                    child: const BnLogo(size: 50),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The bar that replaces the header while notebooks are selected (N24).
class SelectionTopBar extends StatelessWidget {
  const new({
    super.key,
    required this.count,
    required this.onCancel,
    required this.onSelectAll,
  });

  final int count;
  final VoidCallback onCancel, onSelectAll;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          TextButton(
            onPressed: onCancel,
            style: TextButton.styleFrom(
              foregroundColor: colors.text,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 40),
            ),
            child: Text(
              'Cancel',
              style: BnType.bodyLarge.copyWith(fontSize: 15),
            ),
          ),
          Expanded(
            child: Text(
              '$count selected',
              textAlign: TextAlign.center,
              style: BnType.section.copyWith(color: colors.text),
            ),
          ),
          TextButton(
            onPressed: onSelectAll,
            style: TextButton.styleFrom(
              foregroundColor: colors.accent,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 40),
            ),
            child: Text(
              'Select all',
              style: BnType.body.copyWith(
                color: colors.accent,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One action of the [SelectionActionBar].
class SelectionAction {
  const new(this.label, this.icon, this.onTap, {this.destructive = false});

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool destructive;
}

/// The floating bar of what to do with the selected notebooks (N24).
class SelectionActionBar extends StatelessWidget {
  const new({super.key, required this.actions});

  final List<SelectionAction> actions;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    Widget button(SelectionAction a) {
      final fg = a.destructive ? colors.danger : colors.text2;
      return TextButton.icon(
        onPressed: a.onTap,
        style: TextButton.styleFrom(
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          minimumSize: const Size(0, 44),
          shape: const StadiumBorder(),
        ),
        icon: Icon(a.icon, size: 16, color: fg),
        label: Text(
          a.label,
          style: BnType.body.copyWith(color: fg, fontWeight: FontWeight.w500),
        ),
      );
    }

    final normal = actions.where((a) => !a.destructive);
    final destructive = actions.where((a) => a.destructive);
    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.hairline),
          borderRadius: const BorderRadius.all(Radius.circular(BnRadius.pill)),
          boxShadow: BnShadows.floating,
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in normal) button(a),
              if (destructive.isNotEmpty) const BnBarDivider(height: 22),
              for (final a in destructive) button(a),
            ],
          ),
        ),
      ),
    );
  }
}

/// What to do with the notebooks in [selectedFiles] (design N24), shown in
/// place of the dock while any are picked.
class NotebookSelectionBar extends StatelessWidget {
  const new({super.key, required this.selectedFiles});

  final ValueNotifier<List<String>> selectedFiles;

  /// The last selection that wasn't empty, for each list: the bar fades out
  /// after the selection is cleared, and showed no notes' actions meanwhile.
  static final _last = Expando<List<String>>();

  @override
  Widget build(BuildContext context) {
    final now = selectedFiles.value;
    final selected = now.isNotEmpty
        ? _last[selectedFiles] = now
        : _last[selectedFiles] ?? now;
    void unselect() => selectedFiles.value = [];
    final allStarred = selected.every(Favorites.contains);
    return SelectionActionBar(
      actions: [
        SelectionAction(
          t.home.moveNote.moveNote,
          BnIcons.move,
          () => MoveNoteButton(
            filesToMove: [...selected],
            unselectNotes: unselect,
          ).open(context),
        ),
        SelectionAction(allStarred ? 'Unstar' : 'Star', BnIcons.favorites, () {
          for (final file in selected) {
            if (Favorites.contains(file) == allStarred) Favorites.toggle(file);
          }
        }),
        if (selected.length == 1)
          SelectionAction(
            'Rename',
            BnIcons.rename,
            () => RenameNoteButton(
              existingPath: selected.single,
              unselectNotes: unselect,
            ).open(context),
          ),
        if (selected.length == 1)
          SelectionAction(
            'Tags',
            tagIcon,
            () => showTagsSheet(context, selected.single),
          ),
        SelectionAction('Duplicate', BnIcons.copy, () async {
          if (!await unlockEach(context, [...selected])) return;
          if (!context.mounted) return;
          if (!await Pro.mayDuplicate(context, [...selected])) return;
          await duplicateNotes([...selected]);
          unselect();
        }),
        SelectionAction(
          'Cover',
          BnIcons.palette,
          () => CoverNoteButton(
            selectedFiles: [...selected],
            unselectNotes: unselect,
          ).open(context),
        ),
        SelectionAction(
          'Export',
          BnIcons.export,
          () async {
            final files = [...selected];
            if (await unlockEach(context, files) && context.mounted) {
              await showNotesShareCard(context, files);
            }
          },
        ),
        SelectionAction(
          'Delete',
          BnIcons.trash,
          () => DeleteNoteButton(
            filesToDelete: [...selected],
            unselectNotes: unselect,
          ).open(context),
          destructive: true,
        ),
      ],
    );
  }
}

/// A home tab's frame: the header (or the selection bar's top while
/// picking), the title row, the tab's [slivers], and the selection bar.
class HomePageFrame extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    required this.slivers,
    this.caption,
    this.leading,
    this.trailing,
    this.selectedFiles,
    this.selectable = const [],
  });

  final String title;
  final String? caption;

  /// Before the title, e.g. a back button.
  final Widget? leading;
  final Widget? trailing;
  final List<Widget> slivers;

  /// The notebooks picked for the selection bar, if the tab allows it.
  final ValueNotifier<List<String>>? selectedFiles;

  /// What "Select all" picks.
  final List<String> selectable;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final margin = HomeChrome.margin(context);
    final selecting = selectedFiles?.value.isNotEmpty ?? false;
    return Scaffold(
      backgroundColor: colors.desk,
      body: Stack(
        children: [
          CustomScrollView(
            slivers: [
              Builder(
                builder: (context) => SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  margin,
                  MediaQuery.paddingOf(context).top + (selecting ? 14 : 26),
                  margin,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: selecting
                      ? SelectionTopBar(
                          count: selectedFiles!.value.length,
                          onCancel: () => selectedFiles!.value = [],
                          onSelectAll: () =>
                              selectedFiles!.value = [...selectable],
                        )
                      : const HomeHeader(),
                ),
                ),
              ),
              if (selecting)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: SizedBox(
                      height: 1,
                      child: ColoredBox(color: colors.hairline),
                    ),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(margin, 30, margin, 22),
                sliver: SliverToBoxAdapter(
                  child: HomeTitle(
                    title: title,
                    caption: caption,
                    leading: leading,
                    trailing: trailing,
                  ),
                ),
              ),
              for (final sliver in slivers)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: margin),
                  sliver: sliver,
                ),
              // the insets are read in small builders, so a keyboard
              // opening doesn't rebuild the page each frame
              SliverToBoxAdapter(
                child: Builder(
                  builder: (context) =>
                      SizedBox(height: HomeChrome.bottomRoom(context)),
                ),
              ),
            ],
          ),
          const SyncErrorBanner(),
          if (selectedFiles != null)
            Builder(
              builder: (context) => Positioned(
              left: 12,
              right: 12,
              bottom: HomeChrome.safeBottom(context) + 18,
              child: Center(
                // kept built while hidden, so it can slide away
                child: BnSlideFade(
                  visible: selecting,
                  child: NotebookSelectionBar(selectedFiles: selectedFiles!),
                ),
              ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Changes a folder's name, colour and icon (design N27), with a live
/// preview. The name goes through the usual rename; the colour and icon
/// are saved in the folder's style file.
Future<void> showEditFolder(
  BuildContext context, {
  required String name,
  required String path,
  required FolderActions actions,
}) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: BadNotesColors.of(context).scrim,
  transitionDuration: BnMotion.normal,
  pageBuilder: (context, _, _) => BnAboveKeyboard(
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: _EditFolder(name: name, path: path, actions: actions),
      ),
    ),
  ),
  transitionBuilder: (context, animation, _, child) =>
      bnPopIn(context, animation, child),
);

class _EditFolder extends StatefulWidget {
  const _EditFolder({
    required this.name,
    required this.path,
    required this.actions,
  });

  final String name, path;
  final FolderActions actions;

  @override
  State<_EditFolder> createState() => _EditFolderState();
}

class _EditFolderState extends State<_EditFolder> {
  late final _name = TextEditingController(text: widget.name);
  late var _style = FolderStyles.of(widget.path).value;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return setState(() => _error = 'A folder needs a name');
    if (name != widget.name && widget.actions.doesFolderExist(name)) {
      return setState(() => _error = 'There is a folder with that name');
    }
    final parent = widget.path.substring(
      0,
      widget.path.length - widget.name.length,
    );
    final path = '$parent$name';
    Navigator.of(context).pop();
    if (name != widget.name) {
      FolderStyles.moved(widget.path, path);
      await widget.actions.rename(widget.name, name);
      FolderInfos.clear();
    }
    FolderStyles.save(path, _style);
  }

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    final info = FolderInfos.of(widget.path).value;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    Widget label(String text, [String? trailing]) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: BnType.caption.copyWith(
                color: colors.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (trailing != null)
            Text(trailing, style: BnType.caption.copyWith(color: colors.muted)),
        ],
      ),
    );
    final preview = Container(
      color: colors.previewBg,
      padding: const EdgeInsets.all(40),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 200,
            child: BnFolderTile(
              name: _name.text.trim().isEmpty ? widget.name : _name.text.trim(),
              count: info?.itemsLabel ?? '',
              color: _style.shades,
              icon: _style.icon,
              peeks: info?.peeks ?? const [],
              height: 150,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Live preview',
            style: BnType.caption.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
    final form = Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Edit folder',
                  style: BnType.title.copyWith(color: colors.text),
                ),
              ),
              BnIconButton(
                icon: BnIcons.close,
                size: 32,
                iconSize: 18,
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          label('Name'),
          TextField(
            controller: _name,
            autofocus: false,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(errorText: _error),
          ),
          label('Color'),
          Wrap(
            spacing: 2,
            children: [
              for (final color in BnFolderColor.values)
                BnColorDot(
                  color: color.back,
                  size: 30,
                  label: color.name,
                  selected: _style.custom == null && color == _style.color,
                  onTap: () =>
                      setState(() => _style = _style.copyWith(color: color)),
                ),
              if (_style.custom case final custom?)
                BnColorDot(
                  color: Color(custom),
                  size: 30,
                  label: 'custom',
                  selected: true,
                  onTap: () {},
                ),
              FolderColorPlus(
                current: _style.custom == null ? null : Color(_style.custom!),
                onChanged: (c) => setState(
                  () => _style = _style.copyWith(custom: c.toARGB32()),
                ),
              ),
            ],
          ),
          label('Icon', _style.icon?.label ?? 'None'),
          FolderIconPicker(
            selected: _style.icon,
            onChanged: (icon) => setState(
              () => _style = icon == null
                  ? _style.copyWith(noIcon: true)
                  : _style.copyWith(icon: icon),
            ),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              BnButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(),
              ),
              BnButton.primary(label: 'Save', onPressed: _save),
            ],
          ),
        ],
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: wide ? 780 : 460),
      child: BnPopover(
        padding: EdgeInsets.zero,
        child: ClipRRect(
          borderRadius: const BorderRadius.all(
            Radius.circular(BnRadius.popover),
          ),
          child: SingleChildScrollView(
            child: wide
                ? IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(width: 300, child: preview),
                        Expanded(child: form),
                      ],
                    ),
                  )
                : Column(children: [preview, form]),
          ),
        ),
      ),
    );
  }
}

/// "None" and every [BnFolderIcon], to pick a folder's icon: in the new
/// folder and edit folder dialogs.
class FolderIconPicker extends StatelessWidget {
  const new({super.key, required this.selected, required this.onChanged});

  final BnFolderIcon? selected;
  final ValueChanged<BnFolderIcon?> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _IconChoice(
          selected: selected == null,
          onTap: () => onChanged(null),
          child: Text('None', style: BnType.micro.copyWith(color: colors.muted)),
        ),
        for (final icon in BnFolderIcon.all)
          _IconChoice(
            selected: selected == icon,
            onTap: () => onChanged(icon),
            child: BnPathIcon(
              icon.path,
              size: 18,
              color: selected == icon ? colors.accent : colors.text2,
            ),
          ),
      ],
    );
  }
}

class _IconChoice extends StatelessWidget {
  const _IconChoice({
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = BadNotesColors.of(context);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: BnMotion.fast,
        curve: BnMotion.curve,
        width: 46,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.accentTint : colors.sunkenSoft,
          borderRadius: const BorderRadius.all(Radius.circular(BnRadius.control)),
        ),
        child: child,
      ),
    );
  }
}
