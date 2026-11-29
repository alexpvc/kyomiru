import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'motion.dart';

/// The app's progress mark: one thin segment per episode, filled up to the
/// last one you watched. Long shows (or unknown length) fall back to one bar.
///
/// When the watched count changes, the fill sweeps across the segments.
class EpisodeStrip extends StatelessWidget {
  const EpisodeStrip({
    super.key,
    required this.watched,
    required this.episodes,
    this.height = 3,
    this.onImage = false,
  });

  final int watched;
  final int episodes;
  final double height;

  /// Drawn over cover art: the empty part becomes a translucent white.
  final bool onImage;

  static const _maxSegments = 26;

  @override
  Widget build(BuildContext context) {
    final target = watched.clamp(0, episodes < 0 ? 0 : episodes).toDouble();
    return TweenAnimationBuilder<double>(
      // Same begin and end: no sweep on first show, only when it changes.
      tween: Tween(begin: target, end: target),
      duration: Duration(milliseconds: reduceMotion(context) ? 0 : 520),
      curve: AppTheme.ease,
      builder: (context, value, _) => _paint(context, value),
    );
  }

  Widget _paint(BuildContext context, double value) {
    final scheme = Theme.of(context).colorScheme;
    final fill = scheme.primary;
    final empty = onImage
        ? Colors.white.withValues(alpha: 0.28)
        : scheme.onSurface.withValues(alpha: 0.12);
    final radius = BorderRadius.circular(height / 2);

    Widget bar(double f) => ClipRRect(
      borderRadius: radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: empty),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: f.clamp(0.0, 1.0),
            child: ColoredBox(color: fill),
          ),
        ],
      ),
    );

    if (episodes <= 0 || episodes > _maxSegments) {
      return SizedBox(
        height: height,
        child: bar(episodes <= 0 ? 0 : value / episodes),
      );
    }

    final gap = episodes > 14 ? 1.5 : 2.0;
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < episodes; i++) ...[
            if (i > 0) SizedBox(width: gap),
            // Each segment fills in turn as the value passes it.
            Expanded(child: bar(value - i)),
          ],
        ],
      ),
    );
  }
}
