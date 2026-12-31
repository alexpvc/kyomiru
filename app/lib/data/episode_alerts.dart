import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_settings.dart';
import 'anilist.dart';
import 'anilist_account.dart';
import 'anime.dart';
import 'library.dart';

/// New-episode alerts: keeps Android's list of shows to check up to date.
/// The checking itself runs in Android (EpisodeAlerts.kt), about twice a
/// day, even when the app is closed.
class EpisodeAlerts {
  EpisodeAlerts._();

  static const _channel = MethodChannel('animeapp/alerts');
  static const _downloads = MethodChannel('animeapp/downloads');

  /// What you're watching on AniList, once it has loaded in this run.
  static Map<int, Anime>? _aniList;

  /// The same from an earlier run, used until then (or without internet),
  /// so starting the app never drops shows or goes back to an old number.
  static const _savedKey = 'alerts_anilist';
  static Timer? _timer;

  /// Call once at startup.
  static void start() {
    Library.instance.addListener(_soon);
    AppSettings.episodeAlerts.addListener(_soon);
    AniListAccount.instance.addListener(_soon); // logging in or out
    _soon();
  }

  /// Called when your AniList Watching list has loaded.
  static void fromAniList(List<Anime> watching) {
    _aniList = {
      for (final a in watching)
        if (a.id != null && !a.manga) a.id!: a,
    };
    _soon();
  }

  /// Turning alerts on asks for permission to notify (Android 13+).
  static Future<void> askPermission() async {
    try {
      await _downloads.invokeMethod('askNotifications');
    } catch (_) {}
  }

  static void _soon() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), _send);
  }

  static Future<void> _send() async {
    try {
      final shows = showsToWatch(Library.instance.all, await _fromAniList());
      await _channel.invokeMethod('watch', {
        'on': AppSettings.episodeAlerts.value,
        'shows': [for (final s in shows) s.toMap()],
      });
    } on MissingPluginException {
      // Browser preview: no alerts.
    } catch (e) {
      debugPrint('EpisodeAlerts: $e');
    }
  }

  /// Your AniList Watching list: this run's, else the remembered one.
  static Future<List<AlertShow>> _fromAniList() async {
    final prefs = await SharedPreferences.getInstance();
    if (!AniListAccount.instance.loggedIn) {
      _aniList = null;
      await prefs.remove(_savedKey);
      return const [];
    }
    final loaded = _aniList;
    if (loaded == null) return decodeShows(prefs.getString(_savedKey));
    final shows = [
      for (final a in loaded.values)
        AlertShow(
          a.id!,
          a.title,
          a.coverUrl,
          watched: a.watched > 0 ? a.watched : null,
        ),
    ];
    await prefs.setString(_savedKey, encodeShows(shows));
    return shows;
  }

  /// Calls [run] whenever an alert is tapped while the app is running.
  static void onOpen(void Function(AlertOpen) run) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'open') return;
      final open = await takeOpen();
      if (open != null) run(open);
    });
  }

  /// What a tapped alert wants to open, once; null when there's nothing.
  static Future<AlertOpen?> takeOpen() async {
    try {
      return AlertOpen.fromMap(await _channel.invokeMapMethod('takeOpen'));
    } catch (_) {
      return null; // browser preview or tests
    }
  }

  /// The show an alert is about, for its page: from your library, else from
  /// your AniList list (with your progress there), else looked up. Without a
  /// connection it's just the title and cover the alert knew.
  static Future<Anime> showFor(AlertOpen open) async {
    for (final e in Library.instance.all) {
      if (e.anime.id == open.id) return e.anime.withWatched(e.watched);
    }
    const wait = Duration(seconds: 6);
    try {
      if (!(_aniList?.containsKey(open.id) ?? false) &&
          AniListAccount.instance.loggedIn) {
        await AniListAccount.instance.watching().timeout(wait);
      }
    } catch (_) {}
    final mine = _aniList?[open.id];
    if (mine != null) return mine;
    try {
      final found = await AniList.byId(open.id).timeout(wait);
      if (found != null) return found;
    } catch (_) {}
    return fromAlert(open);
  }

  /// The show, as far as the alert itself knows it.
  static Anime fromAlert(AlertOpen open) => Anime(
    id: open.id,
    title: open.title,
    coverUrl: open.cover,
    color: const Color(0xFF5B6CFF),
    episodes: 0,
    genres: const [],
    description: '',
  );

  /// Test builds: shows [count] alerts right away, for shows you're watching
  /// (or two well-known ones). They look and work like real ones.
  static Future<void> sample(int count) async {
    final shows = showsToWatch(
      Library.instance.all,
      await _fromAniList(),
    ).take(count).toList();
    for (final id in const [21, 154587, 1]) {
      if (shows.length >= count) break;
      if (shows.any((s) => s.id == id)) continue;
      Anime? a;
      try {
        a = await AniList.byId(id);
      } catch (_) {}
      shows.add(AlertShow(id, a?.title ?? 'Sample show $id', a?.coverUrl));
    }
    try {
      await _channel.invokeMethod('sample', {
        'shows': [
          for (final s in shows)
            {...s.toMap(), 'episode': (s.watched ?? 0) + 1},
        ],
      });
    } catch (e) {
      debugPrint('EpisodeAlerts: $e');
    }
  }
}

/// A show Android checks for new episodes, and what its alert can say.
class AlertShow {
  const AlertShow(this.id, this.title, this.cover, {this.watched});

  /// AniList id.
  final int id;
  final String title;
  final String? cover;

  /// How far you are, here or on AniList. Null when that's not known.
  final int? watched;

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'cover': ?cover,
    'watched': ?watched,
  };
}

String encodeShows(List<AlertShow> shows) =>
    jsonEncode([for (final s in shows) s.toMap()]);

/// Reads [encodeShows] back. Damaged data counts as none.
List<AlertShow> decodeShows(String? raw) {
  if (raw == null) return const [];
  try {
    return [
      for (final m in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
        AlertShow(
          m['id'] as int,
          m['title'] as String,
          m['cover'] as String?,
          watched: m['watched'] as int?,
        ),
    ];
  } catch (_) {
    return const [];
  }
}

/// What a tapped alert asks for: a show's page, and maybe an episode to play.
class AlertOpen {
  const AlertOpen({
    required this.id,
    required this.title,
    this.cover,
    this.episode,
  });

  final int id;
  final String title;
  final String? cover;

  /// Play this one. Null only opens the page.
  final int? episode;

  static AlertOpen? fromMap(Map<String, dynamic>? m) {
    final id = m?['id'];
    if (m == null || id is! int) return null;
    return AlertOpen(
      id: id,
      title: (m['title'] as String?) ?? 'A show you watch',
      cover: m['cover'] as String?,
      episode: m['episode'] as int?,
    );
  }
}

/// Shows to check: anime you're watching in the library plus your AniList
/// Watching list. One in both keeps the higher progress. At most 100.
List<AlertShow> showsToWatch(
  List<LibraryEntry> library,
  List<AlertShow> aniList,
) {
  final shows = <int, AlertShow>{
    for (final e in library)
      if (e.status == LibraryStatus.watching &&
          !e.anime.manga &&
          e.anime.id != null)
        e.anime.id!: AlertShow(
          e.anime.id!,
          e.anime.title,
          e.anime.coverUrl,
          watched: e.watched > 0 ? e.watched : null,
        ),
  };
  for (final a in aniList) {
    final mine = shows[a.id];
    final watched = max(mine?.watched ?? 0, a.watched ?? 0);
    shows[a.id] = AlertShow(
      a.id,
      mine?.title ?? a.title,
      mine?.cover ?? a.cover,
      watched: watched > 0 ? watched : null,
    );
  }
  return shows.values.take(100).toList();
}
