import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:badnotes/components/canvas/_stroke.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

/// A quick pencil line: its points 30 apart, as a fast hand leaves them.
Stroke _quickPencil() => Stroke(
  color: const Color(0xFF000000),
  pressureEnabled: false,
  options: StrokeOptions(size: 9, isComplete: true),
  pageIndex: 0,
  page: const HasSize(Size(1000, 1000)),
  toolId: ToolId.pencil,
)..addPoints([for (double x = 100; x <= 700; x += 30) Offset(x, 300)]);

void main() {
  test('one cut through a quick pencil line: the grains stay put and only '
      'those under the eraser go', () {
    final line = _quickPencil();
    final before = line.pencilGrain;
    const at = Offset(400, 300), radius = 12.0;
    final pieces = line.eraseAlong(at, at, radius)!;
    expect(pieces, hasLength(2));

    // every grain left is one the line had, in the same place
    final had = <(double, double)>{
      for (int i = 0; i + 1 < before.length; i += 2) (before[i], before[i + 1]),
    };
    var left = 0;
    for (final piece in pieces) {
      final g = piece.pencilGrain;
      for (int i = 0; i + 1 < g.length; i += 2) {
        expect(had.contains((g[i], g[i + 1])), isTrue);
        left++;
      }
    }
    // and all of the line's grains away from the eraser are still there,
    // between the far-apart points too (they used to go missing)
    var away = 0;
    for (final (x, y) in had) {
      if ((Offset(x, y) - at).distance > radius + 9) away++;
    }
    expect(left, greaterThanOrEqualTo(away));
  });
}
