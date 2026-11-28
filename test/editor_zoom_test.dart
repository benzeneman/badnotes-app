import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:badnotes/components/canvas/canvas_gesture_detector.dart';
import 'package:badnotes/components/canvas/image/editor_image.dart';
import 'package:badnotes/data/extensions/matrix4_extensions.dart';

void main() {
  const containerBounds = BoxConstraints(
    minWidth: 100,
    maxWidth: 100,
    minHeight: 200,
    maxHeight: 200,
  );

  test('Zoom in with Ctrl +', () {
    final oldMatrix = Matrix4.identity();
    final newMatrix = CanvasGestureDetectorState.setZoom(
      scaleDelta: 0.1,
      transformation: oldMatrix,
      containerBounds: containerBounds,
    );
    expect(newMatrix, isNotNull);
    final scale = newMatrix!.approxScale;
    expect(scale, 1.1);
    final translation = newMatrix.getTranslation();
    expect(translation.x, moreOrLessEquals(-5));
    expect(translation.y, moreOrLessEquals(-10));
  });

  test('Zoom out with Ctrl -', () {
    final oldMatrix = Matrix4.identity();
    final newMatrix = CanvasGestureDetectorState.setZoom(
      scaleDelta: -0.1,
      transformation: oldMatrix,
      containerBounds: containerBounds,
    );
    expect(newMatrix, isNotNull);
    final scale = newMatrix!.approxScale;
    expect(scale, 0.9);
    final translation = newMatrix.getTranslation();
    expect(translation.x, moreOrLessEquals(5));
    expect(translation.y, moreOrLessEquals(10));
  });

  test('Zoom in with Ctrl + and translation', () {
    final oldMatrix = Matrix4.translationValues(100, 100, 0);
    final newMatrix = CanvasGestureDetectorState.setZoom(
      scaleDelta: 0.1,
      transformation: oldMatrix,
      containerBounds: containerBounds,
    );
    expect(newMatrix, isNotNull);
    final scale = newMatrix!.approxScale;
    expect(scale, 1.1);
    final translation = newMatrix.getTranslation();
    expect(translation.x, moreOrLessEquals(105));
    expect(translation.y, moreOrLessEquals(100));
  });

  test('Zoom in with Ctrl + above max zoom', () {
    final oldMatrix = Matrix4.identity()
      ..scaleByDouble(
        CanvasGestureDetector.kMaxScale,
        CanvasGestureDetector.kMaxScale,
        CanvasGestureDetector.kMaxScale,
        1,
      );
    final newMatrix = CanvasGestureDetectorState.setZoom(
      scaleDelta: 0.1,
      transformation: oldMatrix,
      containerBounds: containerBounds,
    );
    expect(newMatrix, isNull);
  });

  test('Zoom out with Ctrl - below min zoom', () {
    final oldMatrix = Matrix4.identity()
      ..scaleByDouble(
        CanvasGestureDetector.kMinScale,
        CanvasGestureDetector.kMinScale,
        CanvasGestureDetector.kMinScale,
        1,
      );
    final newMatrix = CanvasGestureDetectorState.setZoom(
      scaleDelta: -0.1,
      transformation: oldMatrix,
      containerBounds: containerBounds,
    );
    expect(newMatrix, isNull);
  });

  group('PDF page raster size', () {
    // an A4 page in points, laid out 2000 by 2828 device pixels
    const page = Size(595, 842);
    const laidOut = Size(2000, 2828);
    Size raster(double scale, {double zoom = 1}) => PdfEditorImage.rasterSize(
      laidOut: laidOut,
      page: page,
      scale: scale,
      devicePixelRatio: 2,
      zoom: zoom,
    );
    // pixels across the page as it shows at [scale]
    double shown(double scale) =>
        min(laidOut.width / page.width, laidOut.height / page.height) *
        scale /
        2 *
        page.width;

    test('twice as big as it shows, to zoom in without going soft', () {
      expect(raster(0.5).width, closeTo(shown(0.5) * 2, 0.01));
    });

    test('zoomed out, only as big as it shows', () {
      expect(raster(0.5, zoom: 0.5).width, closeTo(shown(0.5), 0.01));
    });

    test('no more than 6M pixels, and never smaller than it shows', () {
      final big = raster(1.68);
      expect(big.width * big.height, lessThanOrEqualTo(6000000 * 1.0001));
      expect(big.width, greaterThanOrEqualTo(shown(1.68)));
    });

    test('never past 300 dpi', () {
      final small = PdfEditorImage.rasterSize(
        laidOut: const Size(400, 566),
        page: const Size(100, 141),
        scale: 4,
        devicePixelRatio: 1,
      );
      expect(small.width, closeTo(100 * 300 / 72, 0.01));
    });
  });
}
