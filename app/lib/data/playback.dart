import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/repo_info.dart';

/// An episode counts as watched from here on.
const watchedFraction = 0.9;

/// Where you stopped in an episode.
class StoppedAt {
  const StoppedAt(this.position, this.duration, this.at);

  final Duration position;
  final Duration duration;

  /// When it was saved (milliseconds), to drop the oldest first.
  final int at;

  double get fraction => duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
}

/// Whether playback got far enough to call the episode watched.
bool isWatched(Duration position, Duration duration) =>
    duration > const Duration(seconds: 30) &&
    position.inMilliseconds >= duration.inMilliseconds * watchedFraction;

/// Whether a position is worth coming back to: not the first seconds, and
/// not already watched.
bool worthResuming(Duration position, Duration duration) =>
    position >= const Duration(seconds: 10) &&
    duration > Duration.zero &&
    !isWatched(position, duration);

/// The quality a server's label names ("1080p · Server 2"), or null.
int? qualityOf(String label) {
  final m = RegExp(r'(\d{3,4})\s*p\b', caseSensitive: false).firstMatch(label);
  if (m != null) return int.parse(m[1]!);
  if (RegExp(r'\b4k\b', caseSensitive: false).hasMatch(label)) return 2160;
  return null;
}

/// The number in a quality setting: "1080p" is 1080, "Auto" is null.
int? wantedQuality(String setting) => qualityOf(setting);

/// The closest quality at or below [wanted]; the lowest one when all are
/// higher. Null when there's nothing to choose.
int? closestQuality(Iterable<int> available, int wanted) {
  final sorted = available.toSet().toList()..sort();
  if (sorted.isEmpty) return null;
  return sorted.where((q) => q <= wanted).lastOrNull ?? sorted.first;
}

/// The qualities an HLS playlist offers: height to bandwidth (the highest
/// when several share a height). Empty when it has no choice to offer.
Map<int, int> hlsQualities(String playlist) {
  final found = <int, int>{};
  for (final line in const LineSplitter().convert(playlist)) {
    if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
    final height = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(line)?[1];
    final rate = RegExp(r'[:,]BANDWIDTH=(\d+)').firstMatch(line)?[1];
    if (height == null || rate == null) continue;
    final h = int.parse(height), r = int.parse(rate);
    if (r > (found[h] ?? 0)) found[h] = r;
  }
  return found;
}

/// Which video to start with: the server you last picked on this source,
/// else the closest to your preferred quality, else the source's first.
SourceVideo pickVideo(
  List<SourceVideo> videos, {
  required String quality,
  String? lastServer,
}) {
  final last = videos.where((v) => v.label == lastServer).firstOrNull;
  if (last != null) return last;
  final wanted = wantedQuality(quality);
  if (wanted != null) {
    final best = closestQuality(
      videos.map((v) => qualityOf(v.label)).whereType<int>(),
      wanted,
    );
    if (best != null) {
      return videos.firstWhere((v) => qualityOf(v.label) == best);
    }
  }
  return videos.first;
}

/// Which of the subtitle [labels] to start with: your last choice (or the
/// same language under another name), else English. Full subtitles come
/// before ones that only cover signs and songs. Null when neither exists.
int? pickSubtitle(List<String> labels, String? preferred) {
  final exact = labels.indexWhere((l) => l == preferred);
  if (exact >= 0) return exact;
  final partial = RegExp(r'sign|song|forced', caseSensitive: false);
  int? speaking(String language) {
    final found = [
      for (var i = 0; i < labels.length; i++)
        if (labels[i].toLowerCase().contains(language)) i,
    ];
    return found.where((i) => !partial.hasMatch(labels[i])).firstOrNull ??
        found.firstOrNull;
  }

  final language = preferred?.toLowerCase().split(RegExp(r' · | \(')).first;
  return (language == null || language.isEmpty ? null : speaking(language)) ??
      speaking('english') ??
      (labels.contains('en') ? labels.indexOf('en') : null);
}

/// Playback memory, on this phone only: where you stopped, the servers you
/// picked, and how you like subtitles.
class Playback {
  Playback._();

  static const _positionsKey = 'playback_positions';
  static const _maxPositions = 500;
  static const subtitlesOff = 'off';

  static late SharedPreferences _prefs;
  static final _positions = <String, StoppedAt>{};

  /// Call once at startup. Never throws.
  static Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _positions.clear();
    _loaded = true;
    _ownServer
      ..clear()
      ..addAll(_prefs.getStringList(_ownServerKey) ?? const []);
    try {
      final saved = jsonDecode(_prefs.getString(_positionsKey) ?? '{}') as Map;
      for (final e in saved.entries) {
        final v = (e.value as List).cast<int>();
        _positions['${e.key}'] = StoppedAt(
          Duration(milliseconds: v[0]),
          Duration(milliseconds: v[1]),
          v[2],
        );
      }
    } catch (e) {
      debugPrint('Playback: could not read all positions ($e)');
    }
  }

  /// Sources whose last links led to a server of their own on this phone.
  static const _ownServerKey = 'own_server_sources';
  static final _ownServer = <String>{};
  static bool _loaded = false;

  static bool hasOwnServer(String sourceKey) => _ownServer.contains(sourceKey);

  static void noteOwnServer(String sourceKey, bool own) {
    final changed = own
        ? _ownServer.add(sourceKey)
        : _ownServer.remove(sourceKey);
    if (changed && _loaded) {
      _prefs.setStringList(_ownServerKey, _ownServer.toList());
    }
  }

  /// By number, so it survives changing source; by link when unnumbered.
  static String episodeKey(String showKey, SourceEpisode e) =>
      e.number != null ? '$showKey/n:${e.number}' : '$showKey/u:${e.url}';

  static StoppedAt? of(String showKey, SourceEpisode e) =>
      _positions[episodeKey(showKey, e)];

  static void save(
    String showKey,
    SourceEpisode e,
    Duration position,
    Duration duration,
  ) {
    final key = episodeKey(showKey, e);
    if (worthResuming(position, duration)) {
      _positions[key] = StoppedAt(
        position,
        duration,
        DateTime.now().millisecondsSinceEpoch,
      );
    } else if (_positions.remove(key) == null) {
      return;
    }
    if (_positions.length > _maxPositions) {
      final oldest = _positions.entries.toList()
        ..sort((a, b) => a.value.at.compareTo(b.value.at));
      for (final o in oldest.take(_positions.length - _maxPositions)) {
        _positions.remove(o.key);
      }
    }
    _prefs.setString(
      _positionsKey,
      jsonEncode({
        for (final p in _positions.entries)
          p.key: [
            p.value.position.inMilliseconds,
            p.value.duration.inMilliseconds,
            p.value.at,
          ],
      }),
    );
  }

  /// Forgets where you stopped, everywhere.
  static void clearPositions() {
    _positions.clear();
    _prefs.remove(_positionsKey);
  }

  /// The server you picked on a source, unless you've since changed your
  /// preferred [quality] in Settings.
  static String? serverFor(String sourceKey, String quality) {
    final saved = _prefs.getStringList('server:$sourceKey');
    if (saved == null || saved.length != 2 || saved[0] != quality) return null;
    return saved[1];
  }

  /// The source's own settings decide again (you just changed them).
  static void forgetServer(String sourceKey) =>
      _prefs.remove('server:$sourceKey');

  static void saveServer(String sourceKey, String quality, String label) =>
      _prefs.setStringList('server:$sourceKey', [quality, label]);

  /// Last subtitle choice: a label, [subtitlesOff], or null.
  static String? get subtitle => _prefs.getString('subtitle_choice');
  static set subtitle(String? v) => _prefs.setString('subtitle_choice', v!);

  static double get subtitleScale => _prefs.getDouble('subtitle_scale') ?? 1.0;
  static set subtitleScale(double v) => _prefs.setDouble('subtitle_scale', v);
}
