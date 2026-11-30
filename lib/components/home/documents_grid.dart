import 'package:badnotes/components/home/desk.dart';
import 'package:badnotes/components/home/home_shell.dart';
import 'package:badnotes/components/home/preview_card.dart';
import 'package:badnotes/components/home/home_layout_button.dart';
import 'package:badnotes/components/home/sort_button.dart';
import 'package:badnotes/components/theming/badnotes_theme.dart';
import 'package:badnotes/components/ui/ui.dart';
import 'package:badnotes/data/extensions/change_notifier_extensions.dart';
import 'package:badnotes/data/prefs.dart';
import 'package:flutter/material.dart';

/// Notebooks as a grid of covers or a list of rows (in a card), lazily.
class DocumentGrid extends StatelessWidget {
  const DocumentGrid({
    super.key,
    this.forceGrid = false,
    required this.files,
    required this.selectedFiles,
    this.onNew,
    this.newLabel = 'New notebook',
    this.mixed,
  });

  /// In the grid only, in place of [files]: folders (their tiles) and
  /// notebooks (their paths, from [files]) in one order, when they share
  /// the grid. See [mixedOrder].
  final List<Object>? mixed;

  /// Ignores the grid or list setting.
  final bool forceGrid;
  final List<String> files;
  final ValueNotifier<List<String>> selectedFiles;

  /// Adds a dashed "New notebook" tile at the end of the grid.
  final VoidCallback? onNew;
  final String newLabel;

  void _toggle(String file, bool selected) {
    if (selected) {
      selectedFiles.value.add(file);
    } else {
      selectedFiles.value.remove(file);
    }
    selectedFiles.notifyListenersPlease();
  }

  Widget _fileAt(int index, {required bool asRow}) =>
      _file(files[index], asRow: asRow);

  Widget _file(String file, {required bool asRow}) {
    // No fade in: it replayed on every card that scrolled back into view, each
    // frame of it drawing the card offscreen. No layer of its own either:
    // its cover frame has one
    return PreviewCard(
      filePath: file,
      toggleSelection: _toggle,
      selected: selectedFiles.value.contains(file),
      isAnythingSelected: selectedFiles.value.isNotEmpty,
      asRow: asRow,
    );
  }

  /// The narrowest a cover may be for [coverSize] (0 small, 1 medium,
  /// 2 large), on a wide screen or a narrower one.
  static double minCoverWidth(int coverSize, {required bool wide}) {
    final medium = wide ? 130.0 : 160.0;
    return switch (coverSize) {
      0 => medium * 0.78,
      2 => medium * 1.3,
      _ => medium,
    };
  }

  /// The covers' columns, width and gap in a grid [width] across. Folders
  /// use the same, so a folder is as wide as a notebook beside or above it
  /// whatever the cover size and whether the quick notes board is shown.
  static ({int columns, double tileWidth, double gap}) layout(
    BuildContext context,
    double width,
  ) {
    final wide = HomeChrome.isWide(context);
    // phones: small 3, medium 2, large 1 a row (one more from 480 dp),
    // closer together
    final phone = HomeChrome.isPhone(context);
    final gap = phone ? 12.0 : 18.0;
    final size = stows.homeCoverSize.value;
    final minWidth = minCoverWidth(size, wide: wide);
    final columns = phone
        ? (MediaQuery.sizeOf(context).width >= 480 ? 1 : 0) +
              switch (size) { 0 => 3, 2 => 1, _ => 2 }
        : ((width + gap) / (minWidth + gap)).floor().clamp(2, 10);
    final tileWidth = (width - gap * (columns - 1)) / columns;
    return (columns: columns, tileWidth: tileWidth, gap: gap);
  }

  @override
  Widget build(BuildContext context) {
    final isList = !forceGrid && stows.homeLayout.value == HomeLayout.list;
    final count = files.length;

    if (isList) {
      final colors = BadNotesColors.of(context);
      if (count == 0) return const SliverToBoxAdapter();
      return DecoratedSliver(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.hairline),
          borderRadius: const BorderRadius.all(Radius.circular(BnRadius.card)),
          boxShadow: BnShadows.card,
        ),
        sliver: SliverList.separated(
          itemCount: count,
          separatorBuilder: (context, _) =>
              SizedBox(height: 1, child: ColoredBox(color: colors.divider)),
          itemBuilder: (context, i) => _fileAt(i, asRow: true),
        ),
      );
    }

    final withNew = onNew != null;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final phone = HomeChrome.isPhone(context);
        final (:columns, :tileWidth, :gap) = layout(
          context,
          constraints.crossAxisExtent,
        );
        // the cover (3:4), then the title and date under it, which grow
        // with the text size
        final tileHeight =
            tileWidth * 4 / 3 + 10 + MediaQuery.textScalerOf(context).scale(40);
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: phone ? 18 : 22,
            mainAxisExtent: tileHeight,
          ),
          itemCount: (mixed?.length ?? count) + (withNew ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == (mixed?.length ?? count)) {
              return DashedAddTile(label: newLabel, onTap: onNew!);
            }
            if (mixed case final mixed?) {
              final item = mixed[i];
              return item is Widget ? item : _file(item as String, asRow: false);
            }
            return _fileAt(i, asRow: false);
          },
        );
      },
    );
  }
}

/// How big a notebook's or folder's picture is in the list view, and its
/// row: by the cover size chosen, as the grid's covers are.
abstract final class DocumentRowSize {
  static ({double width, double height, double rowHeight}) current() {
    final width = const [28.0, 38.0, 50.0][stows.homeCoverSize.value.clamp(0, 2)];
    final height = width * 4 / 3;
    return (width: width, height: height, rowHeight: height + 20);
  }
}

/// A folder or a notebook, for [mixedOrder].
typedef GridEntry = ({String name, bool isFolder, DateTime? time});

/// Folders and notebooks in one order, as [sort] says: by name across both
/// (A–Z or Z–A), or by when each last changed (newest or oldest first; an
/// unknown time counts as the oldest). Ties go by name, then folders first.
List<GridEntry> mixedOrder(List<GridEntry> entries, SortMetric sort) {
  int byName(GridEntry a, GridEntry b) {
    final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (c != 0) return c;
    return a.isFolder == b.isFolder ? 0 : (a.isFolder ? -1 : 1);
  }

  final never = DateTime(0);
  int byTime(GridEntry a, GridEntry b) =>
      (a.time ?? never).compareTo(b.time ?? never);
  return [...entries]..sort(switch (sort) {
    .nameAToZ => byName,
    .nameZToA => (a, b) => byName(b, a),
    .lastModifiedNewToOld => (a, b) {
      final c = byTime(b, a);
      return c != 0 ? c : byName(a, b);
    },
    .lastModifiedOldToNew => (a, b) {
      final c = byTime(a, b);
      return c != 0 ? c : byName(a, b);
    },
  });
}
