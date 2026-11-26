import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'motion.dart';

/// A short message at the bottom: slides up, waits, slides down again.
/// Swipe it down to send it away early. A new one replaces the old one.
extension Notes on ScaffoldMessengerState {
  void note(String text, {String? action, VoidCallback? onAction}) {
    removeCurrentSnackBar();
    var closed = false;
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar;
    bar = showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.transparent,
        elevation: 0,
        padding: EdgeInsets.zero,
        clipBehavior: Clip.none,
        // The card keeps its own time, so it can leave with its animation.
        persist: true,
        content: _Note(
          text: text,
          action: action,
          onAction: onAction,
          // More than one screen can be showing it.
          onGone: () {
            if (!closed) bar.close();
            closed = true;
          },
        ),
      ),
      snackBarAnimationStyle: AnimationStyle.noAnimation,
    );
  }
}

class _Note extends StatefulWidget {
  const _Note({
    required this.text,
    required this.action,
    required this.onAction,
    required this.onGone,
  });

  final String text;
  final String? action;
  final VoidCallback? onAction;
  final VoidCallback onGone;

  @override
  State<_Note> createState() => _NoteState();
}

class _NoteState extends State<_Note> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 240),
  );
  late final _curve = CurvedAnimation(
    parent: _c,
    curve: AppTheme.ease,
    reverseCurve: Curves.easeIn,
  );
  Timer? _timer;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timer != null) return;
    // Time to reach the button; more for anyone using a screen reader.
    final seconds = MediaQuery.accessibleNavigationOf(context)
        ? 12
        : widget.action == null
        ? 4
        : 6;
    _timer = Timer(Duration(seconds: seconds), _leave);
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    _timer?.cancel();
    if (!reduceMotion(context)) await _c.reverse();
    if (mounted) widget.onGone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final action = widget.action;
    final card = GestureDetector(
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 0) _leave();
      },
      child: Material(
        color: scheme.surfaceContainerHighest,
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: EdgeInsets.only(left: 16, right: action == null ? 16 : 4),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      widget.text,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ),
                if (action != null)
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: scheme.primary,
                    ),
                    onPressed: () {
                      if (_leaving) return;
                      widget.onAction?.call();
                      _leave();
                    },
                    child: Text(action),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (reduceMotion(context)) return card;
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(_curve),
        child: card,
      ),
    );
  }
}
