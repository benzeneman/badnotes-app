import 'package:flutter/widgets.dart';

/// Switches [ZoomBench] sets for one run, to tell what a pinch's time goes
/// on by leaving one thing out at a time. All off outside a run.
abstract final class BenchFlags {
  /// Pages without their ink.
  static var noInk = false;

  /// Pages without their ruling (dots, lines).
  static var noBackground = false;

  /// Pinches draw the ink as it is on every frame, as before, instead of one
  /// picture a page (see [InkCache.pinchImage]).
  static var noPinchPicture = false;

  /// Pinches draw the ruling as it is instead of one picture of it.
  static var noPaperPicture = false;

  /// The pinch pictures' size, in millions of pixels.
  static var pinchMegapixels = 4.0;

  /// The pinch pictures drawn with the cheapest filtering.
  static var lowFilter = false;

  /// No floating tool bar, undo pill or lag buttons.
  static var noChrome = false;

  /// [child], hidden while [noChrome] is on.
  static Widget chrome(Widget child) => ValueListenableBuilder(
    valueListenable: changed,
    builder: (context, _, child) => Offstage(offstage: noChrome, child: child),
    child: child,
  );

  /// Ticks when the switches change, for the pages to paint again.
  static final changed = ValueNotifier(0);
}
