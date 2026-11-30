import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/repo_info.dart';
import 'anime.dart';
import 'library.dart';
import 'playback.dart';

enum DownloadState { queued, running, paused, failed, done }

/// One episode being downloaded, or kept on this phone.
class Download {
  Download({
    required this.anime,
    required this.sourceKey,
    required this.sourceName,
    required this.episode,
    required this.at,
    this.state = DownloadState.queued,
    this.progress = 0,
    this.bytes = 0,
    this.problem,
    this.label,
    this.folder,
    this.video,
    this.subtitles = const [],
    this.audios = const [],
  });

  final Anime anime;
  final String sourceKey;
  final String sourceName;
  final SourceEpisode episode;

  /// When it was added; the queue runs in this order.
  final DateTime at;

  DownloadState state;

  /// 0 to 1.
  double progress;

  /// Space it takes.
  int bytes;

  /// Why it failed.
  String? problem;

  /// The server it comes from.
  String? label;

  /// Where its files are, once it has any.
  String? folder;

  /// The file to play, once done.
  String? video;
  List<SourceTrack> subtitles;
  List<SourceTrack> audios;

  String get showKey => Library.keyOf(anime);
  String get id => Playback.episodeKey(showKey, episode);
  bool get done => state == DownloadState.done && video != null;

  /// Enough of the source to open the player when it's no longer installed.
  SourceInfo get source => SourceInfo(
    key: sourceKey,
    name: sourceName,
    lang: 'all',
    version: '',
    kind: '',
    repoUrl: '',
    installed: true,
  );

  SourceVideo get asVideo => SourceVideo(
    url: video!,
    label: 'Downloaded',
    subtitles: subtitles,
    audios: audios,
  );

  static List<Map<String, String>> _tracks(List<SourceTrack> t) => [
    for (final x in t) {'url': x.url, 'label': x.label},
  ];

  static List<SourceTrack> _readTracks(Object? j) => [
    for (final x in (j as List?) ?? const [])
      SourceTrack(url: '${x['url']}', label: '${x['label']}'),
  ];

  Map<String, dynamic> toJson() => {
    'source': sourceKey,
    'sourceName': sourceName,
    'url': episode.url,
    'name': episode.name,
    'number': episode.number,
    'thumb': episode.thumbnail,
    'at': at.millisecondsSinceEpoch,
    'state': state.name,
    'progress': progress,
    'bytes': bytes,
    'problem': problem,
    'label': label,
    'folder': folder,
    'video': video,
    'subtitles': _tracks(subtitles),
    'audios': _tracks(audios),
  };

  static Download fromJson(Map<String, dynamic> j, Anime anime) => Download(
    anime: anime,
    sourceKey: j['source'] as String,
    sourceName: j['sourceName'] as String,
    episode: SourceEpisode(
      url: j['url'] as String,
      name: j['name'] as String,
      number: (j['number'] as num?)?.toDouble(),
      thumbnail: j['thumb'] as String?,
    ),
    at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
    state: DownloadState.values.byName(j['state'] as String),
    progress: (j['progress'] as num).toDouble(),
    bytes: j['bytes'] as int,
    problem: j['problem'] as String?,
    label: j['label'] as String?,
    folder: j['folder'] as String?,
    video: j['video'] as String?,
    subtitles: _readTracks(j['subtitles']),
    audios: _readTracks(j['audios']),
  );
}

/// Thrown by a runner whose job was stopped.
class DownloadStopped implements Exception {
  const DownloadStopped();
}

/// A running download: how the queue stops it and hears from it.
class DownloadJob {
  DownloadJob(this._onReport);

  final void Function(double progress, int? bytes) _onReport;
  bool stopped = false;

  /// Set by the runner: ends its requests.
  void Function()? onStop;

  void stop() {
    if (stopped) return;
    stopped = true;
    onStop?.call();
  }

  void check() {
    if (stopped) throw const DownloadStopped();
  }

  void report(double progress, [int? bytes]) {
    if (!stopped) _onReport(progress, bytes);
  }
}

/// What the queue needs from the phone.
abstract class DownloadRunner {
  /// Downloads everything and fills in the video, tracks and size. Continues
  /// where an earlier run of the same download stopped.
  Future<void> run(Download d, DownloadJob job);

  /// Called when downloads are added (asks to show a notification).
  Future<void> prepare();

  /// The folder you chose; null for the app's own.
  String? location;

  /// Whether downloads can be kept in a folder; says why not.
  Future<void> checkLocation(String? location);

  /// Puts its files in the current location.
  Future<void> move(Download d);

  /// Removes its files.
  Future<void> delete(Download d);

  /// On mobile data (or another connection that costs per megabyte).
  Future<bool> metered();

  /// Whether the file is still there.
  Future<bool> exists(Download d);

  /// Free space on the phone, or null when unknown.
  Future<int?> freeSpace();

  /// Shows what's going on while the app is in the background; null ends it.
  Future<void> status(String? title, {String text = '', double progress = 0});
}

/// The download queue and the episodes kept on this phone. One episode
/// downloads at a time.
class Downloads extends ChangeNotifier {
  Downloads(this._runner, {this.recheck = const Duration(seconds: 20)});

  static late Downloads instance;

  final DownloadRunner _runner;

  /// How often to look whether Wi-Fi is there.
  final Duration recheck;

  static const _key = 'downloads';
  static const _wifiKey = 'downloads_wifi_only';
  static const _locationKey = 'downloads_location';

  late SharedPreferences _prefs;
  final _items = <String, Download>{};

  Download? _active;
  DownloadJob? _job;
  bool _pumping = false;

  /// How many are left to move to another folder; null when not moving.
  final moving = ValueNotifier<int?>(null);
  Timer? _timer;
  DateTime _notified = DateTime(0);

  /// Moves when downloads are added, finished or removed, not on progress.
  final revision = ValueNotifier(0);

  /// Something is queued, but there's no Wi-Fi.
  bool waitingForWifi = false;

  /// Newest show activity first is up to the screens; this is queue order.
  List<Download> get items =>
      _items.values.toList()..sort((a, b) => a.at.compareTo(b.at));

  List<Download> get finished => items.where((d) => d.done).toList();

  List<Download> get unfinished => items.where((d) => !d.done).toList();

  int get totalBytes => _items.values.fold(0, (sum, d) => sum + d.bytes);

  bool get wifiOnly => _prefs.getBool(_wifiKey) ?? true;
  set wifiOnly(bool v) {
    _prefs.setBool(_wifiKey, v);
    notifyListeners();
    unawaited(_pump());
  }

  /// The folder you chose; null for the app's own.
  String? get location => _runner.location;

  /// Keeps new downloads in another folder, and with [move] also the ones
  /// already here. Throws when the folder can't be used; nothing changes then.
  Future<void> setLocation(String? folder, {required bool move}) async {
    await _runner.checkLocation(folder);
    final active = _active;
    // Starts again afterwards.
    if (active != null) {
      if (active.state == DownloadState.running) {
        active.state = DownloadState.queued;
      }
      moving.value = 0;
      _job?.stop();
      await _idle(active);
    }
    moving.value = move ? _items.length : 0;
    _runner.location = folder;
    if (folder == null) {
      _prefs.remove(_locationKey);
    } else {
      _prefs.setString(_locationKey, folder);
    }
    Object? failure;
    if (move) {
      for (final d in items) {
        try {
          if (d.folder != null) await _runner.move(d);
        } catch (e) {
          // It stays, and keeps working, where it was.
          debugPrint('Downloads: could not move ${d.id} ($e)');
          failure = e;
        }
        _save();
        moving.value = (moving.value ?? 1) - 1;
      }
    }
    moving.value = null;
    _changed();
    if (failure != null) throw failure;
  }

  Download? of(String showKey, SourceEpisode e) =>
      _items[Playback.episodeKey(showKey, e)];

  Set<String> get showsOnPhone => {
    for (final d in _items.values)
      if (d.done) d.showKey,
  };

  /// A show's downloaded episodes, in order.
  List<Download> ofShow(String showKey) =>
      finished.where((d) => d.showKey == showKey).toList()..sort(_byNumber);

  static int _byNumber(Download a, Download b) {
    final x = a.episode.number, y = b.episode.number;
    if (x != null && y != null && x != y) return x.compareTo(y);
    return a.at.compareTo(b.at);
  }

  Future<int?> freeSpace() => _runner.freeSpace();

  /// Call once at startup. Never throws. What was running goes back in the
  /// queue.
  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _runner.location = _prefs.getString(_locationKey);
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
        try {
          final show = shows['${j['show']}']!;
          final d = Download.fromJson((j as Map).cast<String, dynamic>(), show);
          if (d.state == DownloadState.running) d.state = DownloadState.queued;
          _items[d.id] = d;
        } catch (e) {
          debugPrint('Downloads: skipped one ($e)');
        }
      }
    } catch (e) {
      debugPrint('Downloads: could not read the list ($e)');
    }
  }

  /// Continues the queue, and drops episodes whose file is gone.
  Future<void> start() async {
    for (final d in finished) {
      if (!await _runner.exists(d)) _items.remove(d.id);
    }
    _save();
    revision.value++;
    notifyListeners();
    unawaited(_pump());
  }

  /// Adds episodes; ones already there are left alone (failed or paused ones
  /// try again). Returns how many were added.
  int add(Anime anime, SourceInfo source, Iterable<SourceEpisode> episodes) {
    var n = 0;
    var now = DateTime.now();
    for (final e in episodes) {
      final have = of(Library.keyOf(anime), e);
      if (have != null) {
        if (have.state == DownloadState.failed ||
            have.state == DownloadState.paused) {
          have
            ..state = DownloadState.queued
            ..problem = null;
          n++;
        }
        continue;
      }
      // Distinct times, so the queue keeps this order.
      now = now.add(const Duration(milliseconds: 1));
      final d = Download(
        anime: anime,
        sourceKey: source.key,
        sourceName: source.name,
        episode: e,
        at: now,
      );
      _items[d.id] = d;
      n++;
    }
    if (n > 0) {
      unawaited(_runner.prepare());
      _changed();
    }
    return n;
  }

  void pause(Download d) {
    if (d.done) return;
    d.state = DownloadState.paused;
    if (d == _active) _job?.stop();
    _changed();
  }

  void resume(Download d) {
    // One that's still stopping goes back in line.
    if (d.done || d.state == DownloadState.running) return;
    d
      ..state = DownloadState.queued
      ..problem = null;
    _changed();
  }

  void pauseAll() {
    for (final d in unfinished) {
      if (d.state == DownloadState.queued || d.state == DownloadState.running) {
        d.state = DownloadState.paused;
      }
    }
    _job?.stop();
    _changed();
  }

  void resumeAll() {
    for (final d in unfinished) {
      if (d.state != DownloadState.running) {
        d
          ..state = DownloadState.queued
          ..problem = null;
      }
    }
    _changed();
  }

  /// Removes downloads and their files.
  Future<void> remove(Iterable<Download> gone) async {
    final list = gone.toList();
    for (final d in list) {
      _items.remove(d.id);
      if (d == _active) _job?.stop();
    }
    _changed();
    for (final d in list) {
      try {
        await _idle(d);
        // It may have been added again meanwhile.
        if (!_items.containsKey(d.id)) await _runner.delete(d);
      } catch (e) {
        debugPrint('Downloads: could not delete files ($e)');
      }
    }
  }

  /// Until [d] is no longer being written.
  Future<void> _idle(Download d) async {
    while (_active == d) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  void _changed() {
    _save();
    revision.value++;
    notifyListeners();
    unawaited(_pump());
  }

  Future<void> _pump() async {
    if (_pumping || moving.value != null) return;
    _pumping = true;
    try {
      while (moving.value == null) {
        final next = items
            .where((d) => d.state == DownloadState.queued)
            .firstOrNull;
        if (next == null) {
          _wait(false);
          break;
        }
        if (wifiOnly && await _runner.metered()) {
          _wait(true);
          break;
        }
        _wait(false);
        if (next.state != DownloadState.queued) continue;
        await _runOne(next);
      }
    } finally {
      _pumping = false;
      await _runner.status(null);
    }
  }

  /// Looks again for Wi-Fi in a while.
  void _wait(bool waiting) {
    _timer?.cancel();
    if (waiting) _timer = Timer(recheck, _pump);
    if (waitingForWifi == waiting) return;
    waitingForWifi = waiting;
    notifyListeners();
  }

  Future<void> _runOne(Download d) async {
    final job = DownloadJob((p, bytes) {
      d.progress = p.clamp(0.0, 1.0);
      if (bytes != null) d.bytes = bytes;
      final now = DateTime.now();
      if (now.difference(_notified) < const Duration(milliseconds: 500)) return;
      _notified = now;
      notifyListeners();
      unawaited(_tell(d));
    });
    _active = d;
    _job = job;
    d
      ..state = DownloadState.running
      ..problem = null;
    _save();
    notifyListeners();
    unawaited(_tell(d));

    // Wi-Fi can go away in the middle.
    final watch = Timer.periodic(recheck, (_) async {
      if (wifiOnly && await _runner.metered() && _active == d) {
        if (d.state == DownloadState.running) d.state = DownloadState.queued;
        job.stop();
      }
    });
    try {
      await _runner.run(d, job);
      if (job.stopped) throw const DownloadStopped();
      d
        ..state = DownloadState.done
        ..progress = 1;
    } catch (e) {
      // When stopped, whoever stopped it has set the state.
      if (!job.stopped) {
        debugPrint('Downloads: ${d.id} failed ($e)');
        d
          ..state = DownloadState.failed
          ..problem = sourceProblem(e);
      }
    } finally {
      watch.cancel();
      _active = null;
      _job = null;
    }
    // A pause that was undone before the job ended.
    if (d.state == DownloadState.running) d.state = DownloadState.queued;
    _save();
    revision.value++;
    notifyListeners();
  }

  Future<void> _tell(Download d) {
    final left = items.where((x) => x.state == DownloadState.queued).length;
    final percent = (d.progress * 100).round();
    return _runner.status(
      '${d.anime.title} · ${d.episode.number == null ? d.episode.name : 'Episode ${_number(d.episode.number!)}'}',
      text: left == 0 ? '$percent%' : '$percent% · $left more',
      progress: d.progress,
    );
  }

  static String _number(double n) =>
      n == n.roundToDouble() ? '${n.toInt()}' : '$n';

  void _save() => _prefs.setString(
    _key,
    jsonEncode({
      'shows': {for (final d in _items.values) d.showKey: d.anime.toJson()},
      'items': [
        for (final d in _items.values) {'show': d.showKey, ...d.toJson()},
      ],
    }),
  );
}

/// Servers in the order to try for a download: the sub or dub you prefer
/// first, then the closest to the wanted quality.
List<SourceVideo> downloadOrder(
  List<SourceVideo> videos, {
  required String quality,
  required String audio,
  String? lastServer,
}) {
  bool fits(SourceVideo v) {
    final l = v.label.toLowerCase();
    return switch (audio) {
      'Sub' => !RegExp(r'\bdub').hasMatch(l),
      'Dub' => RegExp(r'\bdub').hasMatch(l),
      _ => true,
    };
  }

  final liked = videos.where(fits).toList();
  final rest = videos.where((v) => !fits(v)).toList();
  List<SourceVideo> sorted(List<SourceVideo> l) {
    if (l.isEmpty) return l;
    final first = pickVideo(l, quality: quality, lastServer: lastServer);
    return [first, ...l.where((v) => v != first)];
  }

  return [...sorted(liked), ...sorted(rest)];
}

/// Where the video starts in a stream piece that some servers disguise as a
/// picture (a small PNG, JPEG or GIF goes first). 0 when it isn't disguised.
int disguiseLength(List<int> head) {
  bool starts(List<int> sig) {
    if (head.length < sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (head[i] != sig[i]) return false;
    }
    return true;
  }

  final picture =
      starts(const [0x89, 0x50, 0x4e, 0x47]) ||
      starts(const [0xff, 0xd8, 0xff]) ||
      starts(const [0x47, 0x49, 0x46, 0x38]) ||
      starts(const [0x42, 0x4d]);
  if (!picture) return 0;
  // MPEG-TS has 0x47 every 188 bytes.
  for (var i = 1; i + 188 * 4 < head.length; i++) {
    var ok = true;
    for (var k = 0; k <= 4 && ok; k++) {
      ok = head[i + 188 * k] == 0x47;
    }
    if (ok) return i;
  }
  return 0;
}

/// "1.4 GB", "320 MB".
String sizeLabel(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).round()} MB';
  return '${(bytes / 1024).ceil()} KB';
}
