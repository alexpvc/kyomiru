import 'package:material_ui/material_ui.dart';

import '../data/anime.dart';
import '../screens/detail_screen.dart';
import 'episode_strip.dart';
import 'motion.dart';
import 'net_image.dart';

/// Poster-style card. Uses a colored gradient until real cover art exists.
class AnimeCard extends StatelessWidget {
  const AnimeCard({
    super.key,
    required this.anime,
    this.showProgress = false,
    this.heroPrefix = 'card',
  });

  final Anime anime;
  final bool showProgress;

  /// Each section on a screen passes its own prefix, so two sections showing
  /// the same show don't confuse the "cover grows into the page" animation.
  final String heroPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final heroTag = '$heroPrefix-${anime.id ?? anime.title}';
    final titleStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      height: 1.3,
      fontWeight: FontWeight.w500,
      color: scheme.onSurface,
    );
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    // Grows with the phone's font size so titles never get cut off.
    final textBox = MediaQuery.textScalerOf(context).scale(36);

    return PressScale(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DetailScreen(anime: anime, heroTag: heroTag),
          ),
        ),
        child: Semantics(
          button: true,
          label: anime.title,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Hero(
                        tag: heroTag,
                        child: Cover(anime: anime, radius: 12),
                      ),
                    ),
                    if (anime.hasNew)
                      const Positioned(
                        top: 8,
                        left: 8,
                        child: _Badge.accent('New'),
                      ),
                    if (showProgress) ...[
                      // Soft shade so the strip reads on bright covers.
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 40,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(12),
                            ),
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0),
                                Colors.black.withValues(alpha: 0.6),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 8,
                        right: 8,
                        bottom: 8,
                        child: EpisodeStrip(
                          watched: anime.watched,
                          episodes: anime.episodes,
                          height: 4,
                          onImage: true,
                        ),
                      ),
                    ] else if (anime.score > 0)
                      Positioned(
                        bottom: 8,
                        right: 8,
                        child: _Badge.score(anime.score),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              // Fixed height so every cover in a row is the same size.
              SizedBox(
                height: textBox,
                child: showProgress
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            anime.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: titleStyle,
                          ),
                          Text(
                            _progressLabel(anime),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: metaStyle,
                          ),
                        ],
                      )
                    : Text(
                        anime.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Episode 3 of 12", "Finished", or "Caught up" for an airing show whose
/// aired episodes are all watched.
String _progressLabel(Anime a) {
  if (a.allWatched) return a.airing ? 'Caught up' : 'Finished';
  final word = a.manga ? 'Chapter' : 'Episode';
  if (a.episodes <= 0) return '$word ${a.watched + 1}';
  return '$word ${a.watched + 1} of ${a.episodes}';
}

/// Small label on a cover: the accent "New" mark, or a quiet rating.
class _Badge extends StatelessWidget {
  const _Badge.accent(this.text) : score = null;
  const _Badge.score(double this.score) : text = '';

  final String text;
  final double? score;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isScore = score != null;
    final style = theme.textTheme.labelSmall?.copyWith(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: isScore ? Colors.white : scheme.onPrimary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isScore ? Colors.black.withValues(alpha: 0.62) : scheme.primary,
        borderRadius: BorderRadius.circular(6),
      ),
      child: isScore
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.star_rounded, size: 12, color: Colors.white70),
                const SizedBox(width: 2),
                Text(score!.toStringAsFixed(1), style: style),
              ],
            )
          : Text(text, style: style),
    );
  }
}

class Cover extends StatelessWidget {
  const Cover({
    super.key,
    required this.anime,
    this.radius = 12,
    this.showLetter = true,
  });

  final Anime anime;
  final double radius;
  final bool showLetter;

  @override
  Widget build(BuildContext context) {
    final gradient = _gradient();
    final url = anime.coverUrl;
    if (url == null) return gradient;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      // Saved on the phone after the first load; fades in over the
      // placeholder.
      child: NetImage(url, placeholder: gradient),
    );
  }

  /// Placeholder in the cover's own color (from AniList), darkened.
  Widget _gradient() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(anime.color, Colors.black, 0.55)!,
            Color.lerp(anime.color, Colors.black, 0.75)!,
          ],
        ),
      ),
      alignment: Alignment.center,
      child: showLetter && anime.coverUrl == null
          ? Text(
              anime.title.characters.first,
              style: const TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w500,
                color: Colors.white54,
              ),
            )
          : null,
    );
  }
}
