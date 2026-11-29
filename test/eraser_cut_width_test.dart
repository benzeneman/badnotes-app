import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:badnotes/components/canvas/_stroke.dart';
import 'package:badnotes/data/flavor_config.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

/// A pen line across the page, written with a finger (no pressure): what's
/// left on each side of the precise eraser should be as wide right up to
/// the cut as the line was there, not thinned to a spike.
void main() {
  setUp(FlavorConfig.setup);

  for (final tool in [ToolId.fountainPen, ToolId.ballpointPen]) {
    for (final speedy in [false, true]) {
      test('$tool (speed ink $speedy): pieces as wide as the line at a cut',
          () {
        final stroke =
            Stroke(
                color: Colors.black,
                pressureEnabled: false,
                options: StrokeOptions(
                  size: 4,
                  thinning: 0.9,
                  streamline: 0,
                  isComplete: true,
                ),
                pageIndex: 0,
                page: const HasSize(Size(1000, 1000)),
                toolId: tool,
              )
              ..nib2 = true
              ..speedInk = speedy
              ..addPoints([
                // a scribble-like quick wavy line
                for (var i = 0; i < 400; i++)
                  Offset(50 + i * 2.0, 300 + 20 * sin(i / 15)),
              ]);
        double widthAt(Stroke s, double x) {
          final path = s.highQualityPath;
          // the line's thickness across x: how far up and down from its
          // middle the outline holds
          final y = 300 + 20 * sin(((x - 50) / 2) / 15);
          var up = 0.0, down = 0.0;
          while (up < 10 && path.contains(Offset(x, y - up - 0.1))) {
            up += 0.1;
          }
          while (down < 10 && path.contains(Offset(x, y + down + 0.1))) {
            down += 0.1;
          }
          return up + down;
        }

        final pieces = stroke.eraseAlong(
          const Offset(450, 200),
          const Offset(450, 400),
          10,
        )!;
        expect(pieces, hasLength(2));
        final left = pieces.first, right = pieces.last;
        final report = StringBuffer();
        for (final x in [380.0, 400.0, 420.0, 430.0, 435.0, 438.0]) {
          report.writeln(
            'x $x: line ${widthAt(stroke, x).toStringAsFixed(2)} '
            'piece ${widthAt(left, x).toStringAsFixed(2)}',
          );
        }
        for (final x in [462.0, 465.0, 470.0, 480.0, 500.0, 520.0]) {
          report.writeln(
            'x $x: line ${widthAt(stroke, x).toStringAsFixed(2)} '
            'piece ${widthAt(right, x).toStringAsFixed(2)}',
          );
        }
        for (final x in [400.0, 420.0, 430.0, 435.0]) {
          expect(
            widthAt(left, x),
            closeTo(widthAt(stroke, x), widthAt(stroke, x) * 0.2 + 0.2),
            reason: '$report',
          );
        }
        for (final x in [465.0, 470.0, 480.0, 500.0]) {
          expect(
            widthAt(right, x),
            closeTo(widthAt(stroke, x), widthAt(stroke, x) * 0.2 + 0.2),
            reason: '$report',
          );
        }
      });
    }
  }
}
