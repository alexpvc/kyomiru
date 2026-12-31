import 'package:material_ui/material_ui.dart';

import '../data/downloads.dart';
import '../data/history.dart';
import '../data/library.dart';
import '../data/playback.dart';
import '../player/player.dart';
import '../widgets/anime_card.dart';
import '../widgets/download_button.dart';
import '../widgets/layout.dart';
import 'detail_screen.dart';

/// Plays a downloaded episode; the show's other downloads follow it.
Future<void> playDownload(BuildContext context, Download d) async {
  final list = Downloads.instance.ofShow(d.showKey);
  await openPlayer(
    context,
    PlayRequest.ready(
      d.anime,
      PlayList(
        showKey: d.showKey,
        source: d.source,
        episodes: [for (final x in list) x.episode],
        index: list.indexOf(d),
      ),
    ),
  );
}

/// The queue, and everything kept on this phone.
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  int? _free;

  @override
  void initState() {
    super.initState();
    Downloads.instance.revision.addListener(_measure);
    _measure();
  }

  @override
  void dispose() {
    Downloads.instance.revision.removeListener(_measure);
    super.dispose();
  }

  Future<void> _measure() async {
    final free = await Downloads.instance.freeSpace();
    if (mounted) setState(() => _free = free);
  }

  @override
  Widget build(BuildContext context) {
    final all = Downloads.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([all, Library.instance]),
      builder: (context, _) {
        final waiting = all.unfinished;
        final active = waiting.any(
          (d) =>
              d.state == DownloadState.queued ||
              d.state == DownloadState.running,
        );
        final shows = <String, List<Download>>{};
        for (final d in all.finished) {
          (shows[d.showKey] ??= []).add(d);
        }
        // Newest first.
        final keys = shows.keys.toList()
          ..sort((a, b) => shows[b]!.last.at.compareTo(shows[a]!.last.at));
        return Scaffold(
          appBar: AppBar(
            title: const Text('Downloads'),
            actions: [
              if (waiting.isNotEmpty)
                IconButton(
                  tooltip: active ? 'Pause all' : 'Continue all',
                  icon: Icon(
                    active ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                  onPressed: active ? all.pauseAll : all.resumeAll,
                ),
            ],
          ),
          body: PageBody(
            maxWidth: 720,
            child: waiting.isEmpty && shows.isEmpty
                ? const _Empty()
                : ListView(
                    padding: EdgeInsets.only(
                      bottom: 24 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      _Summary(free: _free),
                      if (all.waitingForWifi) const _WaitingForWifi(),
                      if (waiting.isNotEmpty) ...[
                        const _Header('In progress'),
                        for (final d in waiting)
                          _QueueRow(key: ValueKey(d.id), download: d),
                      ],
                      if (keys.isNotEmpty) const _Header('On this phone'),
                      for (final k in keys)
                        _ShowTile(key: ValueKey(k), downloads: all.ofShow(k)),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.download_rounded, size: 40, color: color),
            const SizedBox(height: 12),
            Text(
              'Nothing downloaded\nTap the arrow next to an episode to keep it on this phone',
              textAlign: TextAlign.center,
              style: TextStyle(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.free});

  final int? free;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final used = sizeLabel(Downloads.instance.totalBytes);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(
        free == null ? '$used used' : '$used used · ${sizeLabel(free!)} free',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _WaitingForWifi extends StatelessWidget {
  const _WaitingForWifi();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_rounded, size: 20),
          const SizedBox(width: 12),
          const Expanded(child: Text('Waiting for Wi-Fi')),
          TextButton(
            onPressed: () => Downloads.instance.wifiOnly = false,
            child: const Text('Use mobile data'),
          ),
        ],
      ),
    );
  }
}

/// A download that isn't finished.
class _QueueRow extends StatelessWidget {
  const _QueueRow({super.key, required this.download});

  final Download download;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final d = download;
    final all = Downloads.instance;
    final percent = '${(d.progress * 100).round()}%';
    final status = switch (d.state) {
      DownloadState.running =>
        d.label == null ? percent : '$percent · ${d.label}',
      DownloadState.queued => d.progress > 0 ? 'Waiting · $percent' : 'Waiting',
      DownloadState.paused => 'Paused · $percent',
      DownloadState.failed => d.problem ?? 'Failed',
      DownloadState.done => '',
    };
    final running = d.state == DownloadState.running;
    final stopped =
        d.state == DownloadState.paused || d.state == DownloadState.failed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            height: 62,
            child: Cover(anime: d.anime, radius: 6, showLetter: false),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.anime.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  episodeName(d.episode.name, d.episode.number),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (running)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: LinearProgressIndicator(
                      value: d.progress <= 0 ? null : d.progress,
                      minHeight: 3,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                Text(
                  status,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: d.state == DownloadState.failed
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: stopped ? 'Continue' : 'Pause',
            icon: Icon(
              d.state == DownloadState.failed
                  ? Icons.refresh_rounded
                  : stopped
                  ? Icons.play_arrow_rounded
                  : Icons.pause_rounded,
            ),
            onPressed: () => stopped ? all.resume(d) : all.pause(d),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: () => all.remove([d]),
          ),
        ],
      ),
    );
  }
}

/// One show's episodes on this phone.
class _ShowTile extends StatelessWidget {
  const _ShowTile({super.key, required this.downloads});

  final List<Download> downloads;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final anime = downloads.first.anime;
    final watched = Library.instance.entryFor(anime)?.watched ?? anime.watched;
    final seen = [
      for (final d in downloads)
        if (d.episode.number != null && d.episode.number! <= watched) d,
    ];
    final size = sizeLabel(downloads.fold(0, (sum, d) => sum + d.bytes));
    final n = downloads.length;
    return Theme(
      // No lines above and below an open tile.
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        leading: SizedBox(
          width: 44,
          height: 62,
          child: Cover(anime: anime, radius: 6, showLetter: false),
        ),
        title: Text(
          anime.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall,
        ),
        subtitle: Text(
          '${n == 1 ? '1 episode' : '$n episodes'} · $size',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'More for ${anime.title}',
          onSelected: (v) => switch (v) {
            'open' => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DetailScreen(anime: anime),
              ),
            ),
            'seen' => confirmDelete(context, seen),
            _ => confirmDelete(
              context,
              downloads,
              title: 'Delete all of ${anime.title}?',
            ),
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'open', child: Text('Open its page')),
            if (seen.isNotEmpty)
              PopupMenuItem(
                value: 'seen',
                child: Text('Delete watched (${seen.length})'),
              ),
            const PopupMenuItem(value: 'all', child: Text('Delete all')),
          ],
        ),
        children: [
          for (final d in downloads)
            ListTile(
              contentPadding: const EdgeInsets.fromLTRB(76, 0, 4, 0),
              title: Text(
                d.episode.name.isEmpty
                    ? episodeName('', d.episode.number)
                    : d.episode.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              subtitle: Text(
                [
                  if (seen.contains(d))
                    'Watched'
                  else if (Playback.of(d.showKey, d.episode) case final p?)
                    '${(p.fraction * 100).round()}% watched',
                  sizeLabel(d.bytes),
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              trailing: IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                onPressed: () => confirmDelete(context, [d]),
              ),
              onTap: () => playDownload(context, d),
            ),
        ],
      ),
    );
  }
}
