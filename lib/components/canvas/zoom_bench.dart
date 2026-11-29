import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vector_math/vector_math_64.dart';

/// A pinch played by the app itself, for measuring zoom on a device without
/// a hand on it (lag builds only). Two fingers can't be sent over adb: the
/// touchscreen refuses writes from the shell.
///
/// `adb shell touch /sdcard/Android/data/<app>/files/zoom-bench` starts one
/// on the note that's open: the page zooms in to 3x, out to 0.6x and back,
/// twice, as two fingers in the middle of the screen would, then lifts. The
/// frame times go to `zoom-bench.json` in the same folder.
class ZoomBench {
  ZoomBench({
    required this.controller,
    required this.viewport,
    required this.begin,
    required this.end,
  });

  final TransformationController controller;

  /// The canvas's size, to zoom around its middle.
  final Size Function() viewport;

  /// Called as the fingers would land and start zooming, and as they lift.
  final VoidCallback begin, end;

  Timer? _poll;
  var _running = false;

  /// Looks for the start file every 2 seconds.
  void start() {
    _poll ??= Timer.periodic(const Duration(seconds: 2), (_) => _check());
  }

  void dispose() {
    _poll?.cancel();
    _poll = null;
  }

  Future<void> _check() async {
    if (_running) return;
    final dir = await getExternalStorageDirectory();
    if (dir == null) return;
    final trigger = File('${dir.path}/zoom-bench');
    if (!trigger.existsSync()) return;
    trigger.deleteSync();
    _running = true;
    try {
      await _run(dir);
    } finally {
      _running = false;
    }
  }

  /// The zoom at [t] (0 to 1) of one cycle: 1 -> 3 -> 0.6 -> 1.
  static double _zoomAt(double t) {
    double ease(double x) => x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2;
    if (t < 0.35) return 1 + 2 * ease(t / 0.35);
    if (t < 0.8) return 3 - 2.4 * ease((t - 0.35) / 0.45);
    return 0.6 + 0.4 * ease((t - 0.8) / 0.2);
  }

  Future<void> _run(Directory dir) async {
    final during = <FrameTiming>[], after = <FrameTiming>[];
    var pinching = true;
    void record(List<FrameTiming> timings) =>
        (pinching ? during : after).addAll(timings);
    SchedulerBinding.instance.addTimingsCallback(record);

    final from = controller.value.clone();
    final scale0 = from.getMaxScaleOnAxis();
    final size = viewport();
    final pivot = Vector3(size.width / 2, size.height / 2, 0);
    const cycle = Duration(milliseconds: 3000);
    const cycles = 2;

    begin();
    final done = Completer<void>();
    Duration? t0;
    void frame(Duration now) {
      t0 ??= now;
      final elapsed = (now - t0!).inMicroseconds / cycle.inMicroseconds;
      if (elapsed >= cycles) {
        done.complete();
        return;
      }
      final scale = scale0 * _zoomAt(elapsed % 1);
      controller.value =
          Matrix4.translation(
            (from.getTranslation() - pivot) * (scale / scale0) + pivot,
          )..scaleByDouble(scale, scale, scale, 1);
      SchedulerBinding.instance.scheduleFrameCallback(frame);
    }

    SchedulerBinding.instance.scheduleFrameCallback(frame);
    SchedulerBinding.instance.scheduleFrame();
    await done.future;
    pinching = false;
    end();
    // the page made sharp again after the fingers lift
    await Future<void>.delayed(const Duration(seconds: 3));
    SchedulerBinding.instance.removeTimingsCallback(record);

    Map<String, Object> stats(List<FrameTiming> frames) {
      String pct(List<int> us) {
        if (us.isEmpty) return '-';
        us.sort();
        double at(double p) => us[min(us.length - 1, (us.length * p).floor())] / 1000;
        return '${at(0.5).toStringAsFixed(1)}/${at(0.95).toStringAsFixed(1)}/${(us.last / 1000).toStringAsFixed(1)}';
      }

      return {
        'frames': frames.length,
        'over 11 ms': frames
            .where((f) => f.totalSpan > const Duration(microseconds: 11100))
            .length,
        'build p50/p95/max': pct([
          for (final f in frames) f.buildDuration.inMicroseconds,
        ]),
        'raster p50/p95/max': pct([
          for (final f in frames) f.rasterDuration.inMicroseconds,
        ]),
        'total p50/p95/max': pct([
          for (final f in frames) f.totalSpan.inMicroseconds,
        ]),
      };
    }

    File('${dir.path}/zoom-bench.json').writeAsStringSync(
      jsonEncode({
        'pinch seconds': cycles * cycle.inMilliseconds / 1000,
        'pinching': stats(during),
        'after lifting': stats(after),
      }),
    );
  }
}
