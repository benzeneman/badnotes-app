import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:badnotes/components/canvas/_stroke.dart';
import 'package:badnotes/data/editor/editor_history.dart';
import 'package:badnotes/data/flavor_config.dart';
import 'package:badnotes/data/prefs.dart';
import 'package:badnotes/data/tools/eraser.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

Stroke _line(Offset a, Offset b) => Stroke(
  color: Stroke.defaultColor,
  pressureEnabled: false,
  options: StrokeOptions(size: 1, isComplete: true),
  pageIndex: 0,
  page: const HasSize(Size(500, 500)),
  toolId: .fountainPen,
)..addPoints([a, b, b]);

void main() {
  setUp(FlavorConfig.setup);

  test('stroke eraser removes touched strokes whole', () {
    Eraser.type = EraserType.stroke;
    final hit = _line(const Offset(0, 50), const Offset(400, 50));
    final far = _line(const Offset(0, 300), const Offset(400, 300));
    final strokes = [hit, far];
    // eraser crosses the middle of the long line, far from its points
    Eraser().erase(strokes, const Offset(200, 0), const Offset(200, 100), 1);
    expect(strokes, [far]);
    expect(Eraser().onDragEnd(), isNull); // new eraser, nothing recorded
  });

  test('precise eraser cuts a stroke in two', () {
    Eraser.type = EraserType.standard;
    final eraser = Eraser();
    final strokes = [_line(const Offset(0, 50), const Offset(400, 50))];
    eraser.erase(strokes, const Offset(200, 0), const Offset(200, 100), 1);
    expect(strokes.length, 2);
    final change = eraser.onDragEnd();
    expect(change, isA<HistoricReplace>());
  });

  group('Highlighter', () {
    Stroke filled() =>
        Stroke(
          color: Colors.yellow.withAlpha(100),
          pressureEnabled: false,
          options: StrokeOptions(size: 20, streamline: 0.8, isComplete: true),
          pageIndex: 0,
          page: const HasSize(Size(500, 500)),
          toolId: .highlighter,
        )..addPoints([
          // back and forth, filling a box
          for (int i = 0; i < 6; i++) ...[
            Offset(i.isEven ? 0 : 200, 10 + i * 16.0),
            Offset(i.isEven ? 200 : 0, 18 + i * 16.0),
          ],
        ]);

    test('stretched taller, it widens by as much', () {
      expect(filled().stretchAcross(1, 2), closeTo(2, 0.05));
      expect(filled().stretchAcross(2, 1), closeTo(1, 0.05));
    });

    test('the precise eraser rubs out every one under it at once', () {
      Eraser.type = EraserType.standard;
      // the same highlighter, over itself four times
      final strokes = [filled(), filled(), filled(), filled()];
      final eraser = Eraser();
      eraser.erase(strokes, const Offset(100, -10), const Offset(100, 120), 1);
      expect(strokes, hasLength(4)); // still whole strokes, as one layer
      for (final stroke in strokes) {
        expect(stroke.holes, isNotEmpty);
        // a straight line of holes down the eraser's way
        for (final hole in stroke.holes) {
          expect(hole.center.dx, closeTo(100, 0.01));
        }
      }
      expect(eraser.onDragEnd(), isA<HistoricReplace>());
    });

    test('the stroke eraser takes it whole', () {
      Eraser.type = EraserType.stroke;
      final strokes = [filled()];
      Eraser().erase(
        strokes,
        const Offset(100, -10),
        const Offset(100, 120),
        1,
      );
      expect(strokes, isEmpty);
    });

    test('old holes are drawn clipped to what they leave', () {
      final stroke = filled()
        ..holes = [(center: const Offset(100, 20), radius: 3.0)];
      final area = stroke.bounds.inflate(stroke.options.size + 2);
      final kept = stroke.keptRegion(area)!;
      expect(kept.contains(const Offset(100, 20)), isFalse);
      expect(kept.contains(area.topLeft + const Offset(1, 1)), isTrue);
      // worked out once, and a copy (as the eraser makes) reuses it
      expect(identical(stroke.keptRegion(area), kept), isTrue);
      expect(identical(stroke.copy().keptRegion(area), kept), isTrue);
    });

    test('old holes across a pen stroke become cuts when loaded', () {
      final stroke = Stroke(
        color: Colors.black,
        pressureEnabled: false,
        options: StrokeOptions(size: 20, isComplete: true),
        pageIndex: 0,
        page: const HasSize(Size(500, 500)),
        toolId: .fountainPen,
      )..addPoints([const Offset(0, 50), const Offset(200, 50)]);
      stroke.holes = [
        // an old standard eraser cut, straight down the middle
        for (double y = 0; y <= 110; y += 4)
          (center: Offset(100, y), radius: 13.0),
        // and a small precision hole elsewhere
        (center: const Offset(20, 10), radius: 3.0),
      ];
      final pieces = stroke.withoutWideHoles();
      expect(pieces.length, greaterThan(1));
      for (final piece in pieces) {
        expect(piece.holes, hasLength(1)); // only the small one is left
        for (final p in piece.centerPoints) {
          expect((p.dx - 100).abs(), greaterThan(12));
        }
      }
    });

    test('a stroke without wide holes stays as it is', () {
      final stroke = filled()
        ..holes = [(center: const Offset(20, 10), radius: 3.0)];
      expect(stroke.withoutWideHoles().single, same(stroke));
      // and highlighter keeps its holes: they're drawn into its layer
      final rubbed = filled()
        ..holes = [(center: const Offset(100, 20), radius: 30.0)];
      expect(rubbed.withoutWideHoles().single, same(rubbed));
      final plain = filled();
      expect(plain.withoutWideHoles().single, same(plain));
    });

    test('a saved eraser keeps erasing as it did: standard', () {
      for (final saved in [0, 1]) {
        stows.eraserType.value = saved;
        expect(Eraser.type, EraserType.standard);
      }
      stows.eraserType.value = 2;
      expect(Eraser.type, EraserType.stroke);
      Eraser.type = EraserType.precision;
      expect(stows.eraserType.value, 3);
      expect(Eraser.type, EraserType.precision);
      expect(Eraser.screenRadius, Eraser.precisionRadius);
      Eraser.type = EraserType.standard;
      expect(stows.eraserType.value, 0);
      expect(Eraser.screenRadius, stows.eraserRadius.value);
    });

    test('the eraser filter without highlighter leaves it alone', () {
      final filter = stows.eraserFilter.value;
      addTearDown(() => stows.eraserFilter.value = filter);
      stows.eraserFilter.value = ['pen', 'pencil', 'tape'];
      for (final type in EraserType.values) {
        Eraser.type = type;
        final marker = filled();
        final strokes = [marker];
        Eraser().erase(
          strokes,
          const Offset(100, -10),
          const Offset(100, 120),
          1,
        );
        expect(strokes, [marker], reason: '$type');
        expect(marker.holes, isEmpty, reason: '$type');
      }
    });
  });

  group('Exact partial erase', () {
    Stroke drawn(ToolId tool, {double size = 4, bool pressure = false}) =>
        Stroke(
          color: Colors.black,
          pressureEnabled: pressure,
          options: StrokeOptions(size: size, isComplete: true),
          pageIndex: 0,
          page: const HasSize(Size(500, 500)),
          toolId: tool,
        )..addPoints([for (var x = 0.0; x <= 400; x += 7) Offset(x, 50)]);

    Stroke reloaded(Stroke stroke) => Stroke.fromJson(
      stroke.toJson(),
      fileVersion: 19,
      pageIndex: 0,
      page: const HasSize(Size(500, 500)),
    );

    for (final tool in [ToolId.fountainPen, ToolId.pencil, ToolId.brushPen]) {
      test('$tool: cut where the eraser went, with flat ends', () {
        final line = drawn(tool);
        final pieces = line.eraseAlong(
          const Offset(200, 0),
          const Offset(200, 100),
          10,
        )!;
        expect(pieces, hasLength(2));
        final (left, right) = (pieces.first, pieces.last);
        expect(left.points.last.x, closeTo(190, 0.5));
        expect(left.points.last.y, closeTo(50, 0.5));
        expect(right.points.first.x, closeTo(210, 0.5));
        // flat cut ends, no taper; the stroke's own ends as they were
        expect(left.options.end.cap, isFalse);
        expect(left.options.end.taperEnabled, isFalse);
        expect(right.options.start.cap, isFalse);
        expect(right.options.start.taperEnabled, isFalse);
        expect(left.options.start.cap, isTrue);
        expect(right.options.end.cap, isTrue);
        // and so when saved and opened again
        expect(reloaded(right).options.start.cap, isFalse);
        expect(reloaded(left).options.end.cap, isFalse);
        // the ink stops at the eraser's edge
        for (final piece in pieces) {
          for (final p in piece.highQualityPolygon) {
            expect((p.dx - 200).abs(), greaterThan(10 - 0.5), reason: '$p');
          }
        }
      });
    }

    test('erased all along: nothing left, no pieces', () {
      for (final tool in [ToolId.fountainPen, ToolId.pencil, ToolId.ballpointPen]) {
        final line = drawn(tool);
        expect(
          line.eraseAlong(const Offset(-20, 50), const Offset(420, 50), 10),
          isEmpty,
          reason: '$tool',
        );
      }
      Eraser.type = EraserType.standard;
      final strokes = [drawn(ToolId.fountainPen)];
      final eraser = Eraser();
      eraser.erase(strokes, const Offset(-20, 50), const Offset(420, 50), 1);
      expect(strokes, isEmpty);
      expect(eraser.onDragEnd(), isA<HistoricDelete>());
    });

    test('a ball pen line ends just at the eraser, round end and all', () {
      final line = drawn(ToolId.ballpointPen);
      final pieces = line.eraseAlong(
        const Offset(200, 0),
        const Offset(200, 100),
        10,
      )!;
      expect(pieces.first.points.last.x, closeTo(190 - 2, 0.5));
      expect(pieces.last.points.first.x, closeTo(210 + 2, 0.5));
    });

    test('a diagonal pass cuts exactly at the swept circle', () {
      final line = drawn(ToolId.fountainPen);
      final pieces = line.eraseAlong(
        const Offset(150, 0),
        const Offset(250, 100),
        10,
      )!;
      expect(pieces, hasLength(2));
      // the line meets the eraser's way at (200, 50), at 45 degrees
      const half = 10 * sqrt2;
      expect(pieces.first.points.last.x, closeTo(200 - half, 0.5));
      expect(pieces.last.points.first.x, closeTo(200 + half, 0.5));
    });

    test('ink away from the cut keeps its steadied line', () {
      final line = drawn(ToolId.fountainPen, pressure: true)
        ..options.streamline = 0.6;
      final before = line.highQualityPolygon;
      final pieces = line.eraseAlong(
        const Offset(200, 0),
        const Offset(200, 100),
        10,
      )!;
      final right = pieces.last;
      // every outline point of the piece well past the cut is one the
      // whole stroke had
      bool near(Offset p) => before.any((q) => (p - q).distance < 0.05);
      for (final p in right.highQualityPolygon) {
        if (p.dx > 260 && p.dx < 380) expect(near(p), isTrue, reason: '$p');
      }
    });

    test('pencil grain away from the cut stays exactly as it was', () {
      final line = drawn(ToolId.pencil, size: 6);
      Set<(double, double)> grains(Float32List list, bool Function(double) keep) => {
        for (var i = 0; i < list.length; i += 2)
          if (keep(list[i])) (list[i], list[i + 1]),
      };
      final before = line.pencilGrain;
      final pieces = line.eraseAlong(
        const Offset(200, 0),
        const Offset(200, 100),
        10,
      )!;
      bool away(double x) => (x - 200).abs() > 20;
      final after = <(double, double)>{
        for (final piece in pieces) ...grains(piece.pencilGrain, away),
      };
      expect(after, grains(before, away));
      // none where the eraser went
      for (final piece in pieces) {
        expect(grains(piece.pencilGrain, (x) => (x - 200).abs() < 10), isEmpty);
      }
      // opened again, the grain comes out the same away from the cuts: it
      // doesn't depend on where the line starts
      final left = pieces.first;
      bool start(double x) => x < 150;
      expect(
        grains(reloaded(left).pencilGrain, start),
        grains(left.pencilGrain, start),
      );
      expect(
        grains(reloaded(line).pencilGrain, (_) => true),
        grains(before, (_) => true),
      );
    });

    test('the stroke eraser takes the whole stroke', () {
      Eraser.type = EraserType.stroke;
      addTearDown(() => Eraser.type = EraserType.standard);
      final strokes = [drawn(ToolId.fountainPen)];
      Eraser().erase(strokes, const Offset(200, 40), const Offset(200, 60), 1);
      expect(strokes, isEmpty);
    });

    test('erase highlighter only leaves pen ink', () {
      Eraser.type = EraserType.standard;
      final filter = stows.eraserFilter.value;
      addTearDown(() => stows.eraserFilter.value = filter);
      stows.eraserFilter.value = ['highlighter'];
      final pen = drawn(ToolId.fountainPen);
      final marker = drawn(ToolId.highlighter, size: 20);
      final strokes = [pen, marker];
      Eraser().erase(strokes, const Offset(200, 0), const Offset(200, 100), 1);
      expect(strokes.first, same(pen));
      expect(strokes.last.holes, isNotEmpty);
    });

    test('the grid finds what going through every stroke finds', () {
      final random = Random(7);
      Offset spot() =>
          Offset(random.nextDouble() * 1000, random.nextDouble() * 1400);
      final strokes = [
        for (var i = 0; i < 300; i++)
          Stroke(
            color: Colors.black,
            pressureEnabled: false,
            options: StrokeOptions(
              size: 1 + random.nextDouble() * 20,
              isComplete: true,
            ),
            pageIndex: 0,
            page: const HasSize(Size(1000, 1400)),
            toolId: ToolId.fountainPen,
          )..addPoints(() {
            var at = spot();
            return [
              for (var k = 0; k < 2 + random.nextInt(30); k++)
                at += Offset(
                  random.nextDouble() * 80 - 40,
                  random.nextDouble() * 80 - 40,
                ),
            ];
          }()),
      ];
      final grid = StrokeGrid()..addAll(strokes);
      // and kept up to date
      final gone = strokes.removeAt(5);
      grid.remove(gone);
      for (var i = 0; i < 500; i++) {
        final a = spot();
        final b = a + Offset(random.nextDouble() * 60, random.nextDouble() * 60);
        final radius = 2 + random.nextDouble() * 40;
        final brute = {
          for (final s in strokes)
            if (s.touchedBy(a, b, radius)) s,
        };
        final near = grid.near(Rect.fromPoints(a, b).inflate(radius));
        expect(near, isNot(contains(gone)));
        expect({
          for (final s in near)
            if (s.touchedBy(a, b, radius)) s,
        }, brute);
      }
    });

    test('one drag is one undo step, back to the very same strokes', () {
      Eraser.type = EraserType.standard;
      final originals = [
        drawn(ToolId.fountainPen),
        drawn(ToolId.pencil)..shift(const Offset(0, 30)),
      ];
      List<Object?> data(Stroke s) => [
        s.toolId,
        s.options.toJson().toString(),
        for (final p in s.points) (p.x, p.y, p.pressure),
      ];
      final saved = [for (final s in originals) data(s)];
      final strokes = List.of(originals);
      final eraser = Eraser();
      for (var y = 0.0; y < 100; y += 5) {
        eraser.erase(strokes, Offset(100 + y, y), Offset(105 + y, y + 5), 1);
      }
      expect(strokes.length, greaterThan(2));
      final change = eraser.onDragEnd() as HistoricReplace;
      expect(eraser.onDragEnd(), isNull);
      // undone: the pieces go, the strokes come back
      strokes
        ..removeWhere(change.added.contains)
        ..addAll(change.removed);
      expect(strokes.length, 2);
      for (final (i, s) in originals.indexed) {
        expect(strokes, contains(same(s)));
        expect(data(s), saved[i]);
      }
    });
  });
}
