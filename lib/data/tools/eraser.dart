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

/// How the eraser takes ink away.
enum EraserType {
  /// Rubs out just where the eraser goes: holes in highlighter, which is
  /// drawn as one layer, and pens cut into pieces.
  precision('Precision Eraser', 'Precise erasing for small details'),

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

  /// Saved as it was when there was a standard eraser too (1), between
  /// these two: that one now erases precisely, as GoodNotes has it.
  static EraserType get type =>
      stows.eraserType.value == 2 ? EraserType.stroke : EraserType.precision;
  static set type(EraserType type) =>
      stows.eraserType.value = type == EraserType.stroke ? 2 : 0;

  /// Whether strokes are cut instead of erased whole.
  static bool get precise => type != EraserType.stroke;

  /// Eraser radius in screen pixels, see [sizes].
  static double get screenRadius => stows.eraserRadius.value;
  static set screenRadius(double radius) => stows.eraserRadius.value = radius;

  /// Small, medium and large, in screen pixels.
  static const sizes = [16.0, 28.0, 56.0];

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
    for (int i = strokes.length - 1; i >= 0; i--) {
      final stroke = strokes[i];
      if (only != null && !only(stroke)) continue;
      if (!filter.contains(filterGroup(stroke.toolId))) continue;
      if (!stroke.touchedBy(from, to, radius)) continue;

      final type = Eraser.type;
      // The precise eraser rubs out just where it goes, by cutting round
      // holes along its way into the stroke (drawn clipped to what they
      // leave, see [CanvasPainter]). The gap is exactly the eraser's round
      // way, the same while erasing (the way cleared out of the page as it
      // was) and after; cut into pieces, the pieces' tapered ends poked
      // into the gap as spikes, and matched neither the way nor each other.
      // Not shapes (cut whole) or tape (a cut piece covers again).
      final holed =
          type == EraserType.precision &&
          stroke is! CircleStroke &&
          stroke is! RectangleStroke &&
          stroke.toolId != .tape;
      if (holed) {
        // on a copy of the stroke for this drag (for undo)
        final target = _added.contains(stroke)
            ? stroke
            : (stroke.copy()..drawOrder = stroke.drawOrder);
        _cutHoles(target, from, to, radius);
        // Kept in the list even once the holes cover it whole: removing it
        // mid-drag changed the stroke count, which rebuilt the whole page
        // image on that frame (300 ms on a scribbled page). Fully erased
        // strokes go together when the eraser lifts ([dropFullyErased]).
        if (identical(target, stroke)) {
          erased = true;
          continue;
        }
        strokes[i] = target;
        if (!_added.remove(stroke)) _removed.add(stroke);
        _added.add(target);
        erased = true;
        continue;
      }

      // The stroke eraser, and tape and shapes the precise eraser touches,
      // go whole (a cut tape piece would cover again where it was tapped
      // open).
      strokes.removeAt(i);
      if (!_added.remove(stroke)) _removed.add(stroke);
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
  /// Removes the strokes the holes now cover whole from [strokes], once the
  /// eraser lifts; kept in place during the drag so the count doesn't
  /// change (see [erase]).
  void dropFullyErased(List<Stroke> strokes) {
    strokes.removeWhere((stroke) {
      if (!_added.contains(stroke) || !stroke.erasedAway) return false;
      _added.remove(stroke);
      return true;
    });
  }

  Historic? onDragEnd() {
    final removed = _removed;
    final added = List.of(_added);
    _removed = [];
    _added.clear();
    if (removed.isEmpty) return null;
    if (added.isEmpty) return HistoricDelete(strokes: removed, images: []);
    return HistoricReplace(removed: removed, added: added);
  }
}
