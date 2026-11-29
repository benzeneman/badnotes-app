import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:badnotes/components/canvas/bench_flags.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vector_math/vector_math_64.dart';

/// A pinch played by the app itself, for measuring zoom on a device without
/// a hand on it (lag builds only). Two fingers can't be sent over adb: the
/// touchscreen refuses writes from the shell.
///
/// A file `/sdcard/Android/data/<app>/files/zoom-bench` starts one on the
/// note that's open: the page zooms in to 3x, out to 0.6x and back, as two
/// fingers would, then lifts. The frame times go to `zoom-bench.json` in the
/// same folder. The file may hold options as JSON: `pivot` ("middle" or
/// "corner"), `cycleMs` (one in-out cycle, 3000), `cycles` (2), and the
/// [BenchFlags] `noInk`, `noBackground`, `noPinchPicture`, `noPaperPicture`,
/// `noChrome`.
///
/// `write` (points, e.g. 1500): first a scribble written with a stylus in
/// `writeMs` (2000), crossing itself as a hand scribbles, then `afterMs`
/// (1500) with the pen lifted, measured as "writing" and "after pen lift";
/// `pinch: false` stops there. Use a note kept for testing: the scribble
/// stays on it. `startZoom` (e.g. 0.3, zoomed out all the way): the zoom
/// the page is put at first.
class ZoomBench {
  ZoomBench({
    required this.controller,
    required this.viewport,
    required this.origin,
    required this.begin,
    required this.end,
  });

  final TransformationController controller;

  /// The canvas's size, to zoom around its middle.
  final Size Function() viewport;

  /// Where the canvas is on the screen, for a stroke written on it.
  final Offset Function() origin;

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
    var options = <String, dynamic>{};
    try {
      final text = trigger.readAsStringSync().trim();
      if (text.isNotEmpty) options = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {}
    trigger.deleteSync();
    _running = true;
    BenchFlags.noInk = options['noInk'] == true;
    BenchFlags.noBackground = options['noBackground'] == true;
    BenchFlags.noPinchPicture = options['noPinchPicture'] == true;
    BenchFlags.noPaperPicture = options['noPaperPicture'] == true;
    BenchFlags.noChrome = options['noChrome'] == true;
    BenchFlags.lowFilter = options['lowFilter'] == true;
    BenchFlags.pinchMegapixels =
        (options['pinchMP'] as num?)?.toDouble() ?? 4.0;
    BenchFlags.changed.value++;
    try {
      // the pages painted with the switches first
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await _run(dir, options);
    } finally {
      BenchFlags.noInk = false;
      BenchFlags.noBackground = false;
      BenchFlags.noPinchPicture = false;
      BenchFlags.noPaperPicture = false;
      BenchFlags.noChrome = false;
      BenchFlags.lowFilter = false;
      BenchFlags.pinchMegapixels = 4.0;
      BenchFlags.changed.value++;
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

  /// A stylus scribble of [count] points over [time], in the middle of the
  /// canvas: up and down loops drifting across, as a hand scribbles.
  Future<void> _scribble(int count, Duration time) async {
    final size = viewport();
    final at = origin();
    final middle = at + Offset(size.width / 2, size.height / 2);
    final width = size.width * 0.3, height = size.height * 0.4;
    Offset point(int i) {
      final t = i / max(count - 1, 1);
      final loop = t * count / 60 * 2 * pi;
      return middle +
          Offset(
            (t - 0.5) * width + cos(loop * 0.5) * width * 0.08,
            sin(loop) * height / 2,
          );
    }

    const pointer = 9999;
    final binding = GestureBinding.instance;
    final start = Stopwatch()..start();
    Duration stamp() => start.elapsed;
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        kind: PointerDeviceKind.stylus,
        position: point(0),
        pressure: 0.5,
        timeStamp: stamp(),
      ),
    );
    var sent = 1;
    final done = Completer<void>();
    void frame(Duration _) {
      final due = min(
        count,
        (start.elapsedMicroseconds / time.inMicroseconds * count).ceil(),
      );
      for (; sent < due; sent++) {
        final p = point(sent);
        binding.handlePointerEvent(
          PointerMoveEvent(
            pointer: pointer,
            kind: PointerDeviceKind.stylus,
            position: p,
            delta: p - point(sent - 1),
            pressure: 0.5,
            timeStamp: stamp(),
          ),
        );
      }
      if (sent >= count) {
        binding.handlePointerEvent(
          PointerUpEvent(
            pointer: pointer,
            kind: PointerDeviceKind.stylus,
            position: point(count - 1),
            timeStamp: stamp(),
          ),
        );
        done.complete();
        return;
      }
      SchedulerBinding.instance.scheduleFrameCallback(frame);
    }

    SchedulerBinding.instance.scheduleFrameCallback(frame);
    SchedulerBinding.instance.scheduleFrame();
    await done.future;
  }

  /// One pinch from the zoom now to [target] around the middle, eased,
  /// then lifted.
  Future<void> _pinchTo(double target, Duration time) {
    final from = controller.value.clone();
    final scale0 = from.getMaxScaleOnAxis();
    final size = viewport();
    final mid = Vector3(size.width / 2, size.height / 2, 0);
    begin();
    final done = Completer<void>();
    Duration? t0;
    void frame(Duration now) {
      t0 ??= now;
      final t = min((now - t0!).inMicroseconds / time.inMicroseconds, 1.0);
      final eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2;
      final scale = scale0 + (target - scale0) * eased;
      controller.value =
          Matrix4.translation(
            (from.getTranslation() - mid) * (scale / scale0) + mid,
          )..scaleByDouble(scale, scale, scale, 1);
      if (t >= 1) {
        done.complete();
        return;
      }
      SchedulerBinding.instance.scheduleFrameCallback(frame);
    }

    SchedulerBinding.instance.scheduleFrameCallback(frame);
    SchedulerBinding.instance.scheduleFrame();
    return done.future.then((_) => end());
  }

  Future<void> _run(Directory dir, Map<String, dynamic> options) async {
    final phases = <String, List<FrameTiming>>{};
    var phase = 'pinching';
    void record(List<FrameTiming> timings) =>
        phases.putIfAbsent(phase, () => []).addAll(timings);
    SchedulerBinding.instance.addTimingsCallback(record);

    // startZoom: the page zoomed to this first, around the middle
    if ((options['startZoom'] as num?)?.toDouble() case final zoom?) {
      final now = controller.value;
      final s0 = now.getMaxScaleOnAxis();
      final size = viewport();
      final mid = Vector3(size.width / 2, size.height / 2, 0);
      controller.value =
          Matrix4.translation((now.getTranslation() - mid) * (zoom / s0) + mid)
            ..scaleByDouble(zoom, zoom, zoom, 1);
      await Future<void>.delayed(const Duration(seconds: 2));
      phases.clear();
    }

    final write = (options['write'] as num?)?.toInt() ?? 0;
    if (write > 0) {
      phase = 'writing';
      await _scribble(
        write,
        Duration(milliseconds: (options['writeMs'] as num?)?.toInt() ?? 2000),
      );
      phase = 'after pen lift';
      await Future<void>.delayed(
        Duration(milliseconds: (options['afterMs'] as num?)?.toInt() ?? 1500),
      );
      phase = 'pinching';
    }
    // steps: [[zoom, ms], ...] each its own pinch to that zoom around the
    // middle, lifted, then `gapMs` (1500) before the next, measured as
    // "pinch to <zoom>" and "after <zoom>"; instead of the in-out cycles
    if (options['steps'] case final List<dynamic> steps) {
      final gap = Duration(
        milliseconds: (options['gapMs'] as num?)?.toInt() ?? 1500,
      );
      for (final step in steps.cast<List<dynamic>>()) {
        final target = (step[0] as num).toDouble();
        final ms = (step[1] as num).toInt();
        phase = 'pinch to $target';
        await _pinchTo(target, Duration(milliseconds: ms));
        phase = 'after $target';
        await Future<void>.delayed(gap);
      }
      options = {...options, 'pinch': false};
    }
    final doPinch = options['pinch'] != false;

    final from = controller.value.clone();
    final scale0 = from.getMaxScaleOnAxis();
    final size = viewport();
    final corner = options['pivot'] == 'corner';
    final pivot = corner
        ? Vector3(size.width * 0.15, size.height * 0.2, 0)
        : Vector3(size.width / 2, size.height / 2, 0);
    final cycle = Duration(
      milliseconds: (options['cycleMs'] as num?)?.toInt() ?? 3000,
    );
    final cycles = (options['cycles'] as num?)?.toInt() ?? 2;

    // separate: each cycle its own pinch, lifted and put down again, as a
    // hand does (the first frame of a pinch and its end are measured too)
    final separate = options['separate'] == true;
    Future<void> pinch(int count) {
      begin();
      final done = Completer<void>();
      Duration? t0;
      void frame(Duration now) {
        t0 ??= now;
        final elapsed = (now - t0!).inMicroseconds / cycle.inMicroseconds;
        if (elapsed >= count) {
          done.complete();
          return;
        }
        // no further out than a hand can zoom
        final scale = max(scale0 * _zoomAt(elapsed % 1), 0.3);
        controller.value =
            Matrix4.translation(
              (from.getTranslation() - pivot) * (scale / scale0) + pivot,
            )..scaleByDouble(scale, scale, scale, 1);
        SchedulerBinding.instance.scheduleFrameCallback(frame);
      }

      SchedulerBinding.instance.scheduleFrameCallback(frame);
      SchedulerBinding.instance.scheduleFrame();
      return done.future.then((_) => end());
    }

    if (!doPinch) {
      // no pinch
    } else if (separate) {
      for (int i = 0; i < cycles; i++) {
        await pinch(1);
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } else {
      await pinch(cycles);
    }
    if (doPinch) {
      phase = 'after lifting';
      // the page made sharp again after the fingers lift
      await Future<void>.delayed(const Duration(seconds: 3));
    }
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
        'options': options,
        'pinch seconds': cycles * cycle.inMilliseconds / 1000,
        for (final MapEntry(:key, :value) in phases.entries)
          key: stats(value),
      }),
    );
  }
}
