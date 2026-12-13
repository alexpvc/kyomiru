import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/repo_info.dart';
import 'anime.dart';
import 'library.dart';
import 'playback.dart';
import 'stats.dart';

/// One episode you played, and how far you got.
class HistoryItem {
  const HistoryItem({
    required this.anime,
    required this.url,
    required this.name,
    required this.number,
    required this.at,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.page = 0,
    this.pages = 0,
  });

  final Anime anime;

  /// The episode's link on its source.
  final String url;
  final String name;
  final double? number;

  /// When you last played it.
  final DateTime at;
  final Duration position;
  final Duration duration;

  /// For a chapter: the page you were on (from 0), and how many it has.
  final int page;
  final int pages;

  String get showKey => Library.keyOf(anime);

  /// Same episode, whichever source played it.
  String get key => number != null ? '$showKey/n:$number' : '$showKey/u:$url';

  bool get finished =>
      pages > 0 ? page >= pages - 1 : isWatched(position, duration);

  double get fraction => pages > 0
      ? ((page + 1) / pages).clamp(0.0, 1.0)
      : duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  String get label => episodeName(name, number, manga: anime.manga);
}

/// "Episode 4" or "Chapter 4", or the source's own name when there's no number.
String episodeName(String name, double? number, {bool manga = false}) {
  final word = manga ? 'Chapter' : 'Episode';
  if (number == null) return name.isEmpty ? word : name;
  final n = number == number.roundToDouble() ? '${number.toInt()}' : '$number';
  return '$word $n';
}

/// What you played, newest first. On this phone only.
class History extends ChangeNotifier {
  History._();
  static final instance = History._();

  static const _key = 'history';
  static const _max = 300;
  static const _saveEvery = Duration(seconds: 30);

  late SharedPreferences _prefs;
  final _items = <HistoryItem>[];
  DateTime _saved = DateTime(0);

  List<HistoryItem> get items => List.unmodifiable(_items);

  /// Only what you watched, or only what you read.
  List<HistoryItem> kind({required bool manga}) => [
    for (final i in _items)
      if (i.anime.manga == manga) i,
  ];

  /// Call once at startup. Never throws.
  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _items.clear();
    try {
      final raw = _prefs.getString(_key);
      if (raw == null) return;
      final saved = jsonDecode(raw) as Map;
      final shows = {
        for (final e in (saved['shows'] as Map).entries)
          '${e.key}': Anime.fromJson((e.value as Map).cast<String, dynamic>()),
      };
      for (final j in saved['items'] as List) {
        final show = shows['${j['show']}'];
        if (show == null) continue;
        _items.add(
          HistoryItem(
            anime: show,
            url: '${j['url']}',
            name: '${j['name']}',
            number: (j['number'] as num?)?.toDouble(),
            at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
            position: Duration(milliseconds: j['position'] as int),
            duration: Duration(milliseconds: j['duration'] as int),
            page: (j['page'] as int?) ?? 0,
            pages: (j['pages'] as int?) ?? 0,
          ),
        );
      }
      _items.sort((a, b) => b.at.compareTo(a.at));
    } catch (e) {
      debugPrint('History: could not read everything ($e)');
    }
  }

  /// Notes that an episode is being played. Called every few seconds, so it
  /// only writes to storage now and then, or when [flush] is set.
  void record(
    Anime anime,
    SourceEpisode episode,
    Duration position,
    Duration duration, {
    bool flush = false,
    DateTime? now,
  }) {
    // A quick look isn't watching.
    if (position < const Duration(seconds: 10)) return;
    final item = HistoryItem(
      anime: anime,
      url: episode.url,
      name: episode.name,
      number: episode.number,
      at: now ?? DateTime.now(),
      position: position,
      duration: duration,
    );
    Stats.instance.played(item.key, position, now: item.at, flush: flush);
    _put(item, flush: flush);
  }

  /// Notes that you're on a page of a chapter.
  void recordPage(
    Anime anime,
    SourceEpisode chapter,
    int page,
    int pages, {
    bool flush = false,
    DateTime? now,
  }) {
    if (pages <= 0) return;
    final item = HistoryItem(
      anime: anime,
      url: chapter.url,
      name: chapter.name,
      number: chapter.number,
      at: now ?? DateTime.now(),
      page: page,
      pages: pages,
    );
    Stats.instance.read(item.key, page, now: item.at, flush: flush);
    _put(item, flush: flush);
  }

  void _put(HistoryItem item, {required bool flush}) {
    final isNew = _items.firstOrNull?.key != item.key;
    _items
      ..removeWhere((i) => i.key == item.key)
      ..insert(0, item);
    if (_items.length > _max) _items.removeRange(_max, _items.length);
    if (flush || isNew || item.at.difference(_saved) >= _saveEvery) {
      _save();
      notifyListeners();
    }
  }

  /// Removes one episode from the list.
  void remove(HistoryItem item) {
    _items.removeWhere((x) => x.key == item.key);
    _save();
    notifyListeners();
  }

  /// Removes everything about a show and returns it, for Undo.
  List<HistoryItem> removeShow(String showKey) {
    final gone = _items.where((i) => i.showKey == showKey).toList();
    _items.removeWhere((i) => i.showKey == showKey);
    _save();
    notifyListeners();
    return gone;
  }

  void restore(List<HistoryItem> gone) {
    final have = {for (final i in _items) i.key};
    _items
      ..addAll(gone.where((i) => !have.contains(i.key)))
      ..sort((a, b) => b.at.compareTo(a.at));
    _save();
    notifyListeners();
  }

  /// Clears the anime, or the manga.
  void clear({bool manga = false}) {
    _items.removeWhere((i) => i.anime.manga == manga);
    _save();
    notifyListeners();
  }

  void _save() {
    _saved = DateTime.now();
    _prefs.setString(
      _key,
      jsonEncode({
        // Each show once, however many of its episodes are listed.
        'shows': {for (final i in _items) i.showKey: i.anime.toJson()},
        'items': [
          for (final i in _items)
            {
              'show': i.showKey,
              'url': i.url,
              'name': i.name,
              'number': i.number,
              'at': i.at.millisecondsSinceEpoch,
              'position': i.position.inMilliseconds,
              'duration': i.duration.inMilliseconds,
              if (i.pages > 0) ...{'page': i.page, 'pages': i.pages},
            },
        ],
      }),
    );
  }
}

/// A show to pick up again, and at which episode.
class ContinueItem {
  const ContinueItem({
    required this.anime,
    required this.at,
    this.number,
    this.url,
    this.name = '',
    this.fraction = 0,
    this.left,
    this.pagesLeft,
    this.played = false,
  });

  final Anime anime;
  final DateTime at;
  final double? number;

  /// The episode's link, for one without a number.
  final String? url;
  final String name;

  /// How far into the episode you are.
  final double fraction;

  /// Time left in it, when it was started.
  final Duration? left;

  /// Pages left in it, for a chapter.
  final int? pagesLeft;

  /// Comes from what you played (and not only from your library).
  final bool played;

  String get label {
    final episode = episodeName(name, number, manga: anime.manga);
    final p = pagesLeft;
    if (p != null) return '$episode · $p ${p == 1 ? 'page' : 'pages'} left';
    final l = left;
    if (l == null) return episode;
    final min = (l.inSeconds / 60).ceil();
    return '$episode · $min min left';
  }
}

/// Shows to pick up again, newest first: the episode you were in the middle
/// of, or the next one. When you changed the library after playing (marked
/// episodes yourself, say), the library decides. Shows in your Watching list
/// that were never played here are included too; finished and caught-up
/// shows are not.
List<ContinueItem> continueWatching(
  List<HistoryItem> history,
  Iterable<LibraryEntry> library,
) {
  final entries = {for (final e in library) Library.keyOf(e.anime): e};
  final result = <ContinueItem>[];
  final seen = <String>{};

  ContinueItem? next(Anime a, int watched, DateTime at, bool played) {
    if (a.withWatched(watched).allWatched) return null;
    return ContinueItem(
      anime: a.withWatched(watched),
      at: at,
      number: watched + 1.0,
      played: played,
    );
  }

  // History is newest first, so the first one of a show is where you are.
  for (final i in history) {
    if (!seen.add(i.showKey)) continue;
    final e = entries[i.showKey];
    final anime = e?.anime.withWatched(e.watched) ?? i.anime;
    final libraryWins = e != null && e.updatedAt.isAfter(i.at);
    final at = libraryWins ? e.updatedAt : i.at;
    if (libraryWins && e.status == LibraryStatus.dropped) continue;

    final number = i.number;
    final done =
        i.finished || (libraryWins && number != null && e.watched >= number);
    ContinueItem? item;
    if (!done) {
      item = ContinueItem(
        anime: anime,
        at: at,
        number: number,
        url: i.url,
        name: i.name,
        fraction: i.fraction,
        left: i.pages > 0 ? null : i.duration - i.position,
        pagesLeft: i.pages > 0 ? i.pages - 1 - i.page : null,
        played: true,
      );
    } else if (libraryWins) {
      item = next(e.anime, e.watched, at, true);
    } else if (number != null) {
      item = next(anime, number.floor(), at, true);
    }
    if (item != null) result.add(item);
  }
  for (final e in entries.values) {
    if (e.status != LibraryStatus.watching) continue;
    if (seen.contains(Library.keyOf(e.anime))) continue;
    final item = next(e.anime, e.watched, e.updatedAt, false);
    if (item != null) result.add(item);
  }
  return result..sort((a, b) => b.at.compareTo(a.at));
}

/// "Today", "Yesterday", or the date.
String dayLabel(DateTime day, DateTime now) {
  final d = DateTime(day.year, day.month, day.day);
  final today = DateTime(now.year, now.month, now.day);
  if (d == today) return 'Today';
  if (d == DateTime(today.year, today.month, today.day - 1)) {
    return 'Yesterday';
  }
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final date = '${d.day} ${months[d.month - 1]}';
  return d.year == now.year ? date : '$date ${d.year}';
}
