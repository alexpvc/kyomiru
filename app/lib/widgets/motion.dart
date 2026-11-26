import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// True when the phone's "Remove animations" setting is on.
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Shrinks its child a little while a finger is down, so a tap feels pressed.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child});

  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down && !reduceMotion(context) ? 0.97 : 1,
        duration: Duration(milliseconds: _down ? 90 : 160),
        curve: AppTheme.ease,
        child: widget.child,
      ),
    );
  }
}

/// Fades and lifts its child into place once, [order] steps after the page
/// opens. Used so a detail page settles in after the cover lands.
class Reveal extends StatefulWidget {
  const Reveal({
    super.key,
    required this.order,
    required this.child,
    this.skip = false,
  });

  final int order;

  /// Already settled once: just be there (the page was rotated, say).
  final bool skip;
  final Widget child;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final _curve = CurvedAnimation(parent: _c, curve: AppTheme.ease);

  @override
  void initState() {
    super.initState();
    if (widget.skip) {
      _c.value = 1;
      return;
    }
    // Start after the page transition is mostly done, staggered by order.
    Future.delayed(Duration(milliseconds: 140 + 50 * widget.order), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curve,
      builder: (context, child) => Opacity(
        opacity: _curve.value,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - _curve.value)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Swaps an icon with a quick scale and fade when it changes.
class SwapIcon extends StatelessWidget {
  const SwapIcon({super.key, required this.child});

  /// Give the icon a key that changes with its state.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Duration(milliseconds: reduceMotion(context) ? 0 : 200),
      switchInCurve: AppTheme.ease,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween(begin: 0.6, end: 1.0).animate(a),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
