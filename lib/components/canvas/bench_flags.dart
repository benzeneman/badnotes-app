import 'package:flutter/foundation.dart';

/// Switches [ZoomBench] sets for one run, to tell what a pinch's time goes
/// on by leaving one thing out at a time. All off outside a run.
abstract final class BenchFlags {
  /// Pages without their ink.
  static var noInk = false;

  /// Pages without their ruling (dots, lines).
  static var noBackground = false;

  /// Pinches draw one picture a page (see [InkCache.pinchImage]) instead of
  /// the ink.
  static var pinchPicture = false;

  /// Ticks when the switches change, for the pages to paint again.
  static final changed = ValueNotifier(0);
}
