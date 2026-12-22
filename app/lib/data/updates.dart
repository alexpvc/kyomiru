import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:install_plugin/install_plugin.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The in-app updater: asks GitHub Releases whether a newer Kyomiru is out,
/// downloads the APK for this phone when the user taps Update, then hands it
/// to Android's own installer.
///
/// One small request at most every 12 hours; nothing is downloaded until the
/// user says so.
class Updates {
  Updates._();

  static const repo = 'alexpvc/kyomiru';

  /// The newest published release (GitHub leaves out drafts and
  /// pre-releases here).
  static final latestUrl = Uri.parse(
    'https://api.github.com/repos/$repo/releases/latest',
  );

  static const checkEvery = Duration(hours: 12);
  static const _lastCheckKey = 'updates_last_check';

  /// The version this copy of the app was built as (from pubspec.yaml).
  static String? get installed => appBuildName;

  /// The phone's processor type, as the APK files name it.
  static String? get abi => abiFromPlatform(Platform.version);

  /// Reads the processor type out of Dart's version line, which ends with
  /// something like `on "android_arm64"`.
  @visibleForTesting
  static String? abiFromPlatform(String version) {
    final m = RegExp(r'"android_(\w+)"').firstMatch(version);
    return switch (m?.group(1)) {
      'arm64' => 'arm64-v8a',
      'arm' => 'armeabi-v7a',
      'x64' => 'x86_64',
      'ia32' => 'x86',
      _ => null,
    };
  }

  /// Asks GitHub for the latest release and compares it with [current].
  static Future<UpdateCheck> check({
    http.Client? client,
    String? current,
  }) async {
    current ??= installed;
    if (current == null) return const UpdateFailed('Unknown app version');
    final c = client ?? http.Client();
    try {
      final r = await c
          .get(
            latestUrl,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Kyomiru',
            },
          )
          .timeout(const Duration(seconds: 15));
      // The server answered (even "not found"), so the next automatic
      // check waits its 12 hours.
      await _remember();
      if (r.statusCode != 200) return UpdateFailed('GitHub: ${r.statusCode}');
      final release = Release.fromJson(
        jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>,
      );
      if (release == null) return const UpToDate();
      return isNewer(release.version, current)
          ? UpdateAvailable(release)
          : const UpToDate();
    } catch (e) {
      return UpdateFailed('$e');
    } finally {
      if (client == null) c.close();
    }
  }

  /// True when 12 hours have passed since the last answered check.
  static Future<bool> due({DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(_lastCheckKey);
    if (last == null) return true;
    final since = (now ?? DateTime.now()).difference(
      DateTime.fromMillisecondsSinceEpoch(last),
    );
    return since >= checkEvery || since.isNegative;
  }

  static Future<void> _remember() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);
  }

  /// "0.1.0" -> [0, 1, 0]. Null for anything else, including test builds
  /// like "0.1.1-test.4".
  static List<int>? parse(String version) {
    final v = version.trim().replaceFirst(RegExp('^[vV]'), '');
    if (!RegExp(r'^\d+(\.\d+)*$').hasMatch(v)) return null;
    return [for (final p in v.split('.')) int.parse(p)];
  }

  /// Whether [latest] is a higher version than [current].
  static bool isNewer(String latest, String current) {
    final a = parse(latest), b = parse(current);
    if (a == null || b == null) return false;
    for (var i = 0; i < a.length || i < b.length; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  /// Downloads [asset] to the app's cache folder, reporting 0..1 progress.
  static Future<File> download(
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${asset.name}');
    try {
      final r = await c.send(http.Request('GET', Uri.parse(asset.url)));
      if (r.statusCode != 200) {
        throw HttpException('Download failed (${r.statusCode})');
      }
      final total = r.contentLength ?? asset.size;
      final sink = file.openWrite();
      var got = 0;
      try {
        await for (final chunk in r.stream) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress?.call((got / total).clamp(0, 1));
        }
      } finally {
        await sink.close();
      }
      if (asset.size > 0 && got != asset.size) {
        throw const HttpException('The download was cut short');
      }
      return file;
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Opens Android's Install prompt for [apk]. The first time, Android asks
  /// to allow installs from Kyomiru. Returns an error message, or null.
  static Future<String?> install(File apk) async {
    try {
      final r = await InstallPlugin.installApk(apk.path);
      if (r is Map && r['isSuccess'] == true) return null;
      return switch (r is Map ? r['errorMessage'] : null) {
        'Install Cancel' => 'Install cancelled',
        'Request Install Permission Fail' =>
          'Kyomiru needs permission to install apps',
        final String m => m,
        _ => 'Install failed',
      };
    } on PlatformException catch (e) {
      return e.message ?? 'Install failed';
    }
  }
}

/// What a check found.
sealed class UpdateCheck {
  const UpdateCheck();
}

class UpToDate extends UpdateCheck {
  const UpToDate();
}

class UpdateAvailable extends UpdateCheck {
  const UpdateAvailable(this.release);
  final Release release;
}

class UpdateFailed extends UpdateCheck {
  const UpdateFailed(this.reason);
  final String reason;
}

/// One GitHub release, as much of it as the pop-up needs.
class Release {
  const Release({
    required this.version,
    required this.published,
    required this.notes,
    required this.assets,
  });

  /// "0.1.1" (the tag without its "v").
  final String version;
  final DateTime? published;

  /// The changelog, in Markdown.
  final String notes;
  final List<ReleaseAsset> assets;

  /// Null for drafts, pre-releases and tags that aren't plain versions.
  static Release? fromJson(Map<String, dynamic> json) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = json['tag_name'];
    if (tag is! String || Updates.parse(tag) == null) return null;
    return Release(
      version: tag.replaceFirst(RegExp('^[vV]'), ''),
      published: DateTime.tryParse('${json['published_at']}')?.toLocal(),
      notes: json['body'] is String ? json['body'] as String : '',
      assets: [
        for (final a in json['assets'] as List? ?? const [])
          if (a is Map<String, dynamic> &&
              a['name'] is String &&
              a['browser_download_url'] is String)
            ReleaseAsset(
              name: a['name'] as String,
              url: a['browser_download_url'] as String,
              size: (a['size'] as num?)?.toInt() ?? 0,
            ),
      ],
    );
  }

  /// The APK built for [abi] (like "arm64-v8a"); a lone universal APK if
  /// that's all there is.
  ReleaseAsset? apkFor(String? abi) {
    final apks = [
      for (final a in assets)
        if (a.name.toLowerCase().endsWith('.apk')) a,
    ];
    if (abi != null) {
      for (final a in apks) {
        if (a.name.endsWith('-$abi.apk')) return a;
      }
    }
    final universal = apks.where(
      (a) => a.name.contains('universal') || apks.length == 1,
    );
    return universal.isEmpty ? null : universal.first;
  }

  /// The release notes without the "Which file do I download?" part, which
  /// is for people on the GitHub page, and without a title that only repeats
  /// the version.
  String get changelog {
    final out = <String>[];
    var skipping = false;
    var first = true;
    for (final line in const LineSplitter().convert(notes)) {
      final heading = RegExp(r'^#{1,6}\s').hasMatch(line);
      if (heading) {
        skipping = line.toLowerCase().contains('which file');
        if (first && RegExp(r'^#+\s+Kyomiru\b').hasMatch(line)) {
          first = false;
          continue;
        }
      }
      // The download badges on top don't count as the first line.
      if (line.trim().isNotEmpty && !line.trim().startsWith('![')) {
        first = false;
      }
      if (!skipping) out.add(line);
    }
    return out.join('\n').trim();
  }

  /// A made-up release, for trying the pop-up in test builds.
  static final sample = Release.fromJson(sampleJson)!;

  static final sampleJson = <String, dynamic>{
    'tag_name': 'v0.2.0',
    'draft': false,
    'prerelease': false,
    'published_at': '2026-12-12T18:00:00Z',
    'body': '''
## Kyomiru 0.2.0

### 🌟 What's new
- **In-app updates**: Kyomiru tells you when a new version is out and installs it for you
- Stats in Settings: shows, episodes and hours watched; manga series, chapters and pages read
- A local profile with your name and a linked account picture

### Fixes
- Skip intro ignores AniSkip answers with impossible times
- Smoother tab changes on slower phones
- The reader remembers the page when you turn the phone

### 📥 Which file do I download?
| File | For |
|---|---|
| **Kyomiru-v0.2.0-arm64-v8a.apk** | Almost every phone |
''',
    'assets': [
      for (final (abi, size) in [
        ('arm64-v8a', 31457280),
        ('armeabi-v7a', 28311552),
      ])
        {
          'name': 'Kyomiru-v0.2.0-$abi.apk',
          'browser_download_url':
              'https://github.com/$_sampleRepo/releases/download/v0.2.0/Kyomiru-v0.2.0-$abi.apk',
          'size': size,
        },
    ],
  };

  static const _sampleRepo = Updates.repo;
}

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
  });

  final String name;
  final String url;

  /// In bytes; 0 when GitHub didn't say.
  final int size;
}
