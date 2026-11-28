import 'dart:math';
import 'dart:ui';

import 'package:badnotes/data/lag_recorder.dart';
import 'package:badnotes/components/canvas/_circle_stroke.dart';
import 'package:badnotes/components/canvas/_rectangle_stroke.dart';
import 'package:badnotes/components/canvas/_stroke.dart';
import 'package:badnotes/data/editor/editor_history.dart';
import 'package:badnotes/data/prefs.dart';
import 'package:badnotes/data/tools/_tool.dart';
import 'package:sbn/tool_id.dart';

double square(double x) => x * x;

/// How the eraser takes ink away, as GoodNotes has it.
enum EraserType {
  /// A small eraser of fixed size ([Eraser.precisionRadius]) that rubs out
  /// exactly where it goes.
  precision('Precision Eraser', 'Precise erasing for small details'),

  /// Rubs out exactly where it goes, at the size chosen: holes in
  /// highlighter, which is drawn as one layer, and other ink cut into
  /// pieces with flat ends at the eraser's edge.
  standard(
    'Standard Eraser',
    'Erases parts of strokes without leaving any marks',
  ),

  /// Every stroke it touches goes, whole.
  stroke('Stroke Eraser', 'Erases whole strokes');

  const EraserType(this.label, this.description);
  final String label, description;
}

double sqrDistanceBetween(Offset p1, Offset p2) =>
    square(p1.dx - p2.dx) + square(p1.dy - p2.dy);

/// Precise mode cuts away only what the eraser touches;
/// otherwise every touched stroke is removed whole.
class Eraser extends Tool {
  final double size;

  /// Strokes that existed before this drag and were erased or cut.
  List<Stroke> _removed = [];

  /// Pieces left over by precise erasing during this drag.
  final List<Stroke> _added = [];

  new({this.size = 10});

  @override
  ToolId get toolId => .eraser;

  /// Saved as 0 for the standard eraser (what 0 and the old standard
  /// eraser, 1, always did: erase at the size chosen), 2 for the stroke
  /// eraser and 3 for the precision eraser.
  static EraserType get type => switch (stows.eraserType.value) {
    2 => EraserType.stroke,
    3 => EraserType.precision,
    _ => EraserType.standard,
  };
  static set type(EraserType type) => stows.eraserType.value = switch (type) {
    EraserType.standard => 0,
    EraserType.stroke => 2,
    EraserType.precision => 3,
  };

  /// Whether strokes are cut instead of erased whole.
  static bool get precise => type != EraserType.stroke;

  /// Eraser radius in screen pixels, see [sizes]: the precision eraser's is
  /// always [precisionRadius].
  static double get screenRadius =>
      type == EraserType.precision ? precisionRadius : stows.eraserRadius.value;
  static set screenRadius(double radius) => stows.eraserRadius.value = radius;

  /// Small, medium and large, in screen pixels.
  static const sizes = [16.0, 28.0, 56.0];

  /// The precision eraser's radius, in screen pixels.
  static const precisionRadius = 6.0;

  /// The strokes of the list being erased, by where they are, so each move
  /// looks only at those near the eraser. Built at the drag's first erase
  /// and kept up to date with what it erases.
  StrokeGrid? _grid;
  List<Stroke>? _gridOf;

  /// The filter group a stroke belongs to (see [Stows.eraserFilter]).
  static String filterGroup(ToolId id) => switch (id) {
    .pencil => 'pencil',
    .highlighter => 'highlighter',
    .tape => 'tape',
    _ => 'pen',
  };

  /// Erases along the eraser's movement from [from] to [to] (page
  /// coordinates). [scale] is the zoom level, so the eraser never gets
  /// tinier than ~14 screen pixels when zoomed out.
  /// Only touches strokes that pass [only].
  /// Returns whether anything was erased.
  bool erase(
    List<Stroke> strokes,
    Offset from,
    Offset to,
    double scale, {
    bool Function(Stroke)? only,
  }) => LagRecorder.span(
    'erase',
    () => _erase(strokes, from, to, scale, only: only),
  );

  bool _erase(
    List<Stroke> strokes,
    Offset from,
    Offset to,
    double scale, {
    bool Function(Stroke)? only,
  }) {
    var erased = false;
    // same size on screen at any zoom
    final radius = screenRadius / max(scale, 0.05);
    final filter = stows.eraserFilter.value;
    final type = Eraser.type;

    final kept = _grid;
    // built again if the strokes changed other than by this eraser
    final grid =
        kept != null &&
            identical(_gridOf, strokes) &&
            kept.length == strokes.length
        ? kept
        : (_grid = StrokeGrid()..addAll(strokes));
    _gridOf = strokes;
    // the strokes it touches, last drawn first
    final hits = <(int, Stroke)>[];
    for (final stroke in grid.near(Rect.fromPoints(from, to).inflate(radius))) {
      if (only != null && !only(stroke)) continue;
      if (!filter.contains(filterGroup(stroke.toolId))) continue;
      if (!stroke.touchedBy(from, to, radius)) continue;
      hits.add((strokes.indexOf(stroke), stroke));
    }
    hits.sort((a, b) => b.$1.compareTo(a.$1));
    void replace(int i, Stroke stroke, List<Stroke> pieces) {
      strokes.replaceRange(i, i + 1, pieces);
      grid.remove(stroke);
      pieces.forEach(grid.add);
    }

    for (final (i, stroke) in hits) {
      if (i < 0) continue;

      // Highlighters are drawn as one layer: the precise eraser rubs out
      // just where it goes from all of them at once, as GoodNotes does, with
      // round holes drawn once into that layer. Cut into pieces instead, a
      // straight line of eraser left a wavy gap, and the pieces' round ends
      // overlapped.
      if (type != EraserType.stroke && stroke.toolId == .highlighter) {
        // on a copy of the stroke for this drag (for undo)
        final target = _added.contains(stroke)
            ? stroke
            : (stroke.copy()..drawOrder = stroke.drawOrder);
        _cutHoles(target, from, to, radius);
        final pieces = target.erasedAway ? <Stroke>[] : [target];
        if (identical(target, stroke) && pieces.isNotEmpty) {
          erased = true;
          continue;
        }
        replace(i, stroke, pieces);
        if (!_added.remove(stroke)) _removed.add(stroke);
        _added.addAll(pieces);
        erased = true;
        continue;
      }

      // Pens are cut into pieces, as OneNote does: thin, their round ends
      // look like the eraser's edge.

      // Tape goes as one strip: cut pieces would be new tape, covering again
      // even where the tape had been tapped open.
      final whole =
          type == EraserType.stroke ||
          stroke.toolId == .tape ||
          stroke is CircleStroke ||
          stroke is RectangleStroke;
      final pieces = whole ? <Stroke>[] : stroke.eraseAlong(from, to, radius);
      if (pieces == null) continue;

      replace(i, stroke, pieces);
      if (!_added.remove(stroke)) _removed.add(stroke);
      _added.addAll(pieces);
      erased = true;
    }
    return erased;
  }

  /// Holes along the eraser's way from [from] to [to], close enough
  /// together to make one smooth gap with straight sides.
  static void _cutHoles(Stroke stroke, Offset from, Offset to, double radius) {
    final distance = (to - from).distance;
    // close enough that the sides of the gap look straight, no closer:
    // every hole is drawn
    final steps = max(1, (distance / (radius * 0.5)).ceil());
    for (int i = 0; i <= steps; i++) {
      stroke.addHole(Offset.lerp(from, to, i / steps)!, radius);
    }
  }

  /// The undo step for this drag, or null if nothing was erased.
  Historic? onDragEnd() {
    _grid = null;
    _gridOf = null;
    final removed = _removed;
    final added = List.of(_added);
    _removed = [];
    _added.clear();
    if (removed.isEmpty) return null;
    if (added.isEmpty) return HistoricDelete(strokes: removed, images: []);
    return HistoricReplace(removed: removed, added: added);
  }
}

/// Strokes by where they are: a uniform grid of squares [cell] page units
/// across, each listing the strokes whose box (with room for their width)
/// covers it. The eraser asks for the strokes near it instead of going
/// through every stroke on the page on every move.
class StrokeGrid {
  new([this.cell = 64]);

  final double cell;
  final _cells = <(int, int), List<Stroke>>{};
  final _boxes = Map<Stroke, (int, int, int, int)>.identity();

  /// How many strokes are in the grid.
  int get length => _boxes.length;

  (int, int, int, int) _span(Rect area) => (
    (area.left / cell).floor(),
    (area.top / cell).floor(),
    (area.right / cell).floor(),
    (area.bottom / cell).floor(),
  );

  void addAll(Iterable<Stroke> strokes) => strokes.forEach(add);

  void add(Stroke stroke) {
    if (_boxes.containsKey(stroke)) return;
    // as far out as [Stroke.touchedBy] can find it
    final box = stroke.bounds.inflate(stroke.options.size + 2);
    if (!box.isFinite) {
      // nowhere in particular: in every query
      _boxes[stroke] = (0, 0, -1, -1);
      (_cells[(0x7fffffff, 0)] ??= []).add(stroke);
      return;
    }
    final span = _boxes[stroke] = _span(box);
    final (x0, y0, x1, y1) = span;
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        (_cells[(x, y)] ??= []).add(stroke);
      }
    }
  }

  void remove(Stroke stroke) {
    final span = _boxes.remove(stroke);
    if (span == null) return;
    final (x0, y0, x1, y1) = span;
    if (x1 < x0) {
      _cells[(0x7fffffff, 0)]?.removeWhere((s) => identical(s, stroke));
      return;
    }
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        _cells[(x, y)]?.removeWhere((s) => identical(s, stroke));
      }
    }
  }

  /// The strokes whose box might reach [area].
  Set<Stroke> near(Rect area) {
    final found = Set<Stroke>.identity();
    final (x0, y0, x1, y1) = _span(area);
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        if (_cells[(x, y)] case final list?) found.addAll(list);
      }
    }
    if (_cells[(0x7fffffff, 0)] case final list?) found.addAll(list);
    return found;
  }
}
