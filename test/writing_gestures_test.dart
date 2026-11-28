import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:badnotes/components/canvas/finger_taps.dart';
import 'package:badnotes/components/canvas/palm_rejection.dart';
import 'package:badnotes/data/editor/page.dart';
import 'package:badnotes/data/file_manager/file_manager.dart';
import 'package:badnotes/data/flavor_config.dart';
import 'package:badnotes/data/prefs.dart';
import 'package:badnotes/data/tools/laser_pointer.dart';
import 'package:badnotes/data/tools/pen.dart';
import 'package:badnotes/i18n/strings.g.dart';
import 'package:badnotes/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  setUp(FlavorConfig.setup);

  group('predicted tail', () {
    List<(Offset, Duration)> line(double pxPerMs, {int n = 6}) => [
      for (int i = 0; i < n; i++)
        (Offset(100 + i * 4 * pxPerMs, 100), Duration(milliseconds: i * 4)),
    ];

    test('runs on ahead of a fast pen, a frame at most', () {
      final (from, to) = Pen.predictTail(line(1), zoom: 1)!;
      expect(from, line(1).last.$1);
      expect(to.dx, greaterThan(from.dx), reason: 'the way the pen goes');
      expect((to - from).distance, closeTo(11, 0.01), reason: '11 ms at 1 px/ms');
    });

    test('is capped to a few screen pixels at any zoom', () {
      for (final zoom in [0.5, 1.0, 3.0]) {
        final (from, to) = Pen.predictTail(line(20), zoom: zoom)!;
        expect((to - from).distance * zoom, lessThanOrEqualTo(12.001));
      }
    });

    test('is off when the pen is slow, still or just started', () {
      expect(Pen.predictTail(line(0.05), zoom: 1), isNull);
      expect(Pen.predictTail(line(0), zoom: 1), isNull);
      expect(Pen.predictTail(line(1, n: 2), zoom: 1), isNull);
    });

    test('is never part of the stroke', () {
      final pen = Pen.ballpointPen();
      pen.onDragStart(const Offset(100, 100), EditorPage(), 0, null);
      for (int i = 1; i <= 20; i++) {
        pen.onDragUpdate(
          Offset(100 + i * 8.0, 100 + sin(i / 3) * 20),
          null,
          time: Duration(milliseconds: i * 4),
        );
      }
      expect(Pen.recentSamples, isNotEmpty);
      final live = Pen.currentStroke!;
      expect(live.length, 21, reason: 'only the points the pen was at');
      final done = pen.onDragEnd()!;
      expect(done.length, 21);
      expect(Pen.recentSamples, isEmpty, reason: 'nothing left to draw');
      for (final p in done.centerPoints) {
        expect(p.dx, lessThanOrEqualTo(100 + 20 * 8.0 + 0.01));
      }
    });
  });

  test('two-finger taps undo (twice for two), three-finger taps redo', () {
    var undos = 0, redos = 0;
    final taps = FingerTaps(
      onTwoFingerTap: () => undos++,
      onThreeFingerTap: () => redos++,
    );
    var t = 0;
    void tap(int fingers) {
      for (int f = 0; f < fingers; f++) {
        taps.handle(
          PointerDownEvent(
            pointer: t * 10 + f,
            kind: .touch,
            timeStamp: Duration(milliseconds: t * 300),
          ),
        );
      }
      for (int f = 0; f < fingers; f++) {
        taps.handle(
          PointerUpEvent(
            pointer: t * 10 + f,
            kind: .touch,
            timeStamp: Duration(milliseconds: t * 300 + 80),
          ),
        );
      }
      t++;
    }

    tap(2);
    tap(2);
    expect(undos, 2);
    tap(3);
    tap(3);
    expect(redos, 2);
  });

  test('a resting palm is ignored longer after the laser lifts', () {
    PalmRejection.reset();
    addTearDown(PalmRejection.reset);
    final normal = PalmRejection.afterLift;
    PalmRejection.laserActive = true;
    expect(PalmRejection.afterLift, greaterThan(normal));
    expect(
      PalmRejection.afterLift.inMilliseconds,
      greaterThanOrEqualTo(PalmRejection.laserAfterLiftMs),
    );
  });

  group('hold a loop to lasso', () {
    List<Offset> circle({double gap = 0}) => [
      for (int i = 0; i <= 40; i++)
        const Offset(200, 200) +
            Offset.fromDirection((2 * pi - gap) * i / 40, 80),
    ];

    test('a loop round something is a loop', () {
      expect(EditorState.isClosedLoop(circle()), isTrue);
    });

    test('handwriting and an open curve are not', () {
      // "mmm": humps going along, ending far from where they began
      final mmm = [
        for (int i = 0; i <= 60; i++)
          Offset(100 + i * 5.0, 200 - (sin(i / 60 * 3 * pi)).abs() * 40),
      ];
      expect(EditorState.isClosedLoop(mmm), isFalse);
      expect(EditorState.isClosedLoop(circle(gap: pi)), isFalse);
      // a small letter o is too short to lasso with
      final o = [
        for (int i = 0; i <= 20; i++)
          const Offset(50, 50) + Offset.fromDirection(2 * pi * i / 20, 8),
      ];
      expect(EditorState.isClosedLoop(o), isFalse);
    });

    test('only just after the loop was drawn', () {
      final at = DateTime(2026);
      bool within(int ms) => EditorState.inLoopHoldWindow(
        at,
        at.add(Duration(milliseconds: ms)),
      );
      expect(within(0), isTrue);
      expect(within(1400), isTrue);
      expect(within(1600), isFalse);
      expect(within(-10), isFalse);
    });
  });

  testGoldens('the laser held still shows no menu, a pen does', (
    tester,
  ) async {
    setupMockPathProvider();
    setupMockPrinting();
    FlavorConfig.setup();
    await tester.runAsync(FileManager.init);
    await tester.pumpWidget(
      TranslationProvider(
        child: ScreenshotApp(
          device: GoldenScreenshotDevices.androidPhone.device,
          home: Editor(),
        ),
      ),
    );
    final editor = tester.state<EditorState>(find.byType(Editor));
    addTearDown(editor.cancelAutosaveAndMarkSaved);
    await tester.pump();
    final spot = tester.getCenter(find.byType(Editor));

    Future<void> hold() async {
      final pen = await tester.startGesture(spot, kind: .stylus);
      await tester.pump(const Duration(milliseconds: 800));
      await pen.up();
      await tester.pump(const Duration(milliseconds: 100));
    }

    editor.currentTool = LaserPointer.currentLaserPointer;
    await hold();
    expect(find.text('Add link'), findsNothing);

    editor.currentTool = Pen.currentPen;
    stows.holdLoopToLasso.value = false;
    addTearDown(() => stows.holdLoopToLasso.value = true);
    await hold();
    expect(find.text('Add link'), findsOneWidget);
  });
}
