import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import 'anime.dart';
import 'library.dart';

/// New-episode alerts: keeps Android's list of shows to check up to date.
/// The checking itself runs in Android (EpisodeAlerts.kt), about twice a
/// day, even when the app is closed.
class EpisodeAlerts {
  EpisodeAlerts._();

  static const _channel = MethodChannel('animeapp/alerts');
  static const _downloads = MethodChannel('animeapp/downloads');

  /// What you're watching on AniList, as last loaded.
  static Map<int, String> _aniList = const {};
  static Timer? _timer;

  /// Call once at startup.
  static void start() {
    Library.instance.addListener(_soon);
    AppSettings.episodeAlerts.addListener(_soon);
    _soon();
  }

  /// Called when your AniList Watching list has loaded.
  static void fromAniList(List<Anime> watching) {
    _aniList = {
      for (final a in watching)
        if (a.id != null && !a.manga) a.id!: a.title,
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
    final shows = showsToWatch(Library.instance.all, _aniList);
    try {
      await _channel.invokeMethod('watch', {
        'on': AppSettings.episodeAlerts.value,
        'shows': {for (final e in shows.entries) '${e.key}': e.value},
      });
    } on MissingPluginException {
      // Browser preview: no alerts.
    } catch (e) {
      debugPrint('EpisodeAlerts: $e');
    }
  }
}

/// Shows to check: anime you're watching in the library plus your AniList
/// Watching list, by AniList id. At most 100.
Map<int, String> showsToWatch(
  List<LibraryEntry> library,
  Map<int, String> aniList,
) {
  final shows = <int, String>{
    for (final e in library)
      if (e.status == LibraryStatus.watching &&
          !e.anime.manga &&
          e.anime.id != null)
        e.anime.id!: e.anime.title,
  };
  for (final e in aniList.entries) {
    shows.putIfAbsent(e.key, () => e.value);
  }
  return Map.fromEntries(shows.entries.take(100));
}
