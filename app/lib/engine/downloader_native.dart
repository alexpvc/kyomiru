import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartotsu_extension_bridge/Engines/Ffmpeg/FfmpegAddon.dart';
import 'package:dartotsu_extension_bridge/downloads.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../app_settings.dart';
import '../data/downloads.dart';
import '../data/history.dart' show episodeName;
import '../data/playback.dart';
import 'engine.dart';

/// Downloads episodes into the app's own folder on the phone. Deleted with
/// the app, and not visible to the gallery.
class PhoneDownloader implements DownloadRunner {
  static const _channel = MethodChannel('animeapp/downloads');

  static Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('Downloader: $method failed ($e)');
      return null;
    }
  }

  @override
  String? location;

  /// Whether Android lets the app use folders of your choice; with [ask] it
  /// opens the page where you can allow that.
  static Future<bool> allowFolders({required bool ask}) async =>
      await _call<bool>(ask ? 'askAllFiles' : 'allFiles') ?? false;

  /// Lets you pick a folder; null when you didn't.
  static Future<String?> pickFolder() async {
    final path = await _call<String>('pickFolder');
    if (path == null || path.isNotEmpty) return path;
    throw const RepoError('That place isn\'t a folder on this phone');
  }

  static Future<Directory> _rootOf(String? location) async {
    if (location != null) {
      // A folder of its own, so the mark below hides nothing else.
      return Directory('$location/Anime App');
    }
    final base =
        await getExternalStorageDirectory() ??
        await getApplicationSupportDirectory();
    return Directory('${base.path}/downloads');
  }

  static Future<Directory> _ready(String? location) async {
    final root = await _rootOf(location);
    await root.create(recursive: true);
    // Keeps videos out of gallery apps.
    final mark = File('${root.path}/.nomedia');
    if (!await mark.exists()) await mark.create();
    return root;
  }

  @override
  Future<void> checkLocation(String? location) async {
    try {
      final root = await _ready(location);
      final probe = File('${root.path}/.check');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
    } on FileSystemException {
      throw const RepoError('The app can\'t write in that folder');
    }
  }

  /// "Show/Episode 4 k3j9f", so it can be found in a file manager.
  static String _pathOf(Download d) =>
      '${safeName(d.anime.title)}/'
      '${safeName(episodeName(d.episode.name, d.episode.number))} '
      '${_mark(d.id)}';

  /// A few characters that stay the same between runs.
  static String _mark(String id) {
    var hash = 0x811c9dc5;
    for (final b in utf8.encode(id)) {
      hash = ((hash ^ b) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(36);
  }

  Future<Directory> _dirOf(Download d) async {
    final known = d.folder;
    if (known != null) return Directory(known);
    final root = await _ready(location);
    final dir = Directory('${root.path}/${_pathOf(d)}');
    d.folder = dir.path;
    return dir;
  }

  @override
  Future<void> move(Download d) async {
    final from = Directory(d.folder!);
    if (!await from.exists()) return;
    final root = await _ready(location);
    final to = Directory('${root.path}/${_pathOf(d)}');
    if (to.path == from.path) return;
    await to.parent.create(recursive: true);
    if (await to.exists()) await to.delete(recursive: true);
    try {
      await from.rename(to.path);
    } on FileSystemException {
      // Another storage: copy, and only then delete.
      try {
        await _copy(from, to);
      } catch (_) {
        if (await to.exists()) await to.delete(recursive: true);
        rethrow;
      }
      await from.delete(recursive: true);
    }
    String moved(String path) => path.startsWith(from.path)
        ? to.path + path.substring(from.path.length)
        : path;
    List<SourceTrack> tracks(List<SourceTrack> t) => [
      for (final x in t) SourceTrack(url: moved(x.url), label: x.label),
    ];
    d
      ..folder = to.path
      ..video = d.video == null ? null : moved(d.video!)
      ..subtitles = tracks(d.subtitles)
      ..audios = tracks(d.audios);
    await _dropEmpty(from.parent);
  }

  static Future<void> _copy(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final e in from.list(followLinks: false)) {
      final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (e is Directory) {
        await _copy(e, Directory('${to.path}/$name'));
      } else if (e is File) {
        await e.copy('${to.path}/$name');
      }
    }
  }

  /// Removes a show's folder once nothing is in it.
  static Future<void> _dropEmpty(Directory dir) async {
    try {
      if (await dir.list().isEmpty) await dir.delete();
    } on FileSystemException {
      // Not there any more.
    }
  }

  @override
  Future<bool> exists(Download d) async {
    final video = d.video;
    if (video == null) return false;
    if (await File(video).exists()) return true;
    // Its storage is out of reach (SD card taken out, access withdrawn):
    // that doesn't mean the episode is gone.
    final folder = d.folder;
    return folder != null && !await Directory(folder).parent.parent.exists();
  }

  @override
  Future<void> prepare() => _call<void>('askNotifications');

  @override
  Future<void> delete(Download d) async {
    final folder = d.folder;
    if (folder == null) return;
    final dir = Directory(folder);
    if (await dir.exists()) await dir.delete(recursive: true);
    await _dropEmpty(dir.parent);
  }

  @override
  Future<bool> metered() async => await _call<bool>('metered') ?? false;

  @override
  Future<int?> freeSpace() async =>
      _call<int>('freeSpace', (await _ready(location)).path);

  @override
  Future<void> status(String? title, {String text = '', double progress = 0}) =>
      title == null
      ? _call('stop')
      : _call('status', {
          'title': title,
          'text': text,
          'progress': (progress * 100).round(),
        });

  /// Waits for the source to be ready (right after the app opened).
  Future<SourceInfo> _source(Download d) async {
    for (var i = 0; i < 60; i++) {
      final s = Engine.sources.value;
      final found = s.installed.where((x) => x.key == d.sourceKey).firstOrNull;
      if (found != null) return found;
      if (!s.loading) break;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    throw RepoError('${d.sourceName} isn\'t installed');
  }

  @override
  Future<void> run(Download d, DownloadJob job) async {
    try {
      await _run(d, job);
    } finally {
      // Also when stopped halfway: the pieces so far take space.
      final folder = d.folder;
      if (folder != null) d.bytes = pathSize(folder);
    }
  }

  Future<void> _run(Download d, DownloadJob job) async {
    final source = await _source(d);
    job.check();
    final videos = await Engine.videos(
      source,
      d.episode,
    ).timeout(const Duration(seconds: 60));
    job.check();
    if (videos.isEmpty) {
      throw RepoError('${source.name} has no video for this episode');
    }
    if (d.folder == null) await checkLocation(location);
    final ordered = downloadOrder(
      videos,
      quality: AppSettings.downloadQuality,
      audio: AppSettings.downloadAudio,
      lastServer: Playback.serverFor(source.key, AppSettings.quality),
    );
    // Continue on the server it was on, if that still exists.
    final before = ordered.where((v) => v.label == d.label).firstOrNull;
    final dir = await _dirOf(d);
    Object? failure;
    for (final v in {?before, ...ordered}.take(5)) {
      job.check();
      if (d.label != v.label) {
        // Another server's files don't fit together with these.
        if (await dir.exists()) await dir.delete(recursive: true);
        d
          ..label = v.label
          ..progress = 0;
      }
      await dir.create(recursive: true);
      try {
        final file = await _get(v, dir, job);
        job.check();
        d
          ..subtitles = await _tracks(v.subtitles, dir, 'sub', v.headers, job)
          // Left out when the stream already has them inside.
          ..audios = file.path.endsWith('.m3u8')
              ? const []
              : await _tracks(v.audios, dir, 'audio', v.headers, job)
          ..bytes = pathSize(dir.path)
          ..video = file.path;
        return;
      } catch (e) {
        if (job.stopped) throw const DownloadStopped();
        debugPrint('Downloader: ${v.label} failed ($e)');
        failure = e;
      }
    }
    throw failure!;
  }

  Future<File> _get(SourceVideo v, Directory dir, DownloadJob job) async {
    final cancel = DownloadCancel();
    job.onStop = cancel.cancel;
    final looksHls = v.url.toLowerCase().contains('m3u8');
    if (looksHls || await probeHls(v.url, headers: v.headers)) {
      job.check();
      await downloadHls(
        url: v.url,
        output: File('${dir.path}/video.mp4'),
        // Without it the pieces are kept with a playlist, which mpv plays.
        ffmpeg: null,
        ffmpegCancel: FfmpegCancel(),
        cancel: cancel,
        headers: v.headers,
        height: wantedQuality(AppSettings.downloadQuality),
        audioUrls: [for (final a in v.audios) a.url],
        audioLabels: [for (final a in v.audios) a.label],
        onProgress: (done, total) => job.report(total == 0 ? 0 : done / total),
        onFinishing: () {},
      );
      await _undisguise(Directory('${dir.path}/video'), job);
      return File('${dir.path}/video/index.m3u8');
    }
    if (await probeDash(v.url, headers: v.headers)) {
      throw const RepoError('This server\'s format can\'t be downloaded yet');
    }
    job.check();
    final file = File('${dir.path}/video.${extensionOf(v.url)}');
    if (!await file.exists()) {
      await fetchWithRetry(
        () => fetchFile(
          url: v.url,
          target: file,
          cancel: cancel,
          headers: v.headers,
          connections: 3,
          onProgress: (got, total) =>
              job.report(total <= 0 ? 0 : got / total, got),
        ),
        cancel: cancel,
      );
    }
    await _checkVideo(file);
    return file;
  }

  /// Cuts the picture off stream pieces that pretend to be one. Online the
  /// player skips it; from a file it may not.
  Future<void> _undisguise(Directory dir, DownloadJob job) async {
    var first = true;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (!name.startsWith('seg')) continue;
      job.check();
      final open = await e.open();
      final int cut;
      try {
        cut = disguiseLength(await open.read(128 * 1024));
      } finally {
        await open.close();
      }
      if (cut == 0) continue;
      if (first) debugPrint('Downloader: pieces are disguised ($cut bytes)');
      first = false;
      // Aside first, so stopping in the middle leaves a whole piece.
      final temp = File('${e.path}.cut');
      final sink = temp.openWrite();
      await sink.addStream(e.openRead(cut));
      await sink.close();
      await temp.rename(e.path);
    }
  }

  /// Some servers answer with an error page and call it a success.
  Future<void> _checkVideo(File file) async {
    final head = <int>[];
    await for (final c in file.openRead(0, 64)) {
      head.addAll(c);
    }
    final text = utf8.decode(head, allowMalformed: true).trimLeft();
    if (head.length < 64 || text.startsWith('<') || text.startsWith('{')) {
      await file.delete();
      throw const RepoError('The server sent something that isn\'t a video');
    }
  }

  /// Subtitle or audio files. One that fails is left out.
  Future<List<SourceTrack>> _tracks(
    List<SourceTrack> tracks,
    Directory dir,
    String kind,
    Map<String, String> headers,
    DownloadJob job,
  ) async {
    final kept = <SourceTrack>[];
    for (final (i, t) in tracks.take(40).indexed) {
      job.check();
      final cancel = DownloadCancel();
      job.onStop = cancel.cancel;
      final ext = extensionOf(t.url, fallback: kind == 'sub' ? 'vtt' : 'm4a');
      final file = File('${dir.path}/$kind$i.$ext');
      try {
        if (!await file.exists()) {
          await fetchFile(
            url: t.url,
            target: file,
            cancel: cancel,
            headers: headers,
            onProgress: (_, _) {},
          ).timeout(const Duration(minutes: 5));
        }
        kept.add(SourceTrack(url: file.path, label: t.label));
      } catch (e) {
        if (job.stopped) throw const DownloadStopped();
        debugPrint('Downloader: ${t.label} $kind failed ($e)');
      }
    }
    return kept;
  }
}
