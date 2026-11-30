import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:badnotes/components/editor_ui/editor_ui_colors.dart';
import 'package:badnotes/components/ui/ui.dart';
import 'package:badnotes/data/prefs.dart';

/// Which side of the page a [FloatingToolbar] sits at.
enum ToolbarEdge { top, left, right, bottom }

/// The rounded bar of the tool in use, floating over the page.
///
/// Hold it anywhere (or by its dots) and it shrinks into a round pen under
/// the finger, showing [liftedIcon]: small, so it follows without lag (the
/// whole bar, its big shadow painted again each frame, was too slow for a
/// 90 Hz screen). Near an edge a thin line shows where it will sit. Let go,
/// it glides there and opens up into the bar, laid out for that edge, at
/// the place along it where it was dropped. Remembers where.
///
/// Fills its parent, which should be the area over the page: put it in a
/// [Stack] with `Positioned.fill`.
class FloatingToolbar extends StatefulWidget {
  const FloatingToolbar({
    super.key,
    required this.builder,
    this.defaultEdge = ToolbarEdge.top,
    this.framed = true,
    this.liftedIcon,
  });

  /// 24×24 path data of the tool in use, shown on the round pen while the
  /// bar is moved; the pen's own when null.
  final String? liftedIcon;

  /// Builds the bar's contents along [axis].
  final Widget Function(BuildContext context, Axis axis) builder;
  final ToolbarEdge defaultEdge;

  /// Draws the white bar around the contents; off when they draw their own
  /// (the tool dock and its sub-bar).
  final bool framed;

  /// The edge the bar in [context] is at now.
  static ToolbarEdge edgeOf(BuildContext context) =>
      context.findAncestorStateOfType<_FloatingToolbarState>()?._shownEdge ??
      savedEdge;

  /// Six dots to drag the bar in [context] by: it lifts at once and follows
  /// the finger, as when the bar is held still for a moment.
  static Widget handle(BuildContext context, {bool vertical = false}) {
    final state = context.findAncestorStateOfType<_FloatingToolbarState>();
    // docked, there's nothing to drag
    if (state == null) return const SizedBox.shrink();
    return Semantics(
      label: 'Move the toolbar',
      // only lifts it: the moves and the letting go are followed by the
      // whole toolbar ([_FloatingToolbarState.build]), as these dots go
      // away while the bar is a round pen
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => state._lift(d.globalPosition),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: BnDragHandle(vertical: vertical),
        ),
      ),
    );
  }

  /// Whether the top edge means the tools go into the editor's header
  /// (a wide tablet) instead of floating there: dropped at the top, the pen
  /// glides up first, and the header's tools take over once it's there.
  static bool Function()? topIsHeader;

  /// The middle of the header's tools place (global), for the pen to glide
  /// up into when dropped at the top ([topIsHeader]).
  static Offset? Function()? headerCenter;

  /// Where the round pen was let go after being dragged out of the header
  /// (global): the bar next built glides from there and opens up, instead
  /// of being at its edge at once. Taken by the next bar built.
  static Offset? arriveAt;

  /// The round pen with [icon] (24×24 path data) on it, as the bar looks
  /// while it's moved; also dragged out of the header.
  static Widget pen(BuildContext context, String? icon) => Material(
    key: const ValueKey('toolbar-lifted'),
    color: EditorUi.of(context).bar,
    elevation: 3,
    shadowColor: Colors.black45,
    shape: const CircleBorder(),
    child: SizedBox.square(
      dimension: 56,
      child: Center(
        child: BnPathIcon(
          icon ?? BnToolIcons.pen,
          size: 24,
          color: EditorUi.accent,
        ),
      ),
    ),
  );

  static ToolbarEdge get savedEdge => switch (stows.floatingToolbarEdge.value) {
    0 => ToolbarEdge.top,
    1 => ToolbarEdge.left,
    2 => ToolbarEdge.right,
    3 => ToolbarEdge.bottom,
    _ => ToolbarEdge.top,
  };

  @override
  State<FloatingToolbar> createState() => _FloatingToolbarState();
}

class _FloatingToolbarState extends State<FloatingToolbar>
    with SingleTickerProviderStateMixin {
  /// Where the bar's middle is while it's held, in this widget.
  final _held = ValueNotifier<Offset?>(null);

  /// The edge the held pen would drop the bar at, shown as a line there.
  /// Only this changes while it's dragged: the bar isn't built again until
  /// it's let go, so the drag stays smooth.
  final _near = ValueNotifier<ToolbarEdge?>(null);

  /// Nearer than this to an edge (logical pixels), it's chosen and its
  /// ghost shows; it stays chosen until the pen is further than [_leavePx],
  /// so a shaking finger at the border doesn't flicker between the two.
  /// Before, it was 15% of the screen: the ghost showed almost at once.
  static const _nearPx = 90.0, _leavePx = 130.0;

  /// From the drop to its place at an edge, on a spring.
  late final _glide = AnimationController.unbounded(vsync: this)
    ..addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      _from = null;
      if (_toHeader) {
        // there: the header's tools take over (this bar goes away)
        _toHeader = false;
        _landAt = null;
        stows.floatingToolbarAlong.value = 0.5;
        stows.floatingToolbarEdge.value = ToolbarEdge.top.index;
      }
    });

  /// Gliding up to the header as the pen, see [FloatingToolbar.topIsHeader].
  var _toHeader = false;

  /// Where in this widget the pen lands in the header, while [_toHeader].
  Offset? _landAt;

  /// Where the pen was picked up, until it has moved [_showAfterPx] away:
  /// no line shows till then. Lifted off the header, the finger is still at
  /// the top, and the line showed at once, went and came back.
  Offset? _liftAt;
  static const _showAfterPx = 40.0;

  @override
  void initState() {
    super.initState();
    final arrive = FloatingToolbar.arriveAt;
    FloatingToolbar.arriveAt = null;
    if (arrive == null) return;
    // brought out of the header: the pen where it was let go, then it
    // glides to its edge and opens up
    _held.value = arrive;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = context.findRenderObject() as RenderBox?;
      if (!mounted || box == null) return;
      _held.value = box.globalToLocal(arrive);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _held.value == null) return;
        _from = _held.value;
        _held.value = null;
        setState(() {});
        _glide.value = 0;
        _glide.animateWith(SpringSimulation(_spring, 0, 1, 0));
      });
    });
  }

  /// About 300 ms, without going past and back.
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 300,
    ratio: 1,
  );

  /// Where the round pen's middle was when it was let go, to glide from.
  Offset? _from;

  /// Where along its edge the bar's middle is, from 0 to 1.
  double get _along => stows.floatingToolbarAlong.value.clamp(0.0, 1.0);

  ToolbarEdge get _edge => stows.floatingToolbarEdge.value < 0
      ? widget.defaultEdge
      : FloatingToolbar.savedEdge;

  /// The edge the bar is laid out for now.
  ToolbarEdge get _shownEdge => _edge;

  /// The bar's last laid out top left and size, to start a drag from.
  Rect _last = Rect.zero;

  /// The bar's size before it was lifted, for the ghost.
  Size _barSize = Size.zero;
  Size _area = Size.zero;

  @override
  void dispose() {
    _held.dispose();
    _near.dispose();
    _glide.dispose();
    super.dispose();
  }

  void _lift(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    HapticFeedback.mediumImpact();
    _glide.stop();
    _from = null;
    _toHeader = false;
    _landAt = null;
    _barSize = _last.size;
    // the pen is under the finger from the start: nothing jumps later
    _held.value = box.globalToLocal(global);
    _liftAt = _held.value;
    _near.value = null;
    setState(() {}); // shows it lifted
  }

  void _move(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || _held.value == null) return;
    final at = box.globalToLocal(global);
    _held.value = at;
    if (_liftAt case final from? when (at - from).distance < _showAfterPx) {
      return;
    }
    _liftAt = null;
    final near = _edgeNear(at);
    if (near != _near.value) {
      if (near != null) HapticFeedback.selectionClick();
      _near.value = near;
    }
  }

  /// The edge to drop at from [at]: the nearest within [_nearPx] of it;
  /// the one chosen already while within [_leavePx], unless
  /// another is clearly nearer (in a corner).
  ToolbarEdge? _edgeNear(Offset at) {
    final w = _area.width, h = _area.height;
    if (w <= 0 || h <= 0) return null;
    final distances = {
      ToolbarEdge.top: at.dy,
      ToolbarEdge.bottom: h - at.dy,
      ToolbarEdge.left: at.dx,
      ToolbarEdge.right: w - at.dx,
    };
    final nearest = distances.entries.reduce(
      (a, b) => a.value <= b.value ? a : b,
    );
    final now = _near.value;
    if (now != null &&
        distances[now]! <= _leavePx &&
        !(nearest.key != now && nearest.value < distances[now]! - 40)) {
      return now;
    }
    return nearest.value <= _nearPx ? nearest.key : null;
  }

  /// [along] pulled to the start, middle or end of an edge when close.
  static double _snap(double along) {
    for (final stop in const [0.0, 0.5, 1.0]) {
      if ((along - stop).abs() < 0.07) {
        HapticFeedback.selectionClick();
        return stop;
      }
    }
    return along;
  }

  void _drop() {
    final at = _held.value;
    if (at == null) return;
    final area = _area;
    // the nearest edge, by how far the pen is from each
    final distances = {
      ToolbarEdge.top: at.dy,
      ToolbarEdge.bottom: area.height - at.dy,
      ToolbarEdge.left: at.dx,
      ToolbarEdge.right: area.width - at.dx,
    };
    final edge =
        _near.value ??
        distances.entries.reduce((a, b) => a.value <= b.value ? a : b).key;
    final along = _snap(
      edge == ToolbarEdge.top || edge == ToolbarEdge.bottom
          ? at.dx / area.width
          : at.dy / area.height,
    );
    _from = at;
    _held.value = null;
    _near.value = null;
    if (edge == ToolbarEdge.top &&
        _edge != ToolbarEdge.top &&
        (FloatingToolbar.topIsHeader?.call() ?? false)) {
      // up into the header: as the pen first, see [_glide]
      _toHeader = true;
      final box = context.findRenderObject() as RenderBox?;
      final center = FloatingToolbar.headerCenter?.call();
      _landAt = box == null || center == null ? null : box.globalToLocal(center);
    } else {
      stows.floatingToolbarEdge.value = edge.index;
      stows.floatingToolbarAlong.value = along.clamp(0.0, 1.0);
    }
    HapticFeedback.selectionClick();
    setState(() {});
    _glide.value = 0;
    _glide.animateWith(SpringSimulation(_spring, 0, 1, 0));
  }

  /// Where the bar will land at [edge], as a thin glowing line along that
  /// edge (a big outline of the bar there was too much): the pen's at [at],
  /// so the place follows it along the edge.
  Widget _ghost(BuildContext context, ToolbarEdge edge, Offset at) {
    final side = edge == ToolbarEdge.left || edge == ToolbarEdge.right;
    // the bar runs the other way at the sides
    final wasSide = _edge == ToolbarEdge.left || _edge == ToolbarEdge.right;
    var size = side == wasSide ? _barSize : _barSize.flipped;
    size = Size(
      size.width.clamp(56.0, _area.width - 16),
      size.height.clamp(48.0, _area.height - 16),
    );
    const margin = 8.0, thick = 4.0, inset = 2.0;
    final left = switch (edge) {
      ToolbarEdge.left => inset,
      ToolbarEdge.right => _area.width - thick - inset,
      _ => (at.dx - size.width / 2).clamp(margin, _area.width - size.width - margin),
    };
    final top = switch (edge) {
      ToolbarEdge.top => inset,
      ToolbarEdge.bottom => _area.height - thick - inset,
      _ => (at.dy - size.height / 2).clamp(margin, _area.height - size.height - margin),
    };
    // follows the pen along the edge as it is; at another edge it fades in
    // there instead of sliding over from the last one
    return Positioned(
      key: ValueKey(edge),
      left: left,
      top: top,
      width: side ? thick : size.width,
      height: side ? size.height : thick,
      child: IgnorePointer(
        key: const ValueKey('toolbar-ghost'),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: BnMotion.fast,
          builder: (context, t, child) => Opacity(opacity: t, child: child),
          child: DecoratedBox(
          decoration: BoxDecoration(
            color: EditorUi.accent,
            borderRadius: BorderRadius.circular(thick),
            boxShadow: [
              BoxShadow(
                color: EditorUi.accent.withValues(alpha: 0.5),
                blurRadius: 10,
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = EditorUi.of(context);
    final lifted = _held.value != null;
    final edge = _toHeader ? ToolbarEdge.top : _edge;
    final axis = edge == ToolbarEdge.left || edge == ToolbarEdge.right
        ? Axis.vertical
        : Axis.horizontal;

    return LayoutBuilder(
      builder: (context, constraints) {
        _area = constraints.biggest;
        final bar = RepaintBoundary(
          child: RawGestureDetector(
            behavior: HitTestBehavior.deferToChild,
            gestures: {
              // held still for a moment, anywhere on the bar, it lifts off
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    () => LongPressGestureRecognizer(
                      duration: const Duration(milliseconds: 280),
                    ),
                    (r) => r
                      ..onLongPressStart = ((d) => _lift(d.globalPosition))
                      ..onLongPressMoveUpdate = ((d) => _move(d.globalPosition))
                      ..onLongPressEnd = ((_) => _drop())
                      ..onLongPressCancel = _drop,
                  ),
            },
            child: AnimatedSwitcher(
              // the bar shrinks into the pen, and on landing opens out of
              // it; no overshoot: a bounce here looked like the bar shaking
              duration: const Duration(milliseconds: 220),
              reverseDuration: const Duration(milliseconds: 120),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: Tween(begin: 0.7, end: 1.0).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: lifted || _toHeader
                  ? FloatingToolbar.pen(context, widget.liftedIcon)
                  : !widget.framed
                  ? ConstrainedBox(
                      key: ValueKey(axis),
                      constraints: BoxConstraints(
                        maxWidth: _area.width - 16,
                        maxHeight: _area.height - 16,
                      ),
                      // a phone held upright: the tools scroll along
                      child: SingleChildScrollView(
                        scrollDirection: axis,
                        clipBehavior: Clip.none,
                        child: widget.builder(context, axis),
                      ),
                    )
                  // lifted, it grows a little; a growing shadow (its
                  // elevation) was blurred again on every frame
                  : AnimatedScale(
                      key: ValueKey(axis),
                      scale: lifted ? 1.04 : 1,
                      duration: BnMotion.fast,
                      curve: BnMotion.curve,
                      child: Material(
                        color: ui.bar,
                        elevation: 4,
                        shadowColor: Colors.black45,
                        borderRadius: BorderRadius.circular(EditorUi.barRadius),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              // at the top, clear of the undo pill at the right
                              maxWidth:
                                  _area.width -
                                  (edge == ToolbarEdge.top
                                      ? _BarLayout.pillRoom + 24
                                      : 24),
                              maxHeight: _area.height - 16,
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: axis,
                              child: widget.builder(context, axis),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        );
        final placed = CustomSingleChildLayout(
          delegate: _BarLayout(
            edge: edge,
            along: _toHeader ? 0.5 : _along,
            landAt: _toHeader ? _landAt : null,
            held: _held,
            glide: _glide,
            from: () => _from,
            laidOut: (rect) => _last = rect,
          ),
          child: bar,
        );
        // the same tree held or not, and the moves followed here, so the
        // drag that lifted it carries on when the bar becomes the pen
        // (only touches that began on the bar: the page's go by)
        return Listener(
          behavior: HitTestBehavior.deferToChild,
          onPointerMove: (e) {
            if (_held.value != null) _move(e.position);
          },
          onPointerUp: (_) => _drop(),
          onPointerCancel: (_) => _drop(),
          child: Stack(
          fit: StackFit.expand,
          // the pen can glide up past the top into the header
          clipBehavior: Clip.none,
          children: [
            // where the bar will land, under the pen
            if (lifted)
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: Listenable.merge([_near, _held]),
                  builder: (context, _) {
                    final near = _near.value, at = _held.value;
                    return Stack(
                      children: [
                        if (near != null && at != null)
                          _ghost(context, near, at),
                      ],
                    );
                  },
                ),
              ),
            KeyedSubtree(key: const ValueKey('bar'), child: placed),
          ],
          ),
        );
      },
    );
  }
}

/// Puts the bar at its edge, under the finger while held, or on its way
/// from where it was dropped. Laid out again on every frame of those, without
/// building anything.
class _BarLayout extends SingleChildLayoutDelegate {
  _BarLayout({
    required this.edge,
    required this.along,
    required this.held,
    required this.glide,
    required this.from,
    required this.laidOut,
    this.landAt,
  }) : super(relayout: Listenable.merge([held, glide]));

  /// Where the bar's middle lands instead of at its edge: in the header,
  /// past the top of this area.
  final Offset? landAt;

  final ToolbarEdge edge;
  final double along;
  final ValueNotifier<Offset?> held;
  final Animation<double> glide;
  final Offset? Function() from;
  final ValueChanged<Rect> laidOut;

  static const _margin = 8.0;

  /// Room left at the top right for the floating undo/redo pill (two 38 px
  /// buttons, its padding and margin) and a 16 px gap from it.
  static const pillRoom = 2 * 38 + 6 + 16 + 16.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest);

  Offset _clamp(Offset at, Size area, Size child) => Offset(
    at.dx.clamp(_margin, max0(area.width - child.width - _margin)),
    at.dy.clamp(_margin, max0(area.height - child.height - _margin)),
  );

  static double max0(double v) => v < _margin ? _margin : v;

  @override
  Offset getPositionForChild(Size area, Size child) {
    final Offset position;
    if (held.value case final middle?) {
      position = _clamp(middle - child.center(Offset.zero), area, child);
    } else {
      var target = landAt != null
          ? landAt! - child.center(Offset.zero)
          : _clamp(
        switch (edge) {
          ToolbarEdge.top => Offset(area.width * along - child.width / 2, 0),
          ToolbarEdge.bottom => Offset(
            area.width * along - child.width / 2,
            area.height,
          ),
          ToolbarEdge.left => Offset(0, area.height * along - child.height / 2),
          ToolbarEdge.right => Offset(
            area.width,
            area.height * along - child.height / 2,
          ),
        },
        area,
        child,
      );
      if (landAt == null &&
          edge == ToolbarEdge.top &&
          target.dx + child.width > area.width - pillRoom) {
        target = Offset(
          (area.width - pillRoom - child.width).clamp(_margin, double.infinity),
          target.dy,
        );
      }
      final start = from();
      // from where the pen was let go, its middle there
      position = start != null
          ? Offset.lerp(
              _clamp(start - child.center(Offset.zero), area, child),
              target,
              glide.value,
            )!
          : target;
    }
    laidOut(position & child);
    return position;
  }

  @override
  bool shouldRelayout(_BarLayout old) =>
      old.edge != edge || old.along != along || old.landAt != landAt;
}
