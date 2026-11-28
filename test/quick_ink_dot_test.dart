import 'package:badnotes/components/home/quick_ink.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a tap on a quick note is a dot as wide as the pen', () {
    const width = 400.0;
    for (final points in [
      [0.5, 0.5, 0.05], // one point, light stylus touch
      [0.5, 0.5, 0.05, 0.501, 0.5, 0.3], // a jiggle under half the width
    ]) {
      final stroke = BoardStroke(
        tool: QuickTool.fountain,
        color: const Color(0xFF000000),
        points: points,
      );
      expect(stroke.isDot, isTrue);
      final bounds = stroke.pathFor(width).getBounds();
      expect(bounds.width, closeTo(stroke.size * width, 0.01));
      expect(bounds.center, const Offset(200, 200));
    }
  });

  test('a short line is not a dot', () {
    const stroke = BoardStroke(
      tool: QuickTool.ball,
      color: Color(0xFF000000),
      points: [0.5, 0.5, 0.5, 0.55, 0.5, 0.5],
    );
    expect(stroke.isDot, isFalse);
  });
}
