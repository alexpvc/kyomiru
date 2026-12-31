import 'dart:async';

import '../engine/engine.dart';
import 'playback.dart';

typedef FindVideos = Future<List<SourceVideo>> Function(
  SourceInfo source,
  SourceEpisode episode,
);

/// Asking a source for an episode's servers can take many seconds. This
/// keeps the answer for a while, and can ask ahead of time.
class VideoCache {
  VideoCache(this._find, {this.keep = const Duration(minutes: 15)});

  /// Tests replace it.
  static VideoCache instance = VideoCache(Engine.videos);

  final FindVideos _find;

  /// Links to videos stop working after a while.
  final Duration keep;

  static const _max = 12;

  final _kept = <String, (DateTime, List<SourceVideo>)>{};
  final _asking = <String, Future<List<SourceVideo>>>{};

  static String _key(SourceInfo s, SourceEpisode e) => '${s.key} ${e.url}';

  /// The servers kept from before, if they're recent enough.
  List<SourceVideo>? kept(SourceInfo s, SourceEpisode e) {
    final k = _kept[_key(s, e)];
    if (k == null || DateTime.now().difference(k.$1) > keep) return null;
    return k.$2;
  }

  /// Links into the app itself: the source runs a little server for them,
  /// and stops it the next time it's asked for any episode.
  static bool isInternal(SourceVideo v) {
    final host = Uri.tryParse(v.url)?.host;
    return host == 'localhost' || host == '127.0.0.1';
  }

  Future<List<SourceVideo>> get(
    SourceInfo s,
    SourceEpisode e, {
    bool fresh = false,
  }) {
    final key = _key(s, e);
    if (fresh) {
      _kept.remove(key);
    } else {
      final have = kept(s, e);
      if (have != null) return Future.value(have);
    }
    // Already being asked: share the answer.
    return _asking[key] ??= _ask(key, s, e);
  }

  Future<List<SourceVideo>> _ask(
    String key,
    SourceInfo s,
    SourceEpisode e,
  ) async {
    try {
      final found = await _find(s, e);
      final internal = found.any(isInternal);
      if (found.isNotEmpty) Playback.noteOwnServer(s.key, internal);
      if (found.isNotEmpty && !internal) {
        _kept.remove(key);
        _kept[key] = (DateTime.now(), found);
        while (_kept.length > _max) {
          _kept.remove(_kept.keys.first);
        }
      }
      return found;
    } finally {
      unawaited(_asking.remove(key));
    }
  }

  /// Asks ahead; a failure doesn't matter. Not for a source that ran its own
  /// server last time: those links can't be kept, and asking stops the server.
  Future<void> prepare(SourceInfo s, SourceEpisode e) async {
    if (Playback.hasOwnServer(s.key)) return;
    try {
      await get(s, e);
    } catch (_) {}
  }
}
