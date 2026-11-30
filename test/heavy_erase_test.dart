import 'dart:math';

import 'package:badnotes/components/canvas/_stroke.dart';
import 'package:sbn/tool_id.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:sbn/has_size.dart';

/// A page-filling fountain-pen scribble, as the owner tests heavy pages.
Stroke _scribble() => Stroke(
    color: Colors.black,
    pressureEnabled: false,
    options: StrokeOptions(size: 4, isComplete: true),
    pageIndex: 0,
    page: const HasSize(Size(1000, 1400)),
    toolId: ToolId.fountainPen,
  )
  ..addPoints([
    for (var i = 0; i < 6000; i++)
      Offset(
        500 + 450 * sin(i / 37),
        100 + (i / 6000) * 1200 + 40 * cos(i / 11),
      ),
  ]);

void main() {
  // The eraser used to hand every piece it cut the whole stroke's holes:
  // a full-page scribble erased over became hundreds of pieces each with
  // every hole, and saving, opening and erasing grew with pieces x holes.
  test('a heavily erased scribble: each piece keeps only its own holes', () {
    var strokes = [_scribble()];
    final random = Random(1);
    final watch = Stopwatch()..start();
    for (var sweep = 0; sweep < 60; sweep++) {
      final y = 100.0 + random.nextDouble() * 1200;
      final a = Offset(50, y), b = Offset(950, y + random.nextDouble() * 80);
      // the eraser goes along in small moves, as a pen does
      for (var step = 0; step < 30; step++) {
        final from = Offset.lerp(a, b, step / 30)!;
        final to = Offset.lerp(a, b, (step + 1) / 30)!;
        strokes = [
          for (final s in strokes) ...s.eraseAlong(from, to, 12) ?? [s],
        ];
      }
    }
    final eraseMs = watch.elapsedMilliseconds;

    var holes = 0;
    for (final s in strokes) {
      final area = s.bounds.inflate(s.options.size / 2 + 1);
      for (final h in s.holes) {
        holes++;
        final c = h.center;
        final dx = c.dx - c.dx.clamp(area.left, area.right);
        final dy = c.dy - c.dy.clamp(area.top, area.bottom);
        expect(
          dx * dx + dy * dy <= h.radius * h.radius + 0.01,
          isTrue,
          reason: 'a piece carries a hole away from its line',
        );
      }
    }
    // each hole touches a piece or two, not every piece
    expect(holes, lessThan(strokes.length * 60));

    // saving and reading it again stays quick
    watch.reset();
    final json = [for (final s in strokes) s.toJson()];
    final back = [
      for (final j in json)
        Stroke.fromJson(
          j,
          fileVersion: 19,
          pageIndex: 0,
          page: const HasSize(Size(1000, 1400)),
        )..trimHolesToLine(),
    ];
    final roundTripMs = watch.elapsedMilliseconds;
    expect(back, hasLength(strokes.length));

    // generous bounds for a CI runner; they catch the old pieces x holes
    // growth (seconds), not small changes
    expect(eraseMs, lessThan(20000), reason: 'erasing took $eraseMs ms');
    expect(
      roundTripMs,
      lessThan(4000),
      reason: 'save and load took $roundTripMs ms',
    );
  });
}
