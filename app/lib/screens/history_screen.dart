import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import '../data/anime.dart';
import '../data/history.dart';
import '../app_settings.dart';
import '../data/playback.dart';
import '../data/reading.dart';
import '../widgets/anime_card.dart';
import '../widgets/kind_switch.dart';
import '../widgets/layout.dart';
import '../widgets/net_image.dart';
import 'detail_screen.dart';

/// Opens a show and plays one of its episodes, from where you stopped.
void openAndPlay(BuildContext context, Anime anime, PlayTarget target) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DetailScreen(anime: anime, play: target),
      ),
    );

/// Every episode you played, or chapter you read, newest first.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  Future<void> _clear(BuildContext context) async {
    final manga = AppSettings.manga.value;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(manga ? 'Clear manga history?' : 'Clear history?'),
        content: Text(
          'Forgets what you ${manga ? 'read' : 'played'} and where you '
          'stopped. Your library and AniList stay as they are.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    History.instance.clear(manga: manga);
    if (manga) {
      Reading.clear();
    } else {
      Playback.clearPositions();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([History.instance, AppSettings.manga]),
      builder: (context, _) {
        final manga = AppSettings.manga.value;
        final items = History.instance.kind(manga: manga);
        return Scaffold(
          appBar: AppBar(
            title: const Text('History'),
            actions: [
              const KindButton(),
              if (items.isNotEmpty)
                IconButton(
                  tooltip: 'Clear history',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: () => _clear(context),
                ),
            ],
          ),
          body: PageBody(
            maxWidth: 720,
            child: items.isEmpty ? _Empty(manga: manga) : _List(items: items),
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.manga});

  final bool manga;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.history_rounded,
              size: 40,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              manga
                  ? 'Nothing read yet\nChapters you read show up here'
                  : 'Nothing played yet\nEpisodes you watch show up here',
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _List extends StatelessWidget {
  const _List({required this.items});

  final List<HistoryItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    return ListView.builder(
      padding: EdgeInsets.only(
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        final day = dayLabel(item.at, now);
        final newDay = i == 0 || dayLabel(items[i - 1].at, now) != day;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (newDay)
              Padding(
                padding: EdgeInsets.fromLTRB(16, i == 0 ? 8 : 24, 16, 8),
                child: Text(
                  day,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            _Row(key: ValueKey(item.key), item: item),
          ],
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.item});

  final HistoryItem item;

  static String _clock(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final s = two(d.inSeconds % 60);
    return d.inHours > 0
        ? '${d.inHours}:${two(d.inMinutes % 60)}:$s'
        : '${d.inMinutes}:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = item.pages > 0
        ? item.finished
              ? 'Read'
              : 'Page ${item.page + 1} of ${item.pages}'
        : item.finished
        ? 'Watched'
        : '${_clock(item.position)} of ${_clock(item.duration)}';
    final time = TimeOfDay.fromDateTime(item.at).format(context);
    return InkWell(
      onTap: () => openAndPlay(context, item.anime, (
        number: item.number,
        url: item.url,
      )),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        child: Row(
          children: [
            EpisodeThumb(
              anime: item.anime,
              width: 112,
              progress: item.finished ? 0 : item.fraction,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.anime.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    '$progress · $time',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove from history',
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: () {
                History.instance.remove(item);
                ScaffoldMessenger.of(context).note(
                  'Removed ${item.label}',
                  action: 'Undo',
                  onAction: () => History.instance.restore([item]),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Wide picture of a show with how far you are along its bottom edge.
class EpisodeThumb extends StatelessWidget {
  const EpisodeThumb({
    super.key,
    required this.anime,
    required this.width,
    this.progress = 0,
  });

  final Anime anime;
  final double width;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final banner = anime.bannerUrl;
    final cover = Cover(anime: anime, radius: 0, showLetter: false);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            banner == null ? cover : NetImage(banner, placeholder: cover),
            if (progress > 0)
              Align(
                alignment: Alignment.bottomCenter,
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4,
                  color: scheme.primary,
                  backgroundColor: Colors.black54,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
