import 'dart:async';
import 'dart:convert';

import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/anilist_account.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/downloads.dart';
import 'package:anime_app/data/episode_finder.dart';
import 'package:anime_app/data/history.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/playback.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/data/video_cache.dart';
import 'package:anime_app/engine/downloader_stub.dart';
import 'package:anime_app/engine/engine.dart';
import 'package:anime_app/player/player_native.dart' show debugOpenVideo;
import 'package:anime_app/reader/reader_native.dart' show twice;
import 'package:anime_app/screens/detail_screen.dart';
import 'package:anime_app/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const anime = Anime(
  id: 1,
  title: 'Show',
  color: Color(0xFF336699),
  episodes: 12,
  genres: [],
  description: '',
);

const source = SourceInfo(
  key: 'mangayomi:S',
  name: 'Src',
  lang: 'en',
  version: '1',
  kind: 'Mangayomi',
  repoUrl: '',
  installed: true,
);

SourceEpisode ep(int n) =>
    SourceEpisode(url: 'u$n', name: 'Episode $n', number: n.toDouble());

/// Answers only when a test says so.
class FakeFinder extends EpisodeFinder {
  FakeFinder([super.show = anime]);

  int retries = 0;
  final refreshing = ValueNotifier(ListRefresh.idle);

  @override
  ValueNotifier<ListRefresh> get refresh => refreshing;

  /// A refresh ends as the real one does: the list, then this, then a word
  /// to everyone when the list changed.
  void refreshed({List<SourceEpisode>? list, String? why}) {
    if (list != null) episodes = list;
    refreshProblem = why;
    refreshing.value = why == null ? ListRefresh.idle : ListRefresh.failed;
    if (list != null) notifyListeners();
  }

  void say(
    FinderState s, {
    List<SourceEpisode> list = const [],
    String? why,
    bool linked = true,
  }) {
    link = linked
        ? const SourceLink(
            sourceKey: 'mangayomi:S',
            show: SourceShow(title: 'Show', url: 's'),
          )
        : null;
    state = s;
    episodes = list;
    problem = why;
    notifyListeners();
  }

  @override
  Future<void> retry() async {
    retries++;
    say(FinderState.loading);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> asked;
  late List<(String, Duration?)> opened;
  late FakeFinder finder;
  late Future<List<SourceVideo>> Function(SourceEpisode) answer;

  Future<void> pumps(WidgetTester t, [int n = 12]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// A Home with a button that opens episode [number], as a Continue card
  /// does.
  Future<void> start(
    WidgetTester t, {
    double number = 5,
    Anime show = anime,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(800, 400);
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.load();
      await Library.instance.load();
      await AniListAccount.instance.load();
      await SourceLinks.load();
      await Playback.load();
      await History.instance.load();
      Downloads.instance = Downloads(PhoneDownloader());
      await Downloads.instance.load();
    });
    // Still loading, so the finder itself never asks anything.
    Engine.sources.value = const SourcesState(loading: true);
    finder = FakeFinder(show);
    Engine.sources.value = const SourcesState(installed: [], loading: true);
    asked = [];
    opened = [];
    answer = (e) async => [SourceVideo(url: 'https://v/${e.url}', label: 'A')];
    VideoCache.instance = VideoCache((_, e) {
      asked.add(e.url);
      return answer(e);
    });
    debugOpenVideo = (v, at) => opened.add((v.url, at));
    addTearDown(() => debugOpenVideo = null);
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(const Color(0xFFF2A541), Brightness.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DetailScreen(
                    anime: show,
                    play: (number: number, url: 'u${number.toInt()}'),
                    finder: finder,
                  ),
                ),
              ),
              child: const Text('Home card'),
            ),
          ),
        ),
      ),
    );
  }

  /// The list is here (its source too).
  void arrive(List<SourceEpisode> list) {
    final s = Engine.sources.value;
    // The finder's own lookup must not start: mark it as loading still.
    Engine.sources.value = SourcesState(
      installed: const [source],
      loading: s.loading,
    );
    finder.say(FinderState.ready, list: list);
  }

  final player = find.byTooltip('Previous episode');
  final page = find.byType(DetailScreen);

  Future<void> tapCard(WidgetTester t) async {
    await t.tap(find.text('Home card'));
    await pumps(t);
  }

  /// Leaves, and lets every timer run out.
  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  testWidgets('the player is there before the episode list', (t) async {
    await start(t);
    await tapCard(t);
    expect(player, findsOneWidget);
    expect(find.text('Episode 5'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(asked, isEmpty);
    expect(opened, isEmpty);

    finder.say(FinderState.loading);
    await pumps(t, 2);
    expect(find.text('Getting the episodes…'), findsOneWidget);

    arrive([for (var i = 1; i <= 12; i++) ep(i)]);
    await pumps(t);
    expect(asked, ['u5']);
    expect(opened.single.$1, 'https://v/u5');
    // Loading by itself marks and records nothing.
    expect(Library.instance.all, isEmpty);
    expect(History.instance.items, isEmpty);
    await leave(t);
  });

  testWidgets('starts where you stopped, and next and previous work', (
    t,
  ) async {
    await start(t);
    const at = Duration(minutes: 7);
    Playback.save('1', ep(5), at, const Duration(minutes: 24));
    await tapCard(t);
    arrive([for (var i = 1; i <= 12; i++) ep(i)]);
    await pumps(t);
    expect(opened.single, ('https://v/u5', at));
    await t.tap(find.byTooltip('Next episode'));
    await pumps(t);
    expect(opened.last, ('https://v/u6', null));
    await leave(t);
  });

  testWidgets('Back while the list loads: the show page, nothing starts', (
    t,
  ) async {
    await start(t);
    await tapCard(t);
    await t.binding.handlePopRoute();
    await pumps(t);
    expect(player, findsNothing);
    expect(page, findsOneWidget);
    arrive([ep(5)]);
    await pumps(t, 30);
    expect(player, findsNothing);
    expect(opened, isEmpty);
    await leave(t);
  });

  testWidgets('Back while the links load: nothing starts either', (t) async {
    await start(t);
    final links = Completer<List<SourceVideo>>();
    answer = (_) => links.future;
    await tapCard(t);
    arrive([ep(5)]);
    await pumps(t, 3);
    expect(asked, ['u5']);
    expect(find.text('Finding the video…'), findsOneWidget);
    await t.tap(find.byTooltip('Back').last);
    await pumps(t);
    links.complete([const SourceVideo(url: 'https://v/late', label: 'A')]);
    await pumps(t, 30);
    expect(player, findsNothing);
    expect(page, findsOneWidget);
    expect(opened, isEmpty);
    await leave(t);
  });

  group('says what went wrong:', () {
    Future<void> fails(
      WidgetTester t,
      void Function() how,
      String text, {
      bool retry = true,
    }) async {
      await start(t);
      await tapCard(t);
      how();
      await pumps(t);
      expect(find.textContaining(text), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Retry'), retry ? findsOneWidget : findsNothing);
      await t.tap(find.text('Show page'));
      await pumps(t);
      expect(player, findsNothing);
      expect(page, findsOneWidget);
      expect(opened, isEmpty);
      await leave(t);
    }

    testWidgets('no source', (t) async {
      await fails(
        t,
        () => finder.say(FinderState.noSources, linked: false),
        'Install a source in Browse to watch',
        retry: false,
      );
    });

    testWidgets('not matched', (t) async {
      await fails(
        t,
        () => finder.say(FinderState.noMatch, linked: false),
        'You can choose one yourself',
      );
    });

    testWidgets('no source answered', (t) async {
      await fails(
        t,
        () => finder.say(
          FinderState.failed,
          linked: false,
          why: 'Your sources didn\'t answer',
        ),
        'Your sources didn\'t answer',
      );
    });

    testWidgets('its source is down', (t) async {
      await fails(t, () {
        Engine.sources.value = const SourcesState(
          installed: [source],
          loading: true,
        );
        finder.say(FinderState.failed, why: 'Took too long to answer');
      }, 'Src: Took too long to answer');
    });

    testWidgets('the episode isn\'t there', (t) async {
      await fails(t, () => arrive([ep(1), ep(2)]), 'Episode 5 isn\'t on Src');
    });
  });

  testWidgets('never loads forever, and Retry looks again', (t) async {
    await start(t);
    await tapCard(t);
    await t.pump(const Duration(seconds: 91));
    await pumps(t);
    expect(find.text('This is taking too long'), findsOneWidget);

    // Coming in late doesn't start a video by surprise.
    arrive([ep(5)]);
    await pumps(t);
    expect(opened, isEmpty);
    await t.tap(find.text('Retry'));
    await pumps(t);
    expect(finder.retries, 0);
    expect(opened.single.$1, 'https://v/u5');
    await leave(t);
  });

  testWidgets('Retry after a failure has a time limit too', (t) async {
    await start(t);
    await tapCard(t);
    finder.say(FinderState.failed, why: 'Down');
    await pumps(t);
    await t.tap(find.text('Retry'));
    await pumps(t);
    expect(finder.retries, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await t.pump(const Duration(seconds: 91));
    await pumps(t);
    expect(find.text('This is taking too long'), findsOneWidget);
    await leave(t);
  });

  testWidgets('a downloaded episode plays without asking the source', (
    t,
  ) async {
    await start(t);
    await t.runAsync(() async {
      SharedPreferences.setMockInitialValues({
        'downloads': _saved(anime, ep(5)),
      });
      await Downloads.instance.load();
    });
    expect(Downloads.instance.ofShow('1'), hasLength(1));
    await tapCard(t);
    expect(opened.single.$1, '/phone/5.mkv');
    finder.say(FinderState.failed, why: 'Offline');
    await pumps(t);
    expect(find.textContaining('Offline'), findsNothing);
    expect(asked, isEmpty);
    await leave(t);
  });

  testWidgets('an episode tapped on the page loads in the same look', (
    t,
  ) async {
    await start(t);
    final links = Completer<List<SourceVideo>>();
    answer = (_) => links.future;
    await tapCard(t);
    await t.binding.handlePopRoute();
    await pumps(t);
    arrive([ep(5), ep(6)]);
    await pumps(t);
    await t.dragUntilVisible(
      find.text('Episode 6').hitTestable(),
      find.byKey(const PageStorageKey('wide')),
      const Offset(0, -60),
    );
    await t.tap(find.text('Episode 6').hitTestable());
    await pumps(t);
    expect(player, findsOneWidget);
    expect(find.text('Episode 6'), findsOneWidget);
    expect(find.text('Finding the video…'), findsOneWidget);
    links.complete(const []);
    await leave(t);
  });

  testWidgets('links got ahead of time: used at once, new ones if dead', (
    t,
  ) async {
    await start(t);
    await VideoCache.instance.prepare(source, ep(5));
    expect(asked, ['u5']);
    await tapCard(t);
    arrive(upTo(5));
    await pumps(t);
    expect(opened, hasLength(1));
    expect(asked, ['u5'], reason: 'nothing to wait for');
    // It never starts.
    await t.pump(const Duration(seconds: 41));
    await pumps(t);
    expect(asked, ['u5', 'u5']);
    expect(opened, hasLength(2));
    await leave(t);
  });

  group('a saved list that is being refreshed:', () {
    /// The saved list shows while the source is asked again.
    void saved(List<SourceEpisode> list) {
      finder.refreshing.value = ListRefresh.running;
      arrive(list);
    }

    testWidgets('waits for an episode the saved list lacks', (t) async {
      await start(t);
      await tapCard(t);
      saved(upTo(4));
      await pumps(t);
      expect(find.text('Checking for new episodes…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      finder.refreshed(list: upTo(5));
      await pumps(t);
      expect(asked, ['u5']);
      expect(opened.single.$1, 'https://v/u5');
      await leave(t);
    });

    testWidgets('says it isn\'t there only after an unchanged refresh', (
      t,
    ) async {
      await start(t);
      await tapCard(t);
      saved(upTo(4));
      await pumps(t);
      finder.refreshed();
      await pumps(t);
      expect(find.text('Episode 5 isn\'t on Src'), findsOneWidget);
      await leave(t);
    });

    testWidgets('a failed refresh says the source didn\'t answer', (t) async {
      await start(t);
      await tapCard(t);
      saved(upTo(4));
      await pumps(t);
      finder.refreshed(why: 'Took too long to answer');
      await pumps(t);
      expect(
        find.text('Couldn\'t check Src for Episode 5. Took too long to answer'),
        findsOneWidget,
      );
      expect(find.textContaining('isn\'t on'), findsNothing);
      expect(find.text('Show page'), findsOneWidget);
      await t.tap(find.text('Retry'));
      expect(finder.retries, 1);
      await leave(t);
    });

    testWidgets('Back while it checks: nothing starts', (t) async {
      await start(t);
      await tapCard(t);
      saved(upTo(4));
      await pumps(t);
      await t.binding.handlePopRoute();
      await pumps(t);
      finder.refreshed(list: upTo(5));
      await pumps(t, 20);
      expect(player, findsNothing);
      expect(opened, isEmpty);
      await leave(t);
    });

    bool nextWorks(WidgetTester t) =>
        t
            .widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.skip_next_rounded),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed !=
        null;

    testWidgets('the open player gets the new episodes', (t) async {
      await start(t);
      await tapCard(t);
      saved(upTo(5));
      await pumps(t);
      expect(opened, hasLength(1));
      expect(nextWorks(t), isFalse);
      // Also with new links: the same number is the same episode. One more
      // in front moves its place.
      finder.refreshed(list: [ep(0), ...upTo(6, 'n')]);
      await pumps(t);
      expect(opened, hasLength(1), reason: 'playing goes on');
      expect(nextWorks(t), isTrue);
      await t.tap(find.byTooltip('Next episode'));
      await pumps(t);
      expect(opened.last.$1, 'https://v/n6');
      await leave(t);
    });

    testWidgets('also for an episode tapped on the page', (t) async {
      await start(t);
      await tapCard(t);
      await t.binding.handlePopRoute();
      await pumps(t);
      saved([ep(6)]);
      await pumps(t);
      await t.dragUntilVisible(
        find.text('Episode 6').hitTestable(),
        find.byKey(const PageStorageKey('wide')),
        const Offset(0, -60),
      );
      await t.tap(find.text('Episode 6').hitTestable());
      await pumps(t);
      expect(opened, hasLength(1));
      expect(nextWorks(t), isFalse);
      finder.refreshed(list: [ep(6), ep(7)]);
      await pumps(t);
      expect(opened, hasLength(1));
      expect(nextWorks(t), isTrue);
      await leave(t);
    });

    for (final (how, broken) in [
      ('comes back empty', () async => <SourceVideo>[]),
      ('fails', () => Future<List<SourceVideo>>.error('gone')),
    ]) {
      testWidgets('an old link that $how is replaced by the new one', (
        t,
      ) async {
        await start(t);
        final good = answer;
        answer = (e) => e.url.startsWith('n') ? good(e) : broken();
        await tapCard(t);
        saved(upTo(5));
        await pumps(t);
        expect(asked, ['u5']);
        expect(find.text('Checking for a newer link…'), findsOneWidget);
        finder.refreshed(list: upTo(5, 'n'));
        await pumps(t);
        expect(asked, ['u5', 'n5']);
        expect(opened.single.$1, 'https://v/n5');
        await leave(t);
      });
    }

    testWidgets('the new link is tried once, then it says so', (t) async {
      await start(t);
      answer = (_) async => [];
      await tapCard(t);
      saved(upTo(5));
      await pumps(t);
      finder.refreshed(list: upTo(5, 'n'));
      await pumps(t, 40);
      expect(asked, ['u5', 'n5']);
      expect(find.text('Src has no video for this episode'), findsOneWidget);
      await leave(t);
    });

    testWidgets('some sources need their list asked first', (t) async {
      await start(t);
      final good = answer;
      answer = (e) => finder.refreshing.value == ListRefresh.running
          ? Future.value([])
          : good(e);
      await tapCard(t);
      saved(upTo(5));
      await pumps(t);
      expect(opened, isEmpty);
      finder.refreshed();
      await pumps(t);
      expect(asked, ['u5', 'u5']);
      expect(opened, hasLength(1));
      await leave(t);
    });

    testWidgets('no second try when the list was new already', (t) async {
      await start(t);
      answer = (_) async => [];
      await tapCard(t);
      arrive(upTo(5));
      await pumps(t, 40);
      expect(asked, ['u5']);
      expect(find.text('Src has no video for this episode'), findsOneWidget);
      await leave(t);
    });

    testWidgets('the video goes first, then the refresh', (t) async {
      await start(t);
      final links = Completer<List<SourceVideo>>();
      answer = (_) => links.future;
      await tapCard(t);
      expect(finder.beforeRefresh!(), isNull, reason: 'nothing to play yet');
      saved(upTo(5));
      var free = false;
      unawaited(finder.beforeRefresh!()!.then((_) => free = true));
      await pumps(t);
      expect(free, isFalse);
      links.complete([const SourceVideo(url: 'https://v/x', label: 'A')]);
      await pumps(t);
      expect(free, isTrue);
      await t.binding.handlePopRoute();
      await pumps(t);
      expect(finder.beforeRefresh!(), isNull, reason: 'the player is gone');
      await leave(t);
    });

    testWidgets('offline: a download plays, another episode says why', (
      t,
    ) async {
      await start(t);
      // What most sources give without a connection.
      answer = (_) async => [];
      await t.runAsync(() async {
        SharedPreferences.setMockInitialValues({
          'downloads': _saved(anime, ep(5)),
        });
        await Downloads.instance.load();
      });
      await tapCard(t);
      saved(upTo(6));
      finder.refreshed(why: 'Its site is gone, or you\'re offline');
      await pumps(t);
      expect(opened.single.$1, '/phone/5.mkv');
      expect(asked, isEmpty);
      await leave(t);

      await start(t, number: 6);
      answer = (_) async => [];
      await tapCard(t);
      saved(upTo(6));
      await pumps(t);
      finder.refreshed(why: 'Its site is gone, or you\'re offline');
      await pumps(t);
      expect(
        find.text('Src: Its site is gone, or you\'re offline'),
        findsOneWidget,
      );
      expect(find.text('Show page'), findsOneWidget);
      expect(opened, isEmpty);
      await leave(t);
    });

    testWidgets('a download the saved list lacks still plays', (t) async {
      await start(t);
      await t.runAsync(() async {
        SharedPreferences.setMockInitialValues({
          'downloads': _saved(anime, ep(5)),
        });
        await Downloads.instance.load();
      });
      saved(upTo(3));
      await tapCard(t);
      expect(opened.single.$1, '/phone/5.mkv');
      expect(asked, isEmpty);
      await leave(t);
    });

    testWidgets('a manga chapter waits for the refresh too', (t) async {
      final manga = Anime.fromJson({...anime.toJson(), 'manga': true});
      await start(t, show: manga);
      await tapCard(t);
      saved(upTo(4));
      await pumps(t);
      expect(find.textContaining('that chapter'), findsNothing);
      finder.refreshed(why: 'Down');
      await pumps(t, 4);
      expect(find.text('Couldn\'t check Src for that chapter'), findsOneWidget);
      await t.pump(const Duration(seconds: 10));
      await leave(t);
    });
  });

  group('a chapter', () {
    const page = SourcePageImage(url: 'p');

    test('is asked for again with its new link, once', () async {
      final asked = <String>[];
      final find = twice(
        (_, c) async {
          asked.add(c.url);
          return c.url == 'n1' ? [page] : [];
        },
        (e) =>
            () async => upTo(1, 'n').first,
      );
      expect(await find(source, ep(1)), [page]);
      expect(asked, ['u1', 'n1']);
    });

    test('keeps its own problem when there\'s nothing new', () async {
      final find = twice(
        (_, _) async => throw 'down',
        (_) =>
            () async => null,
      );
      await expectLater(find(source, ep(1)), throwsA('down'));
    });
  });
}

/// Episodes up to [n], with links starting with [from].
List<SourceEpisode> upTo(int n, [String from = 'u']) => [
  for (var i = 1; i <= n; i++)
    SourceEpisode(url: '$from$i', name: 'Episode $i', number: i.toDouble()),
];

String _saved(Anime a, SourceEpisode e) => jsonEncode({
  'shows': {Library.keyOf(a): a.toJson()},
  'items': [
    {
      'show': Library.keyOf(a),
      ...Download(
        anime: a,
        sourceKey: source.key,
        sourceName: source.name,
        episode: e,
        at: DateTime(2026),
        state: DownloadState.done,
        video: '/phone/5.mkv',
      ).toJson(),
    },
  ],
});
