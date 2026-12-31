import 'dart:async';
import 'dart:io';

import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/downloads.dart';
import 'package:anime_app/data/episode_lists.dart';
import 'package:anime_app/data/history.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/playback.dart';
import 'package:anime_app/data/ready_at_launch.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/data/video_cache.dart';
import 'package:anime_app/engine/downloader_stub.dart';
import 'package:anime_app/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Anime show(int id, {bool manga = false}) => Anime(
  id: id,
  title: 'Show $id',
  color: const Color(0xFF336699),
  episodes: 12,
  genres: const [],
  description: '',
  manga: manga,
);

SourceInfo src(String id) => SourceInfo(
  key: 'mangayomi:$id',
  name: id,
  lang: 'en',
  version: '1',
  kind: 'Mangayomi',
  repoUrl: '',
  installed: true,
);

SourceEpisode ep(int show, int n) =>
    SourceEpisode(url: '$show/$n', name: 'Episode $n', number: n.toDouble());

/// Downloads that stay as they are.
class Busy extends Downloads {
  Busy(this.list, {bool wifi = true}) : super(PhoneDownloader()) {
    waitingForWifi = !wifi;
  }

  final List<Download> list;

  @override
  List<Download> get unfinished => [
    for (final d in list)
      if (!d.done) d,
  ];

  @override
  Download? of(String showKey, SourceEpisode e) => list
      .where((d) => d.showKey == showKey && d.episode.number == e.number)
      .firstOrNull;
}

Download download(int id, int n, DownloadState state) => Download(
  anime: show(id),
  sourceKey: 'mangayomi:one',
  sourceName: 'one',
  episode: ep(id, n),
  at: DateTime(2026),
  state: state,
  video: state == DownloadState.done ? '/phone/x.mkv' : null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late List<String> asked;
  late ReadyAtLaunch ready;
  const minutes = Duration(minutes: 1);
  final online = Future.value(true);
  final gone = Future<void>.value();

  /// A show you're in the middle of, with its list saved.
  Future<void> watching(int id, int episode, {bool list = true}) async {
    History.instance.record(
      show(id),
      ep(id, episode),
      minutes * 5,
      minutes * 24,
      now: DateTime(2026, 12, 1).add(minutes * id),
    );
    final link = SourceLink(
      sourceKey: 'mangayomi:one',
      show: SourceShow(title: 'Show $id', url: 's$id'),
    );
    SourceLinks.save('$id', link);
    if (list) {
      await EpisodeLists.save(link, [for (var n = 1; n <= 6; n++) ep(id, n)]);
    }
  }

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('ready_at_launch');
    EpisodeLists.folder = folder;
    SharedPreferences.setMockInitialValues({});
    await AppSettings.load();
    AppSettings.manga.value = false;
    await Library.instance.load();
    await SourceLinks.load();
    await Playback.load();
    await History.instance.load();
    Downloads.instance = Busy([]);
    Engine.sources.value = SourcesState(installed: [src('one')]);
    asked = [];
    VideoCache.instance = VideoCache((_, e) async {
      asked.add(e.url);
      return [const SourceVideo(url: 'https://v/x', label: 'A')];
    });
    ready = ReadyAtLaunch();
  });

  tearDown(() async {
    EpisodeLists.folder = null;
    await folder.delete(recursive: true);
  });

  test('the first show\'s episode only, once', () async {
    await watching(1, 2);
    await watching(2, 4); // the newest
    await ready.start(home: online, opening: gone);
    expect(asked, ['2/4']);
    expect(VideoCache.instance.kept(src('one'), ep(2, 4)), isNotNull);
    await ready.start(home: online, opening: gone);
    expect(asked, hasLength(1));
  });

  test('not before Home has loaded and the opening is gone', () async {
    await watching(1, 2);
    final home = Completer<bool>(), opening = Completer<void>();
    final done = ready.start(home: home.future, opening: opening.future);
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 30));
    await settle();
    expect(asked, isEmpty);
    home.complete(true);
    await settle();
    expect(asked, isEmpty);
    opening.complete();
    await done;
    expect(asked, ['1/2']);
  });

  test('waits for its source to start, unless you open something', () async {
    await watching(1, 2);
    Engine.sources.value = const SourcesState(loading: true);
    final done = ready.start(home: online, opening: gone);
    final other = ReadyAtLaunch();
    final left = other.start(home: online, opening: gone);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(asked, isEmpty);
    other.leaveIt();
    Engine.sources.value = SourcesState(installed: [src('one')], loading: true);
    await done;
    await left;
    expect(asked, ['1/2']);
  });

  group('does nothing', () {
    Future<void> nothing({bool home = true}) async {
      await ready.start(home: Future.value(home), opening: gone);
      expect(asked, isEmpty);
    }

    test('with nothing to continue', nothing);

    test('offline', () async {
      await watching(1, 2);
      await nothing(home: false);
    });

    test('when you already opened a show or a video', () async {
      await watching(1, 2);
      ready.leaveIt();
      await nothing();
    });

    test('for a downloaded episode', () async {
      await watching(1, 2);
      Downloads.instance = Busy([download(1, 2, DownloadState.done)]);
      await nothing();
    });

    test('while something downloads', () async {
      await watching(1, 2);
      Downloads.instance = Busy([download(3, 1, DownloadState.running)]);
      await nothing();
    });

    test('without a saved list, or without that episode in it', () async {
      await watching(1, 2, list: false);
      await nothing();
      await watching(2, 9);
      ready = ReadyAtLaunch();
      await nothing();
    });

    test('when the source is gone', () async {
      await watching(1, 2);
      Engine.sources.value = SourcesState(installed: [src('two')]);
      await nothing();
    });

    test('while Home shows manga', () async {
      await watching(1, 2);
      AppSettings.manga.value = true;
      await nothing();
    });

    test('for a source with its own server, also after a restart', () async {
      await watching(1, 2);
      Playback.noteOwnServer('mangayomi:one', true);
      await Playback.load();
      await nothing();
    });
  });

  test('downloads waiting for Wi-Fi don\'t count', () async {
    await watching(1, 2);
    Downloads.instance = Busy([
      download(3, 1, DownloadState.queued),
    ], wifi: false);
    await ready.start(home: online, opening: gone);
    expect(asked, ['1/2']);
  });

  test('a failure stays quiet', () async {
    await watching(1, 2);
    VideoCache.instance = VideoCache((_, _) async => throw 'down');
    await ready.start(home: online, opening: gone);
  });

  test('a source\'s own server is learned, and unlearned', () async {
    var url = 'http://localhost:9/x';
    final c = VideoCache((_, e) async {
      asked.add(e.url);
      return [SourceVideo(url: url, label: 'A')];
    });
    final s = src('one');
    await c.prepare(s, ep(1, 1));
    await c.prepare(s, ep(1, 2));
    expect(asked, ['1/1'], reason: 'asking again would be wasted');
    // Playing always asks.
    url = 'https://v/x';
    await c.get(s, ep(1, 2));
    await c.prepare(s, ep(1, 3));
    expect(asked, ['1/1', '1/2', '1/3']);
  });
}
