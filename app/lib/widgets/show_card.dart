import 'package:material_ui/material_ui.dart';

import '../data/anime.dart';
import '../data/source_links.dart';
import '../engine/engine.dart';
import '../screens/detail_screen.dart';
import 'net_image.dart';

/// A show on a source: cover and title. Opens its page.
class ShowCard extends StatelessWidget {
  const ShowCard({super.key, required this.source, required this.show});

  final SourceInfo source;
  final SourceShow show;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final placeholder = ColoredBox(color: scheme.surfaceContainerHigh);
    final cover = show.cover;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DetailScreen(
            // Not from AniList, so whether it has ended is unknown: treat it
            // as airing, so it's never marked Completed by itself.
            anime: Anime(
              title: show.title,
              color: const Color(0xFF3A3A3E),
              episodes: 0,
              airing: true,
              genres: const [],
              description: '',
              coverUrl: show.cover,
              manga: source.manga,
            ),
            link: SourceLink(sourceKey: source.key, show: show),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: double.infinity,
                child: cover == null || !cover.startsWith('http')
                    ? placeholder
                    : NetImage(cover, placeholder: placeholder),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(36),
            child: Text(
              show.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
