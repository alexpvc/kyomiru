import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Everything you'd hate to lose, in one file you keep: library, categories,
/// history, reading and watching positions, your profile name, chosen
/// sources, settings, repos and which extensions you installed.
///
/// Left out on purpose: the AniList login (kept in the phone's locked
/// store), downloads (the videos stay on the phone that has them), and the
/// engine's own data (rebuilt by adding the repos again).
class Backup {
  Backup._();

  static const format = 'animeapp-backup';
  static const version = 1;

  /// The app's own saved keys that go in a backup.
  static const keys = {
    // Library, history, progress
    'library', 'history', 'playback_positions', 'reading_pages',
    'reading_modes', 'source_links', 'last_source', 'last_manga_source',
    'categories',
    // Settings
    'accent', 'useWallpaper', 'theme', 'manga', 'adultSources',
    'readingMode', 'newestChapterFirst', 'readerBackground', 'quality',
    'downloadQuality', 'downloadAudio', 'downloads_wifi_only',
    'swipeHintSeen', 'onlyDownloaded', 'onlyUnwatched', 'subtitle_choice',
    'subtitle_scale', 'anilist_sync_progress', 'anilist_sync_per_show',
    'librarySort',
    // Profile (the AniList login itself stays out)
    'profile_name', 'profile_picture', 'stats',
    'episodeAlerts', 'updateAlerts',
    'browse_lang',
    'browse_manga_lang',
    'recent_searches',
    'recent_manga_searches',
  };

  /// Servers picked per source are saved as `server:<source>`.
  static bool includes(String key) =>
      keys.contains(key) || key.startsWith('server:');

  /// The file's text.
  static String make({
    required Map<String, Object> prefs,
    List<String> repos = const [],
    List<BackupSource> sources = const [],
    DateTime? now,
  }) {
    final saved = <String, Object>{};
    for (final e in prefs.entries) {
      if (!includes(e.key)) continue;
      final v = e.value;
      final type = switch (v) {
        bool() => 'bool',
        int() => 'int',
        double() => 'double',
        String() => 'string',
        List() => 'list',
        _ => null,
      };
      if (type != null) saved[e.key] = {'type': type, 'value': v};
    }
    return const JsonEncoder.withIndent(' ').convert({
      'format': format,
      'version': version,
      'made': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'repos': repos.toSet().toList(),
      'sources': [for (final s in sources) s.toJson()],
      'saved': saved,
    });
  }

  /// Reads a backup file. Throws [BackupError] saying what's wrong.
  static BackupContent read(String text) {
    Object? json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      throw const BackupError('This file is not a backup from this app.');
    }
    if (json is! Map || json['format'] != format) {
      throw const BackupError('This file is not a backup from this app.');
    }
    if ((json['version'] as num? ?? 0) > version) {
      throw const BackupError(
        'This backup is from a newer version of the app. Update the app first.',
      );
    }
    final prefs = <String, Object>{};
    final saved = json['saved'];
    if (saved is Map) {
      for (final e in saved.entries) {
        final key = '${e.key}';
        final entry = e.value;
        if (!includes(key) || entry is! Map) continue;
        final v = entry['value'];
        final value = switch ((entry['type'], v)) {
          ('bool', bool b) => b,
          ('int', num n) => n.toInt(),
          ('double', num n) => n.toDouble(),
          ('string', String s) => s,
          ('list', List l) => [for (final x in l) '$x'],
          _ => null,
        };
        if (value != null) prefs[key] = value;
      }
    }
    return BackupContent(
      made: DateTime.tryParse('${json['made']}')?.toLocal(),
      prefs: prefs,
      repos: [
        for (final r in json['repos'] as List? ?? const [])
          if (r is String && r.isNotEmpty) r,
      ],
      sources: [
        for (final s in json['sources'] as List? ?? const [])
          if (s is Map && s['key'] is String)
            BackupSource('${s['key']}', '${s['name'] ?? s['key']}'),
      ],
    );
  }

  /// The app's saved values that belong in a backup.
  static Map<String, Object> collect(SharedPreferences p) => {
    for (final k in p.getKeys())
      if (includes(k) && p.get(k) != null) k: p.get(k)!,
  };

  /// Replaces the app's saved values with the backup's. Values the backup
  /// doesn't have go back to their defaults. Nothing else is touched.
  static Future<void> apply(SharedPreferences p, BackupContent b) async {
    for (final k in p.getKeys().toList()) {
      if (includes(k) && !b.prefs.containsKey(k)) await p.remove(k);
    }
    for (final e in b.prefs.entries) {
      switch (e.value) {
        case final bool v:
          await p.setBool(e.key, v);
        case final int v:
          await p.setInt(e.key, v);
        case final double v:
          await p.setDouble(e.key, v);
        case final String v:
          await p.setString(e.key, v);
        case final List<String> v:
          await p.setStringList(e.key, v);
      }
    }
  }

  /// Name for a new backup file, e.g. animeapp-backup-2026-12-10.json.
  static String fileName(DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'animeapp-backup-${now.year}-${two(now.month)}-${two(now.day)}.json';
  }

  // ------------------------------------------------------------ Android

  static const _channel = MethodChannel('animeapp/backup');

  /// Lets you choose where to save. True when saved, false when it failed,
  /// null when you backed out.
  static Future<bool?> saveFile(String name, String text) =>
      _channel.invokeMethod<bool>('save', {'name': name, 'text': text});

  /// Lets you pick a file. Null when you backed out.
  static Future<String?> openFile() => _channel.invokeMethod<String>('open');

  /// Starts the app again, so everything restored is read fresh.
  static Future<void> restartApp() => _channel.invokeMethod('restart');
}

/// An installed extension, so a restore can install it again.
class BackupSource {
  const BackupSource(this.key, this.name);

  /// Same as SourceInfo.key.
  final String key;
  final String name;

  Map<String, Object> toJson() => {'key': key, 'name': name};
}

/// What a backup file holds.
class BackupContent {
  const BackupContent({
    required this.made,
    required this.prefs,
    required this.repos,
    required this.sources,
  });

  final DateTime? made;
  final Map<String, Object> prefs;
  final List<String> repos;
  final List<BackupSource> sources;

  int _count(String key) {
    try {
      final v = jsonDecode(prefs[key] as String? ?? '[]');
      return v is List ? v.length : (v is Map ? v.length : 0);
    } catch (_) {
      return 0;
    }
  }

  /// Shows and manga in the library.
  int get libraryCount => _count('library');
  int get historyCount => _count('history');

  /// "12 in library · 40 in history · 2 repos · 5 extensions"
  String get summary {
    String n(int count, String one) => '$count ${count == 1 ? one : '${one}s'}';
    return [
      '$libraryCount in library',
      '$historyCount in history',
      n(repos.length, 'repo'),
      n(sources.length, 'extension'),
    ].join(' · ');
  }
}

class BackupError implements Exception {
  const BackupError(this.message);
  final String message;

  @override
  String toString() => message;
}
