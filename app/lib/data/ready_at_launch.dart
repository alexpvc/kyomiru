import 'dart:async';

import '../app_settings.dart';
import '../engine/engine.dart';
import 'downloads.dart';
import 'episode_lists.dart';
import 'history.dart';
import 'library.dart';
import 'video_cache.dart';

/// Gets the links (never the video) for the first show in Continue watching
/// once Home is there, so tapping it starts almost at once. Once per launch,
/// one request at most, and only when nothing else needs the sources.
class ReadyAtLaunch {
  ReadyAtLaunch();

  static final instance = ReadyAtLaunch();

  bool _started = false;
  bool _off = false;

  /// You opened or searched something yourself: the sources are yours now.
  void leaveIt() => _off = true;

  /// [home] ends with whether Home could load (false counts as offline);
  /// [opening] when the opening is gone.
  Future<void> start({
    required Future<bool> home,
    required Future<void> opening,
  }) async {
    if (_started) return;
    _started = true;
    try {
      final online = await home;
      await opening;
      if (online) await _prepare();
    } catch (_) {
      // Only a head start: tapping the card asks again.
    }
  }

  bool get _busy =>
      _off ||
      // Its card isn't on screen then.
      AppSettings.manga.value ||
      Downloads.instance.unfinished.any(
        (d) =>
            d.state == DownloadState.running ||
            (d.state == DownloadState.queued &&
                !Downloads.instance.waitingForWifi),
      );

  Future<void> _prepare() async {
    if (_busy) return;
    final item = continueWatching(
      History.instance.kind(manga: false),
      Library.instance.kind(manga: false),
    ).firstOrNull;
    if (item == null) return;
    final showKey = Library.keyOf(item.anime);
    // No saved list: not worth reading a whole one for.
    final saved = await EpisodeLists.ofShow(showKey);
    if (saved == null) return;
    final episode =
        saved.episodes
            .where((e) => item.number != null && e.number == item.number)
            .firstOrNull ??
        saved.episodes.where((e) => e.url == item.url).firstOrNull;
    if (episode == null) return;
    final source = await _source(saved.link.sourceKey);
    if (source == null || _busy) return;
    if (Downloads.instance.of(showKey, episode)?.done ?? false) return;
    await VideoCache.instance.prepare(source, episode);
  }

  /// The source, once it has started; null when it's not installed.
  static Future<SourceInfo?> _source(String key) {
    final found = Completer<SourceInfo?>();
    void look() {
      if (found.isCompleted) return;
      final s = Engine.sources.value;
      final source = s.installed.where((x) => x.key == key).firstOrNull;
      if (source != null || !s.loading) found.complete(source);
    }

    Engine.sources.addListener(look);
    look();
    return found.future.whenComplete(() => Engine.sources.removeListener(look));
  }
}
