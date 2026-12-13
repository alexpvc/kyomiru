import 'dart:async';

import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/anilist_account.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/downloads.dart';
import 'package:anime_app/data/episode_finder.dart';
import 'package:anime_app/data/history.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/playback.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/data/source_search.dart';
import 'package:anime_app/data/video_cache.dart';
import 'package:anime_app/engine/downloader_stub.dart';
import 'package:anime_app/engine/repo_info.dart';
import 'package:anime_app/screens/detail_screen.dart';
import 'package:anime_app/screens/history_screen.dart';
import 'package:anime_app/screens/search_screen.dart';
import 'package:anime_app/screens/source_settings_screen.dart';
import 'package:anime_app/theme.dart';
import 'package:anime_app/widgets/note.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Anime show({
  int? id = 1,
  int episodes = 12,
  bool airing = false,
  String title = 'Show',
}) => Anime(
  id: id,
  title: title,
  color: const Color(0xFF336699),
  episodes: episodes,
  airing: airing,
  genres: const ['Action', 'Drama'],
  description: 'A long story. ' * 30,
);

SourceEpisode ep(int n) =>
    SourceEpisode(url: 'u$n', name: 'Episode $n', number: n.toDouble());

SourceInfo source(String name) => SourceInfo(
  key: 'mangayomi:$name',
  name: name,
  lang: 'en',
  version: '1',
  kind: 'Mangayomi',
  repoUrl: '',
  installed: true,
);

const min = Duration(minutes: 1);
final day = DateTime(2026, 11, 29, 12);

Future<void> fresh() async {
  SharedPreferences.setMockInitialValues({});
  await AppSettings.load();
  await Library.instance.load();
  await SourceLinks.load();
  await Playback.load();
  await History.instance.load();
  Downloads.instance = Downloads(PhoneDownloader());
  await Downloads.instance.load();
}

Widget app(Widget home) => MaterialApp(
  theme: AppTheme.build(const Color(0xFFF2A541), Brightness.dark),
  home: home,
);

void size(WidgetTester t, Size s) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = s;
  addTearDown(t.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  noteTests();

  group('history', () {
    setUp(fresh);
    final h = History.instance;

    test('newest first, one entry per episode, survives a restart', () async {
      h.record(show(), ep(1), min * 5, min * 24, now: day);
      h.record(show(), ep(2), min * 5, min * 24, now: day.add(min));
      h.record(
        show(),
        ep(1),
        min * 9,
        min * 24,
        now: day.add(min * 2),
        flush: true,
      );
      await h.load();
      expect(h.items.map((i) => i.number), [1, 2]);
      expect(h.items.first.position, min * 9);
      expect(h.items.first.anime.title, 'Show');
      expect(h.items.first.anime.episodes, 12);
    });

    test('a quick look is not recorded', () {
      h.record(show(), ep(1), const Duration(seconds: 4), min * 24);
      expect(h.items, isEmpty);
    });

    test('remove and undo', () {
      h.record(show(), ep(1), min * 5, min * 24, now: day);
      h.record(show(id: 2), ep(1), min * 5, min * 24, now: day.add(min));
      h.record(show(), ep(2), min * 5, min * 24, now: day.add(min * 2));
      final gone = h.removeShow('1');
      expect(gone.length, 2);
      expect(h.items.single.showKey, '2');
      h.restore(gone);
      h.restore(gone); // twice changes nothing
      expect(h.items.map((i) => '${i.showKey}:${i.number}'), [
        '1:2.0',
        '2:1.0',
        '1:1.0',
      ]);
    });

    test('keeps at most 300', () {
      for (var i = 1; i <= 310; i++) {
        h.record(show(), ep(i), min, min * 24, now: day.add(min * i));
      }
      expect(h.items.length, 300);
      expect(h.items.first.number, 310);
    });

    test('damaged data doesn\'t stop the app', () async {
      SharedPreferences.setMockInitialValues({'history': '{"items": 3'});
      await h.load();
      expect(h.items, isEmpty);
    });

    test('day names', () {
      expect(dayLabel(day, day), 'Today');
      expect(dayLabel(DateTime(2026, 11, 28, 23, 59), day), 'Yesterday');
      expect(dayLabel(DateTime(2026, 11, 3), day), '3 November');
      expect(dayLabel(DateTime(2025, 1, 3), day), '3 January 2025');
      expect(
        dayLabel(DateTime(2026, 2, 28), DateTime(2026, 3, 1)),
        'Yesterday',
      );
    });
  });

  group('continue watching', () {
    HistoryItem played(
      int n, {
      Duration at = min,
      Duration position = const Duration(minutes: 10),
      Anime? anime,
    }) => HistoryItem(
      anime: anime ?? show(),
      url: 'u$n',
      name: '',
      number: n.toDouble(),
      at: day.add(at),
      position: position,
      duration: min * 24,
    );
    LibraryEntry entry(
      int watched, {
      Duration at = Duration.zero,
      LibraryStatus status = LibraryStatus.watching,
      Anime? anime,
    }) => LibraryEntry(
      anime: anime ?? show(),
      status: status,
      watched: watched,
      updatedAt: day.add(at),
    );

    test('the episode you stopped in, with the time left', () {
      final c = continueWatching([played(4)], [entry(3)]).single;
      expect(c.number, 4);
      expect(c.label, 'Episode 4 · 14 min left');
      expect(c.fraction, closeTo(10 / 24, 0.001));
      expect(c.played, isTrue);
    });
    test('the next one after a finished episode', () {
      final c = continueWatching([played(4, position: min * 23)], [entry(4)]);
      expect(c.single.number, 5);
      expect(c.single.label, 'Episode 5');
    });
    test('nothing after the last episode', () {
      expect(continueWatching([played(12, position: min * 23)], []), isEmpty);
    });
    test('works without the show in the library', () {
      expect(continueWatching([played(2)], []).single.number, 2);
    });
    test('only the latest episode of a show', () {
      final c = continueWatching([
        played(5, at: min * 9),
        played(4, at: min * 2),
      ], []);
      expect(c.single.number, 5);
    });
    test('marking episodes yourself afterwards wins', () {
      final c = continueWatching([played(4)], [entry(6, at: min * 30)]);
      expect(c.single.number, 7);
      expect(c.single.left, isNull);
    });
    test('un-marking afterwards goes back', () {
      final c = continueWatching(
        [played(4, position: min * 23)],
        [entry(1, at: min * 30)],
      );
      expect(c.single.number, 2);
    });
    test('rewatching a completed show', () {
      final done = entry(12, status: LibraryStatus.completed);
      expect(continueWatching([played(3)], [done]).single.number, 3);
      expect(
        continueWatching([played(3, position: min * 23)], [done]).single.number,
        4,
      );
    });
    test('dropped afterwards disappears', () {
      expect(
        continueWatching(
          [played(4)],
          [entry(3, at: min * 30, status: LibraryStatus.dropped)],
        ),
        isEmpty,
      );
    });
    test('Watching shows never played are listed, caught-up ones are not', () {
      final other = show(id: 2);
      final caughtUp = show(id: 3, episodes: 4, airing: true);
      final c = continueWatching(
        [played(4)],
        [
          entry(2, anime: other, at: min * 60),
          entry(4, anime: caughtUp),
          entry(1, anime: show(id: 5), status: LibraryStatus.planning),
        ],
      );
      expect(c.map((i) => i.anime.id), [2, 1]);
      expect(c.first.played, isFalse);
      expect(c.first.number, 3);
    });
    test('an episode without a number', () {
      final special = HistoryItem(
        anime: show(),
        url: 'sp',
        name: 'OVA',
        number: null,
        at: day,
        position: min * 5,
        duration: min * 24,
      );
      final c = continueWatching([special], []).single;
      expect((c.number, c.url, c.label), (null, 'sp', 'OVA · 19 min left'));
    });
  });

  group('searching every source', () {
    SourcePage page(String t) => SourcePage([SourceShow(title: t, url: t)]);

    test('one that fails or hangs doesn\'t hold up the others', () async {
      final s = SourceSearch((src, q, _) {
        return switch (src.name) {
          'Good' => Future.value(page('$q here')),
          'Empty' => Future.value(const SourcePage([])),
          'Broken' => Future.error('boom'),
          _ => Completer<SourcePage>().future,
        };
      }, timeout: const Duration(milliseconds: 50));
      await s.run('x', [
        source('Hang'),
        source('Broken'),
        source('Empty'),
        source('Good'),
      ]);
      final by = {for (final r in s.results) r.source.name: r};
      expect(by['Good']!.shows.single.title, 'x here');
      expect(by['Empty']!.empty, isTrue);
      expect(by['Broken']!.problem, 'boom');
      expect(by['Hang']!.problem, 'Took too long to answer');
    });

    test('a late answer to an older search is ignored', () async {
      final slow = Completer<SourcePage>();
      final s = SourceSearch(
        (_, q, _) => q == 'old' ? slow.future : Future.value(page('new one')),
      );
      final first = s.run('old', [source('A')]);
      await s.run('new', [source('A')]);
      slow.complete(page('old one'));
      await first;
      expect(s.results.single.shows.single.title, 'new one');
    });

    test('asks a few at a time, and all of them', () async {
      var now = 0, most = 0, asked = 0;
      final s = SourceSearch((_, _, _) async {
        asked++;
        now++;
        if (now > most) most = now;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        now--;
        return const SourcePage([]);
      });
      await s.run('x', [for (var i = 0; i < 13; i++) source('S$i')]);
      expect(asked, 13);
      expect(most, SourceSearch.parallel);
    });

    test('retry asks only that source', () async {
      var calls = 0;
      final s = SourceSearch((_, _, _) async {
        if (++calls == 1) throw 'down';
        return page('back');
      });
      await s.run('x', [source('A')]);
      expect(s.results.single.problem, 'down');
      await s.retry(s.results.single);
      expect(s.results.single.shows.single.title, 'back');
    });

    testWidgets('shows rows, failures and the empty ones', (t) async {
      size(t, const Size(390, 844));
      final s = SourceSearch((src, _, _) async {
        if (src.name == 'Broken') throw 'boom';
        return src.name == 'Empty' ? const SourcePage([]) : page('Frieren');
      });
      await s.run('fri', [source('Good'), source('Broken'), source('Empty')]);
      await t.pumpWidget(
        app(
          Scaffold(
            body: ListenableBuilder(
              listenable: s,
              builder: (_, _) => SourceResults(search: s),
            ),
          ),
        ),
      );
      expect(find.text('Frieren'), findsOneWidget);
      expect(find.text('boom'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('No results on Empty'), findsOneWidget);
    });
  });

  test('a good match doesn\'t wait for dead sources', () async {
    final watch = Stopwatch()..start();
    final r = await firstGood<int>(
      [
        Completer<int>().future,
        Future.error('dead'),
        Future.value(90),
        Future.delayed(const Duration(milliseconds: 10), () => 95),
      ],
      good: (s) => (s ?? 0) >= 80,
      grace: const Duration(milliseconds: 60),
    );
    expect(r, [null, null, 90, 95]);
    expect(watch.elapsedMilliseconds, lessThan(1000));
    // Nothing good: waits for everyone.
    expect(await firstGood<int>([Future.value(5)], good: (_) => false), [5]);
    expect(await firstGood<int>([], good: (_) => true), isEmpty);
  });

  test('problems in plain words', () {
    String p(String m) =>
        sourceProblem(PlatformException(code: 'E', message: m));
    expect(p('HTTP error 404'), 'Its site answered with an error (404)');
    expect(p('Unable to resolve host "x"'), contains('gone'));
    expect(p('Unexpected JSON token at offset 4'), contains('changed'));
    expect(p('Something else'), 'Something else');
    expect(sourceProblem(TimeoutException('')), 'Took too long to answer');
  });

  test('18+ sources on and off', () {
    SourceInfo s(String name, bool nsfw) => SourceInfo(
      key: name,
      name: name,
      lang: 'en',
      version: '1',
      kind: 'Aniyomi',
      repoUrl: '',
      installed: true,
      nsfw: nsfw,
    );
    final state = SourcesState(
      installed: [
        s('AnimePahe', true),
        s('hanime.tv', true),
        s('HiAnime', false),
      ],
    );
    expect(state.visible(adult: true).length, 3);
    expect(state.visible(adult: false).map((x) => x.name), [
      'AnimePahe',
      'HiAnime',
    ]);
    expect(state.matchable().map((x) => x.name), ['AnimePahe', 'HiAnime']);
  });

  test('the 18+ switch is off until you turn it on, and is kept', () async {
    await fresh();
    expect(AppSettings.adultSources.value, isFalse);
    AppSettings.adultSources.value = true;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('adultSources'), isTrue);
    AppSettings.adultSources.value = false;
  });

  group('servers kept for a while', () {
    SourceVideo v(String url) => SourceVideo(url: url, label: url);

    test('asked once, also when asked twice at the same time', () async {
      var asked = 0;
      final c = VideoCache((_, _) async {
        asked++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return [v('https://a/1.mp4')];
      });
      final s = source('S');
      unawaited(c.prepare(s, ep(1)));
      expect((await c.get(s, ep(1))).length, 1);
      await c.get(s, ep(1));
      expect(asked, 1);
      await c.get(s, ep(2));
      await c.get(source('Other'), ep(1));
      expect(asked, 3);
      await c.get(s, ep(1), fresh: true);
      expect(asked, 4);
    });

    test('not kept too long', () async {
      var asked = 0;
      final c = VideoCache((_, _) async {
        asked++;
        return [v('https://a/1.mp4')];
      }, keep: Duration.zero);
      await c.get(source('S'), ep(1));
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await c.get(source('S'), ep(1));
      expect(asked, 2);
    });

    test('failures, empty answers and the app\'s own links aren\'t', () async {
      final answers = <Future<List<SourceVideo>> Function()>[
        () => Future.error('down'),
        () async => [],
        () async => [v('http://127.0.0.1:9/x')],
        () async => [v('https://a/1.mp4')],
      ];
      final c = VideoCache((_, _) => answers.removeAt(0)());
      final s = source('S');
      await expectLater(c.get(s, ep(1)), throwsA('down'));
      expect(await c.get(s, ep(1)), isEmpty);
      expect((await c.get(s, ep(1))).single.url, contains('127.0.0.1'));
      expect(c.kept(s, ep(1)), isNull);
      expect((await c.get(s, ep(1))).single.url, 'https://a/1.mp4');
      expect(c.kept(s, ep(1)), isNotNull);
    });
  });

  test('server names', () {
    expect(serverLabel('HD-1 - HD-1 - Sub - 1080p'), 'HD-1 - Sub - 1080p');
    expect(serverLabel('Server 2'), 'Server 2');
  });

  group('source settings', () {
    test('options line up', () {
      expect(settingOptions(['A', 'B'], ['1', '2']).last, (
        label: 'B',
        value: '2',
      ));
      expect(settingOptions(null, ['1']).single.label, '1');
      expect(settingOptions(['A'], ['1', '2']).last.label, '2');
      expect(settingOptions(null, null), isEmpty);
    });

    test('what is shown under the title', () {
      SourceSetting s(SettingKind k, Object v, {String summary = ''}) =>
          SourceSetting(
            key: 'k',
            kind: k,
            title: 'Server',
            value: v,
            summary: summary,
            options: settingOptions(['One', 'Two'], ['1', '2']),
          );
      expect(s(SettingKind.choice, '2').detail, 'Two');
      expect(s(SettingKind.choice, '2', summary: 'Now: %s').detail, 'Now: Two');
      expect(s(SettingKind.multi, ['1', '2']).detail, 'One, Two');
      expect(s(SettingKind.multi, <String>[], summary: 'None').detail, 'None');
      expect(s(SettingKind.toggle, true, summary: 'Hm').detail, 'Hm');
      const secret = SourceSetting(
        key: 'pw',
        kind: SettingKind.text,
        title: 'Password',
        value: 'hunter2',
      );
      expect(secret.detail, isNot(contains('hunter2')));
    });

    testWidgets('change each kind', (t) async {
      await t.runAsync(fresh);
      Playback.saveServer('mangayomi:S', 'Auto', 'Old server');
      size(t, const Size(390, 844));
      final saved = <String, Object>{};
      var list = [
        const SourceSetting(
          key: 'sub',
          kind: SettingKind.toggle,
          title: 'Subs',
          value: false,
        ),
        SourceSetting(
          key: 'server',
          kind: SettingKind.choice,
          title: 'Server',
          value: '1',
          options: settingOptions(['One', 'Two'], ['1', '2']),
        ),
        SourceSetting(
          key: 'langs',
          kind: SettingKind.multi,
          title: 'Languages',
          value: const <String>['en'],
          options: settingOptions(['English', 'Dutch'], ['en', 'nl']),
        ),
        const SourceSetting(
          key: 'url',
          kind: SettingKind.text,
          title: 'Address',
          value: 'a.com',
        ),
      ];
      await t.pumpWidget(
        app(
          SourceSettingsScreen(
            source: source('S'),
            load: (_) async => [...list],
            save: (_, s, v) async {
              if (v == 'bad') throw 'no';
              saved[s.key] = v;
              list = [
                for (final x in list) x.key == s.key ? x.withValue(v) : x,
              ];
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Subs'));
      await t.pumpAndSettle();
      await t.tap(find.text('Server'));
      await t.pumpAndSettle();
      await t.tap(find.text('Two'));
      await t.pumpAndSettle();
      await t.tap(find.text('Languages'));
      await t.pumpAndSettle();
      await t.tap(find.text('Dutch'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(200, 20));
      await t.pumpAndSettle();
      await t.tap(find.text('Address'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'b.com');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(saved, {
        'sub': true,
        'server': '2',
        'langs': ['en', 'nl'],
        'url': 'b.com',
      });
      expect(find.text('Two'), findsOneWidget);
      // The settings decide again, and not the server picked before.
      expect(Playback.serverFor('mangayomi:S', 'Auto'), isNull);

      // A value the source refuses goes back to what it was.
      await t.tap(find.text('Address'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'bad');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.text('b.com'), findsOneWidget);
      expect(find.textContaining('Couldn\'t save Address'), findsOneWidget);
    });

    testWidgets('none, and a failure', (t) async {
      await t.pumpWidget(
        app(SourceSettingsScreen(source: source('S'), load: (_) async => [])),
      );
      await t.pumpAndSettle();
      expect(find.text('S has no settings'), findsOneWidget);
      await t.pumpWidget(
        app(
          SourceSettingsScreen(
            key: UniqueKey(),
            source: source('S'),
            load: (_) async => throw 'gone',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('gone'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  group('screens fit', () {
    for (final (name, s) in const [
      ('phone', Size(384, 832)),
      ('small phone', Size(320, 568)),
      ('phone sideways', Size(832, 384)),
      ('tablet', Size(800, 1280)),
      ('tablet sideways', Size(1280, 800)),
    ]) {
      testWidgets('show page: $name', (t) async {
        await t.runAsync(fresh);
        await t.runAsync(AniListAccount.instance.load);
        size(t, s);
        t.view.padding = const FakeViewPadding(right: 48, top: 24);
        Library.instance.add(show(), LibraryStatus.watching);
        await t.pumpWidget(
          app(
            DetailScreen(anime: show(title: 'A title long enough to wrap it')),
          ),
        );
        await t.pump(const Duration(seconds: 2));
        expect(t.takeException(), isNull);
        // The bookmark is reachable: clear of the bar at the right edge.
        final box = t.getRect(find.byTooltip('In library: Watching'));
        if (s.width >= 720) {
          expect(box.right, lessThanOrEqualTo(s.width - 48));
        }
        expect(box.bottom, lessThanOrEqualTo(s.height));
      });

      testWidgets('history: $name', (t) async {
        await t.runAsync(fresh);
        size(t, s);
        for (var i = 1; i < 6; i++) {
          History.instance.record(
            show(title: 'A title long enough to be cut off somewhere'),
            ep(i),
            min * i,
            min * 24,
            now: DateTime.now(),
          );
        }
        await t.pumpWidget(app(const HistoryScreen()));
        await t.pump(const Duration(milliseconds: 100));
        expect(t.takeException(), isNull);
        expect(find.text('Today'), findsOneWidget);
        await t.tap(find.byTooltip('Remove from history').first);
        await t.pumpAndSettle();
        expect(History.instance.items.length, 4);
        await t.tap(find.text('Undo'));
        await t.pump();
        expect(History.instance.items.length, 5);
        await t.pumpAndSettle(const Duration(seconds: 1));
      });
    }

    testWidgets('clearing history asks first', (t) async {
      await t.runAsync(fresh);
      History.instance.record(show(), ep(1), min, min * 24);
      Playback.save('1', ep(1), min, min * 24);
      await t.pumpWidget(app(const HistoryScreen()));
      await t.tap(find.byTooltip('Clear history'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(History.instance.items, isNotEmpty);
      await t.tap(find.byTooltip('Clear history'));
      await t.pumpAndSettle();
      await t.tap(find.text('Clear'));
      await t.pumpAndSettle();
      expect(History.instance.items, isEmpty);
      expect(Playback.of('1', ep(1)), isNull);
      expect(find.textContaining('Nothing played yet'), findsOneWidget);
    });
  });
}

// Kept apart from main() so it reads on its own.
void noteTests() {
  testWidgets('a message leaves by itself, also with a button', (t) async {
    late ScaffoldMessengerState m;
    await t.pumpWidget(
      app(
        Scaffold(
          body: Builder(
            builder: (context) {
              m = ScaffoldMessenger.of(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    var undone = 0;
    m.note('Removed', action: 'Undo', onAction: () => undone++);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Removed'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Removed'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('Removed'), findsNothing);

    // A new one replaces the old one; the button works once.
    m.note('One', action: 'Undo', onAction: () => undone++);
    await t.pump();
    m.note('Two', action: 'Undo', onAction: () => undone++);
    await t.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    await t.tap(find.text('Undo'));
    await t.tap(find.text('Undo'), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Two'), findsNothing);

    // Swiped away early.
    m.note('Three');
    await t.pumpAndSettle();
    await t.fling(find.text('Three'), const Offset(0, 100), 1000);
    await t.pumpAndSettle();
    expect(find.text('Three'), findsNothing);
  });
}
