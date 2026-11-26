import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'motion.dart';

/// One thing a swipe does: what it shows, and what happens.
class SwipeAction {
  const SwipeAction({
    required this.icon,
    required this.label,
    required this.onSwipe,
  });

  final IconData icon;
  final String label;
  final VoidCallback onSwipe;
}

/// A row that does something when swiped to a side. It follows the finger up
/// to a point, gives a tick once it's far enough, and springs back.
class SwipeRow extends StatefulWidget {
  const SwipeRow({super.key, required this.child, this.right, this.left});

  final Widget child;

  /// Swiping to the right.
  final SwipeAction? right;

  /// Swiping to the left.
  final SwipeAction? left;

  @override
  State<SwipeRow> createState() => _SwipeRowState();
}

class _SwipeRowState extends State<SwipeRow>
    with SingleTickerProviderStateMixin {
  /// How far the row is moved, in pixels.
  late final _offset = AnimationController.unbounded(vsync: this, value: 0);

  /// Far enough: letting go does it.
  bool _armed = false;

  static const _enough = 88.0;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  /// How far the finger has moved.
  double _finger = 0;

  void _onUpdate(DragUpdateDetails d) {
    var x = _finger + d.delta.dx;
    if (widget.right == null && x > 0) x = 0;
    if (widget.left == null && x < 0) x = 0;
    _finger = x;
    // Gets heavier past the point where it counts.
    final far = x.abs() - _enough;
    _offset.value = far <= 0 ? x : x.sign * (_enough + far * 0.35);
    final armed = far >= 0;
    if (armed && !_armed) HapticFeedback.lightImpact();
    if (armed != _armed) setState(() => _armed = armed);
  }

  void _onEnd([DragEndDetails? _]) {
    final action = !_armed
        ? null
        : _finger > 0
        ? widget.right
        : widget.left;
    _finger = 0;
    setState(() => _armed = false);
    _offset.animateTo(
      0,
      duration: Duration(milliseconds: reduceMotion(context) ? 0 : 260),
      curve: AppTheme.ease,
    );
    action?.onSwipe();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.right == null && widget.left == null) return widget.child;
    return GestureDetector(
      onHorizontalDragUpdate: _onUpdate,
      onHorizontalDragEnd: _onEnd,
      onHorizontalDragCancel: _onEnd,
      child: AnimatedBuilder(
        animation: _offset,
        builder: (context, child) {
          final x = _offset.value;
          final under = x == 0
              ? null
              : x > 0
              ? widget.right
              : widget.left;
          return Stack(
            children: [
              if (under != null)
                Positioned.fill(
                  child: _Under(action: under, end: x < 0, armed: _armed),
                ),
              Transform.translate(offset: Offset(x, 0), child: child),
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// What shows underneath while swiping.
class _Under extends StatelessWidget {
  const _Under({required this.action, required this.end, required this.armed});

  final SwipeAction action;
  final bool end;
  final bool armed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final parts = [
      Icon(
        action.icon,
        color: armed ? scheme.primary : scheme.onSurfaceVariant,
      ),
      const SizedBox(width: 12),
      Text(
        action.label,
        style: theme.textTheme.titleSmall?.copyWith(
          color: armed ? scheme.onSurface : scheme.onSurfaceVariant,
        ),
      ),
    ];
    return Container(
      // Same shape as the row above it.
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: end
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: end ? parts.reversed.toList() : parts,
      ),
    );
  }
}
