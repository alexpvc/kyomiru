import 'package:material_ui/material_ui.dart';

import '../data/anime.dart';
import '../data/downloads.dart';
import '../engine/engine.dart';
import 'motion.dart';
import 'note.dart';

/// Download, progress, or "on this phone" for one episode.
class DownloadButton extends StatelessWidget {
  const DownloadButton({
    super.key,
    required this.anime,
    required this.showKey,
    required this.source,
    required this.episode,
  });

  final Anime anime;
  final String showKey;
  final SourceInfo source;
  final SourceEpisode episode;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Downloads.instance,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = Downloads.instance;
    final d = all.of(showKey, episode);
    final (String tip, Widget icon, VoidCallback onTap) = switch (d?.state) {
      null => (
        'Download',
        Icon(
          Icons.download_rounded,
          key: const ValueKey('none'),
          color: scheme.onSurfaceVariant,
        ),
        () => start(context, anime, source, episode),
      ),
      DownloadState.queued => (
        'Waiting to download. Tap to remove',
        Icon(
          Icons.schedule_rounded,
          key: const ValueKey('queued'),
          color: scheme.onSurfaceVariant,
        ),
        () => all.remove([d!]),
      ),
      DownloadState.running => (
        'Pause download',
        _Ring(key: const ValueKey('running'), value: d!.progress),
        () => all.pause(d),
      ),
      DownloadState.paused => (
        'Continue download',
        Icon(
          Icons.pause_circle_outline_rounded,
          key: const ValueKey('paused'),
          color: scheme.onSurfaceVariant,
        ),
        () => all.resume(d!),
      ),
      DownloadState.failed => (
        'Download failed. Tap to try again',
        Icon(
          Icons.error_outline_rounded,
          key: const ValueKey('failed'),
          color: scheme.error,
        ),
        () {
          ScaffoldMessenger.of(context).note(
            d!.problem ?? 'The download failed',
            action: 'Remove',
            onAction: () => all.remove([d]),
          );
          all.resume(d);
        },
      ),
      DownloadState.done => (
        'On this phone. Tap to delete',
        Icon(
          Icons.download_done_rounded,
          key: const ValueKey('done'),
          color: scheme.primary,
        ),
        () => confirmDelete(context, [d!]),
      ),
    };
    return IconButton(
      tooltip: tip,
      onPressed: onTap,
      icon: SwapIcon(child: icon),
    );
  }

  /// Adds one episode and says so.
  static void start(
    BuildContext context,
    Anime anime,
    SourceInfo source,
    SourceEpisode episode,
  ) {
    if (Downloads.instance.add(anime, source, [episode]) == 0) return;
    if (Downloads.instance.wifiOnly) _sayIfWaiting(context);
  }

  /// The queue looks for Wi-Fi a moment after adding.
  static void _sayIfWaiting(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      if (Downloads.instance.waitingForWifi && messenger.mounted) {
        messenger.note('Downloads when you\'re on Wi-Fi');
      }
    });
  }
}

class _Ring extends StatelessWidget {
  const _Ring({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              // Turns until the first piece arrives.
              value: value <= 0 ? null : value,
            ),
          ),
          const Icon(Icons.pause_rounded, size: 12),
        ],
      ),
    );
  }
}

/// Asks, then deletes downloaded episodes from the phone.
Future<void> confirmDelete(
  BuildContext context,
  List<Download> gone, {
  String? title,
}) async {
  if (gone.isEmpty) return;
  final size = sizeLabel(gone.fold(0, (sum, d) => sum + d.bytes));
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        title ??
            (gone.length == 1
                ? 'Delete this download?'
                : 'Delete ${gone.length} downloads?'),
      ),
      content: Text('Frees $size. You can download it again later.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (ok == true) await Downloads.instance.remove(gone);
}

/// Which episodes to download: the next one, a few, or all of them.
Future<void> showDownloadMany(
  BuildContext context, {
  required Anime anime,
  required String showKey,
  required SourceInfo source,
  required List<SourceEpisode> episodes,
  required int watched,
}) async {
  final all = Downloads.instance;
  bool missing(SourceEpisode e) {
    final s = all.of(showKey, e)?.state;
    return s == null || s == DownloadState.failed || s == DownloadState.paused;
  }

  final every = episodes.where(missing).toList();
  final unwatched = every
      .where((e) => e.number == null || e.number! > watched)
      .toList();
  final messenger = ScaffoldMessenger.of(context);
  final options = [
    if (unwatched.isNotEmpty) ('Next episode', unwatched.take(1).toList()),
    if (unwatched.length > 1)
      (
        'Next ${unwatched.length < 5 ? unwatched.length : 5}',
        [...unwatched.take(5)],
      ),
    if (unwatched.length > 5) ('All unwatched', unwatched),
    if (every.length > unwatched.length) ('All episodes', every),
  ];
  if (options.isEmpty) {
    messenger.note('Everything is downloaded or on its way');
    return;
  }
  final picked = await showModalBottomSheet<List<SourceEpisode>>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (label, list) in options)
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: Text(label),
              trailing: Text(
                '${list.length}',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              onTap: () => Navigator.pop(context, list),
            ),
        ],
      ),
    ),
  );
  if (picked == null) return;
  final n = all.add(anime, source, picked);
  messenger.note(n == 1 ? 'Added 1 download' : 'Added $n downloads');
}
