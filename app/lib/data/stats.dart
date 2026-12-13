import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'history.dart';
import 'library.dart';

/// What can't be worked out from the library and history afterwards: time
/// spent in the player and pages turned. Counted from the day this version
/// first ran ([since]); what history still held then is counted in too.
class Stats {
  Stats._();
  static final instance = Stats._();

  static const key = 'stats';
  static const _maxChapters = 300;
  static const _saveEvery = Duration(seconds: 30);

  SharedPreferences? _prefs;
  DateTime since = DateTime.now();
  Duration watched = Duration.zero;
  int pages = 0;

  /// Furthest page reached per chapter, so reading back and forth counts
  /// each page once. Oldest chapters are forgotten first.
  final _furthest = <String, int>{};

  /// The episode playing and where it was at the last call.
  String? _episode;
  Duration _lastPosition = Duration.zero;
  DateTime _lastAt = DateTime(0);
  DateTime _saved = DateTime(0);

  /// Call once at startup, after [History] loaded. Never throws.
  Future<void> load({DateTime? now}) async {
    final p = _prefs = await SharedPreferences.getInstance();
    _furthest.clear();
    _episode = null;
    final raw = p.getString(key);
    if (raw == null) {
      _seed(History.instance.items, now ?? DateTime.now());
      _write();
      return;
    }
    try {
      final j = jsonDecode(raw) as Map;
      since = DateTime.fromMillisecondsSinceEpoch(j['since'] as int);
      watched = Duration(milliseconds: (j['watchedMs'] as num).toInt());
      pages = (j['pages'] as num).toInt();
      for (final e in ((j['furthest'] as Map?) ?? const {}).entries) {
        _furthest['${e.key}'] = (e.value as num).toInt();
      }
    } catch (e) {
      debugPrint('Stats: could not read them ($e)');
    }
  }

  /// First run: start from what history still remembers.
  void _seed(List<HistoryItem> history, DateTime now) {
    since = now;
    watched = Duration.zero;
    pages = 0;
    for (final i in history) {
      if (i.pages > 0) {
        pages += i.page + 1;
        _furthest[i.key] = i.page;
      } else {
        final p = i.duration > Duration.zero && i.position > i.duration
            ? i.duration
            : i.position;
        watched += p;
      }
    }
  }

  /// The player is at [position] in an episode ([key] as in
  /// [HistoryItem.key]). Adds the time played since the last call; jumps
  /// (seeking, opening mid-episode) don't count.
  void played(
    String key,
    Duration position, {
    DateTime? now,
    bool flush = false,
  }) {
    final at = now ?? DateTime.now();
    if (key == _episode && position > _lastPosition) {
      final gap = at.difference(_lastAt);
      // Double speed plays two seconds a second; more than that is a jump.
      if (gap > Duration.zero &&
          position - _lastPosition <= gap * 2 + const Duration(seconds: 2)) {
        watched += position - _lastPosition;
      }
    }
    _episode = key;
    _lastPosition = position;
    _lastAt = at;
    _maybeSave(at, flush);
  }

  /// You're on [page] (from 0) of a chapter. Each page counts once.
  void read(String key, int page, {DateTime? now, bool flush = false}) {
    final before = _furthest.remove(key) ?? -1;
    if (page > before) pages += page - before;
    _furthest[key] = page > before ? page : before;
    if (_furthest.length > _maxChapters) _furthest.remove(_furthest.keys.first);
    _maybeSave(now ?? DateTime.now(), flush);
  }

  void _maybeSave(DateTime at, bool flush) {
    if (flush || at.difference(_saved) >= _saveEvery) {
      _saved = at;
      _write();
    }
  }

  void _write() => _prefs?.setString(
    key,
    jsonEncode({
      'since': since.millisecondsSinceEpoch,
      'watchedMs': watched.inMilliseconds,
      'pages': pages,
      'furthest': _furthest,
    }),
  );

  /// Everything on the Stats page.
  StatsSummary summary() => summarize(
    library: Library.instance.all,
    history: History.instance.items,
    watched: watched,
    pages: pages,
  );
}

/// The numbers for one kind (anime or manga).
class KindStats {
  const KindStats({required this.titles, required this.done});

  /// Shows (or series) you started.
  final int titles;

  /// Episodes (or chapters) finished.
  final int done;
}

class StatsSummary {
  const StatsSummary({
    required this.anime,
    required this.manga,
    required this.watched,
    required this.estimated,
    required this.pages,
  });

  final KindStats anime;
  final KindStats manga;

  /// Time measured in the player.
  final Duration watched;

  /// Every watched episode times its usual length, including episodes you
  /// marked yourself.
  final Duration estimated;
  final int pages;
}

/// Works out the numbers. Per title, episodes are the library's count or
/// the finished ones in history, whichever is higher.
StatsSummary summarize({
  required Iterable<LibraryEntry> library,
  required List<HistoryItem> history,
  required Duration watched,
  required int pages,
}) {
  final done = <String, int>{};
  final manga = <String, bool>{};
  final lengths = <Duration>[];
  for (final i in history) {
    manga[i.showKey] = i.anime.manga;
    done.putIfAbsent(i.showKey, () => 0);
    if (i.finished) done[i.showKey] = done[i.showKey]! + 1;
    if (!i.anime.manga && i.duration > const Duration(minutes: 1)) {
      lengths.add(i.duration);
    }
  }
  for (final e in library) {
    final k = Library.keyOf(e.anime);
    if (e.watched <= 0 && !done.containsKey(k)) continue;
    manga[k] = e.anime.manga;
    if (e.watched > (done[k] ?? 0)) done[k] = e.watched;
  }
  KindStats kind(bool m) {
    var titles = 0, count = 0;
    for (final e in done.entries) {
      if (manga[e.key] != m) continue;
      titles++;
      count += e.value;
    }
    return KindStats(titles: titles, done: count);
  }

  final anime = kind(false);
  // Usual episode length from what you played; 24 minutes before that.
  final usual = lengths.isEmpty
      ? const Duration(minutes: 24)
      : lengths.reduce((a, b) => a + b) ~/ lengths.length;
  final estimated = usual * anime.done;
  return StatsSummary(
    anime: anime,
    manga: kind(true),
    watched: watched,
    estimated: estimated > watched ? estimated : watched,
    pages: pages,
  );
}

/// "42 h", "1 h 5 min", "35 min".
String hoursLabel(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  if (h >= 10) return '$h h';
  if (h > 0) return m == 0 ? '$h h' : '$h h $m min';
  return '${d.inMinutes} min';
}
