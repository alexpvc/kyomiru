import 'dart:async';

import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/anilist_account.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/downloads.dart';
import 'package:anime_app/data/history.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/playback.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/engine/repo_info.dart';
import 'package:anime_app/screens/detail_screen.dart';
import 'package:anime_app/screens/downloads_screen.dart';
import 'package:anime_app/screens/library_screen.dart';
import 'package:anime_app/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Anime show({int id = 1, String title = 'Show'}) => Anime(
  id: id,
  title: title,
  color: const Color(0xFF336699),
  episodes: 12,
  genres: const [],
  description: '',
);

SourceEpisode ep(int n) =>
    SourceEpisode(url: 'u$n', name: 'Episode $n', number: n.toDouble());

const source = SourceInfo(
  key: 'mangayomi:1',
  name: 'Source',
  lang: 'en',
  version: '1',
  kind: 'Mangayomi',
  repoUrl: '',
  installed: true,
);

/// A phone that downloads when told to.
class FakePhone implements DownloadRunner {
  final started = <double>[];
  final deleted = <double>[];
  final gone = <double>{};
  bool mobile = false;
  String? shown;
  int prepared = 0;
  final _jobs = <double, Completer<void>>{};

  void finish(int n) => _jobs.remove(n.toDouble())!.complete();
  void fail(int n, Object e) => _jobs.remove(n.toDouble())!.completeError(e);

  @override
  Future<void> run(Download d, DownloadJob job) async {
    final n = d.episode.number!;
    started.add(n);
    final c = _jobs[n] = Completer<void>();
    job.onStop = () {
      if (_jobs.remove(n) != null) c.completeError(const DownloadStopped());
    };
    job.report(0.5, 100);
    await c.future;
    d
      ..folder ??= location ?? '/d'
      ..video = '/d/$n.mp4'
      ..bytes = 200;
  }

  @override
  String? location;
  final moved = <double>[];
  Object? bad;
  bool stuck = false;
  @override
  Future<void> checkLocation(String? location) async {
    if (bad != null) throw bad!;
  }

  @override
  Future<void> move(Download d) async {
    if (stuck) throw 'full';
    moved.add(d.episode.number!);
    d.folder = location;
  }

  @override
  Future<void> prepare() async => prepared++;
  @override
  Future<void> delete(Download d) async => deleted.add(d.episode.number!);
  @override
  Future<bool> metered() async => mobile;
  @override
  Future<bool> exists(Download d) async => !gone.contains(d.episode.number);
  @override
  Future<int?> freeSpace() async => 1 << 30;
  @override
  Future<void> status(
    String? title, {
    String text = '',
    double progress = 0,
  }) async => shown = title;
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

Future<(Downloads, FakePhone)> queue() async {
  SharedPreferences.setMockInitialValues({});
  await AppSettings.load();
  await Library.instance.load();
  await SourceLinks.load();
  await Playback.load();
  await History.instance.load();
  final phone = FakePhone();
  final q = Downloads(phone, recheck: const Duration(milliseconds: 20));
  await q.load();
  Downloads.instance = q;
  return (q, phone);
}

Widget app(Widget home) => MaterialApp(
  theme: AppTheme.build(const Color(0xFFF2A541), Brightness.dark),
  home: home,
);

/// For screens with a spinner that never ends.
Future<void> calm(WidgetTester t) async {
  for (var i = 0; i < 16; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void size(WidgetTester t, Size s) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = s;
  addTearDown(t.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('download queue', () {
    test('one at a time, in order, and not twice', () async {
      final (q, p) = await queue();
      expect(q.add(show(), source, [ep(1), ep(2)]), 2);
      expect(q.add(show(), source, [ep(2), ep(3)]), 1);
      await settle();
      expect(p.started, [1]);
      expect(p.shown, 'Show · Episode 1');
      p.finish(1);
      await settle();
      expect(p.started, [1, 2]);
      p.finish(2);
      await settle();
      p.finish(3);
      await settle();
      expect(q.finished.length, 3);
      expect(q.totalBytes, 600);
      expect(p.shown, isNull);
      expect(q.ofShow('1').map((d) => d.episode.number), [1, 2, 3]);
      expect(q.showsOnPhone, {'1'});
    });

    test('a failure doesn\'t stop the rest, and can be tried again', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1), ep(2)]);
      await settle();
      p.fail(1, TimeoutException(''));
      await settle();
      final one = q.of('1', ep(1))!;
      expect(one.state, DownloadState.failed);
      expect(one.problem, 'Took too long to answer');
      expect(p.started, [1, 2]);
      p.finish(2);
      await settle();
      q.resume(one);
      await settle();
      expect(p.started, [1, 2, 1]);
      p.finish(1);
      await settle();
      expect(one.done, isTrue);
    });

    test('pause, continue', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1), ep(2)]);
      await settle();
      final one = q.of('1', ep(1))!;
      q.pause(one);
      await settle();
      expect(one.state, DownloadState.paused);
      expect(p.started, [1, 2]);
      q.resume(one);
      await settle();
      expect(p.started, [1, 2]); // waits its turn
      p.finish(2);
      await settle();
      expect(p.started, [1, 2, 1]);
      q.pauseAll();
      await settle();
      expect(q.unfinished.single.state, DownloadState.paused);
      q.resumeAll();
      await settle();
      expect(p.started, [1, 2, 1, 1]);
    });

    test('pausing and continuing at once keeps it going', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1)]);
      await settle();
      final one = q.of('1', ep(1))!;
      q.pause(one);
      q.resume(one);
      await settle();
      expect(one.state, DownloadState.running);
      p.finish(1);
      await settle();
      expect(one.done, isTrue);
    });

    test('waits for Wi-Fi, also when it goes away in the middle', () async {
      final (q, p) = await queue();
      p.mobile = true;
      q.add(show(), source, [ep(1)]);
      await settle();
      expect(p.started, isEmpty);
      expect(q.waitingForWifi, isTrue);
      p.mobile = false;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(p.started, [1]);
      expect(q.waitingForWifi, isFalse);
      p.mobile = true;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final one = q.of('1', ep(1))!;
      expect(one.state, DownloadState.queued);
      expect(q.waitingForWifi, isTrue);
      // Allowed on mobile data after all.
      q.wifiOnly = false;
      await settle();
      expect(one.state, DownloadState.running);
      p.finish(1);
      await settle();
      expect(one.done, isTrue);
    });

    test('removing a running one stops it and deletes its files', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1), ep(2)]);
      await settle();
      await q.remove([q.of('1', ep(1))!]);
      expect(p.deleted, [1]);
      expect(q.of('1', ep(1)), isNull);
      await settle();
      expect(p.started, [1, 2]);
      await q.remove(q.items);
      expect(q.items, isEmpty);
      expect(p.deleted, [1, 2]);
    });

    test('survives a restart', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1), ep(2), ep(3)]);
      await settle();
      p.finish(1);
      await settle();
      q.pause(q.of('1', ep(3))!);

      final phone = FakePhone();
      final again = Downloads(phone);
      await again.load();
      expect(again.of('1', ep(1))!.done, isTrue);
      expect(again.of('1', ep(1))!.video, '/d/1.0.mp4');
      expect(again.of('1', ep(2))!.state, DownloadState.queued);
      expect(again.of('1', ep(3))!.state, DownloadState.paused);
      await again.start();
      await settle();
      expect(phone.started, [2]);
    });

    test('forgets episodes whose file is gone', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1)]);
      await settle();
      p.finish(1);
      await settle();
      p.gone.add(1);
      await q.start();
      expect(q.items, isEmpty);
    });

    test('another folder, moving what is there', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1), ep(2)]);
      await settle();
      p.finish(1);
      await settle();
      // Episode 2 is running; it stops, and starts again afterwards.
      await q.setLocation('/sd', move: true);
      expect(p.moved, [1]);
      expect(q.location, '/sd');
      expect(q.of('1', ep(1))!.folder, '/sd');
      await settle();
      expect(p.started, [1, 2, 2]);
      p.finish(2);
      await settle();
      expect(q.of('1', ep(2))!.folder, '/sd');
      expect(q.moving.value, isNull);

      final again = Downloads(FakePhone());
      await again.load();
      expect(again.location, '/sd');
      expect(again.of('1', ep(1))!.folder, '/sd');

      // Back to the app's folder, leaving them.
      await q.setLocation(null, move: false);
      expect(p.moved, [1]);
      expect(q.location, isNull);
      expect(q.of('1', ep(1))!.folder, '/sd');
    });

    test('a folder that can\'t be used changes nothing', () async {
      final (q, p) = await queue();
      p.bad = const RepoError('no');
      await expectLater(
        q.setLocation('/sd', move: true),
        throwsA(isA<RepoError>()),
      );
      expect(q.location, isNull);
      expect(q.moving.value, isNull);
    });

    test('one that can\'t be moved keeps working where it is', () async {
      final (q, p) = await queue();
      q.add(show(), source, [ep(1)]);
      await settle();
      p.finish(1);
      await settle();
      p.stuck = true;
      await expectLater(q.setLocation('/sd', move: true), throwsA('full'));
      expect(q.of('1', ep(1))!.folder, '/d');
      expect(q.of('1', ep(1))!.done, isTrue);
      expect(q.moving.value, isNull);
      q.add(show(), source, [ep(2)]);
      await settle();
      expect(p.started, [1, 2]);
    });

    test('damaged list', () async {
      SharedPreferences.setMockInitialValues({'downloads': '{"shows"'});
      final q = Downloads(FakePhone());
      await q.load();
      expect(q.items, isEmpty);
    });
  });

  test('which server to download from', () {
    SourceVideo v(String l) => SourceVideo(url: l, label: l);
    final all = [v('A Sub 1080p'), v('B Dub 1080p'), v('C Dub 720p'), v('D')];
    List<String> order(String q, String audio, [String? last]) => [
      for (final x in downloadOrder(
        all,
        quality: q,
        audio: audio,
        lastServer: last,
      ))
        x.label,
    ];
    expect(order('Best', 'Any').first, 'A Sub 1080p');
    expect(order('720p', 'Dub').first, 'C Dub 720p');
    expect(order('1080p', 'Dub').first, 'B Dub 1080p');
    expect(order('720p', 'Sub').first, 'A Sub 1080p');
    expect(order('Best', 'Any', 'D').first, 'D');
    // The preferred kind goes before a remembered server of the other kind.
    expect(order('Best', 'Dub', 'A Sub 1080p').first, 'B Dub 1080p');
    expect(order('Best', 'Dub').length, 4);
  });

  test('pieces disguised as pictures', () {
    final ts = [
      for (var i = 0; i < 12; i++) ...[0x47, ...List.filled(187, i)],
    ];
    const png = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x47, 1, 2, 3, 4, 5, 6];
    expect(disguiseLength([...png, ...ts]), png.length);
    expect(disguiseLength([0xff, 0xd8, 0xff, 9, 9, ...ts]), 5);
    expect(disguiseLength(ts), 0); // already plain
    expect(disguiseLength([...png, ...List.filled(5000, 1)]), 0);
    expect(disguiseLength([]), 0);
  });

  test('sizes', () {
    expect(sizeLabel(1 << 30), '1.0 GB');
    expect(sizeLabel(350 * 1024 * 1024), '350 MB');
    expect(sizeLabel(10), '1 KB');
  });

  for (final (name, s) in const [
    ('phone', Size(384, 832)),
    ('small phone', Size(320, 568)),
    ('sideways', Size(832, 384)),
  ]) {
    testWidgets('downloads screen: $name', (t) async {
      size(t, s);
      late Downloads q;
      late FakePhone p;
      await t.runAsync(() async {
        (q, p) = await queue();
        q.add(
          show(title: 'A title that is much too long for one line here'),
          source,
          [ep(1), ep(2), ep(3)],
        );
        await settle();
        p.finish(1);
        await settle();
        p.fail(2, 'no');
        await settle();
      });
      await t.pumpWidget(app(const DownloadsScreen()));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('In progress'), findsOneWidget);
      expect(find.textContaining('free'), findsOneWidget);
      await t.dragUntilVisible(
        find.text('1 episode · 1 KB'),
        find.byType(ListView),
        const Offset(0, -80),
      );
      expect(t.takeException(), isNull);
      await t.runAsync(() => q.remove(q.items));
      await t.pump();
      expect(find.textContaining('Nothing downloaded'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('show page offline: $name', (t) async {
      size(t, s);
      await t.runAsync(() async {
        final (q, p) = await queue();
        await AniListAccount.instance.load();
        q.add(show(), source, [ep(4)]);
        await settle();
        p.finish(4);
        await settle();
      });
      await t.pumpWidget(app(DetailScreen(anime: show())));
      await t.pump(const Duration(seconds: 2));
      expect(t.takeException(), isNull);
      if (s.height > 500) {
        await t.dragUntilVisible(
          find.byTooltip('On this phone. Tap to delete'),
          find.byType(CustomScrollView),
          const Offset(0, -80),
        );
      }
      expect(find.byTooltip('On this phone. Tap to delete'), findsOneWidget);
    });
  }

  testWidgets('swiping and holding an episode', (t) async {
    size(t, const Size(384, 1400));
    await t.runAsync(() async {
      final (q, p) = await queue();
      await AniListAccount.instance.load();
      q.add(show(), source, [ep(4)]);
      await settle();
      p.finish(4);
      await settle();
      Library.instance.add(show(), LibraryStatus.planning);
      Library.instance.setWatched(show(), 1);
      Library.instance.add(show(), LibraryStatus.planning);
    });
    await t.pumpWidget(app(DetailScreen(anime: show())));
    await t.pump(const Duration(seconds: 2));
    int watched() => Library.instance.entryFor(show())!.watched;
    final row = find.text('Episode 4').last;

    // A small drag does nothing.
    await t.drag(row, const Offset(60, 0));
    await calm(t);
    expect(watched(), 1);

    await t.drag(row, const Offset(200, 0));
    await calm(t);
    expect(watched(), 4);
    expect(find.text('Watched up to episode 4'), findsOneWidget);
    await t.tap(find.text('Undo'));
    await calm(t);
    expect(watched(), 1);
    expect(Library.instance.entryFor(show())!.status, LibraryStatus.planning);

    // It's on the phone, so swiping left offers to delete it.
    await t.drag(row, const Offset(-200, 0));
    await calm(t);
    expect(find.text('Delete this download?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await calm(t);

    await t.longPress(row);
    await calm(t);
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Delete download'), findsOneWidget);
    await t.tap(find.text('Mark watched up to here'));
    await calm(t);
    expect(watched(), 4);
    await t.longPress(row);
    await calm(t);
    await t.tap(find.text('Mark not watched'));
    await calm(t);
    expect(watched(), 3);
    await t.pump(const Duration(seconds: 10));
    await calm(t);
  });

  testWidgets('undo on a show that wasn\'t in the library', (t) async {
    size(t, const Size(384, 1400));
    await t.runAsync(() async {
      final (q, p) = await queue();
      await AniListAccount.instance.load();
      q.add(show(), source, [ep(4)]);
      await settle();
      p.finish(4);
      await settle();
    });
    await t.pumpWidget(app(DetailScreen(anime: show())));
    await t.pump(const Duration(seconds: 2));
    await t.drag(find.text('Episode 4').last, const Offset(200, 0));
    await calm(t);
    expect(Library.instance.entryFor(show()), isNotNull);
    await t.tap(find.text('Undo'));
    await calm(t);
    expect(Library.instance.entryFor(show()), isNull);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('library filters', (t) async {
    size(t, const Size(384, 832));
    await t.runAsync(() async {
      final (q, p) = await queue();
      Library.instance
        ..add(show(id: 1, title: 'On phone'), LibraryStatus.watching)
        ..add(show(id: 2, title: 'Not on phone'), LibraryStatus.watching);
      q.add(show(id: 1, title: 'On phone'), source, [ep(1)]);
      await settle();
      p.finish(1);
      await settle();
    });
    await t.pumpWidget(app(const LibraryScreen()));
    await t.pump();
    expect(find.text('Not on phone'), findsOneWidget);
    await t.tap(find.byTooltip('Filter'));
    await t.pumpAndSettle();
    await t.tap(find.text('Downloaded'));
    await t.pumpAndSettle();
    expect(find.text('On phone'), findsOneWidget);
    expect(find.text('Not on phone'), findsNothing);
    expect(AppSettings.onlyDownloaded, isTrue);
  });
}
