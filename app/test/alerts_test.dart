import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/anilist_account.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/downloads.dart';
import 'package:anime_app/data/episode_alerts.dart';
import 'package:anime_app/data/history.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/playback.dart';
import 'package:anime_app/data/reading.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/engine/downloader.dart';
import 'package:anime_app/screens/alert_opener.dart';
import 'package:anime_app/screens/detail_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Anime show(int id, {String? cover}) => Anime(
  id: id,
  title: 'Show $id',
  color: const Color(0xFF222222),
  episodes: 12,
  genres: const [],
  description: '',
  coverUrl: cover,
);

const channel = MethodChannel('animeapp/alerts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('progress goes along when the library or AniList knows it', () {
    final shows = showsToWatch(
      [
        LibraryEntry(
          anime: show(1, cover: 'https://a/1.jpg'),
          status: LibraryStatus.watching,
          watched: 4,
        ),
        LibraryEntry(anime: show(2), status: LibraryStatus.watching),
      ],
      const [
        AlertShow(3, 'Show 3', null, watched: 9),
        AlertShow(4, 'New', null),
      ],
    );
    expect(shows.map((s) => s.toMap()).toList(), [
      {'id': 1, 'title': 'Show 1', 'cover': 'https://a/1.jpg', 'watched': 4},
      {'id': 2, 'title': 'Show 2'},
      {'id': 3, 'title': 'Show 3', 'watched': 9},
      {'id': 4, 'title': 'New'},
    ]);
  });

  test('a show in both keeps the higher progress', () {
    int? both(int here, int? there) => showsToWatch(
      [
        LibraryEntry(
          anime: show(1),
          status: LibraryStatus.watching,
          watched: here,
        ),
      ],
      [AlertShow(1, 'AniList title', null, watched: there)],
    ).single.watched;
    expect(both(4, 9), 9);
    expect(both(9, 4), 9);
    expect(both(4, null), 4);
    expect(both(0, 3), 3);
    expect(both(0, null), isNull);
  });

  test('the AniList list is remembered, damaged data is ignored', () {
    const shows = [AlertShow(1, 'A', 'c', watched: 3), AlertShow(2, 'B', null)];
    final back = decodeShows(encodeShows(shows));
    expect(
      [for (final s in back) s.toMap()],
      [for (final s in shows) s.toMap()],
    );
    expect(decodeShows(null), isEmpty);
    expect(decodeShows('{oops'), isEmpty);
    expect(decodeShows('[{"id":"x"}]'), isEmpty);
  });

  test('reads what a tapped alert asks for', () {
    expect(AlertOpen.fromMap(null), isNull);
    expect(AlertOpen.fromMap({'title': 'x'}), isNull);
    final o = AlertOpen.fromMap({'id': 5, 'title': null, 'episode': 3})!;
    expect(
      (o.id, o.title, o.cover, o.episode),
      (5, 'A show you watch', null, 3),
    );
  });

  test(
    'the show: library first, without a connection just the title',
    () async {
      SharedPreferences.setMockInitialValues({});
      await Library.instance.load();
      Library.instance.add(show(1), LibraryStatus.watching);
      Library.instance.setWatched(show(1), 4);
      final mine = await EpisodeAlerts.showFor(
        const AlertOpen(id: 1, title: 'x'),
      );
      expect((mine.title, mine.watched), ('Show 1', 4));
      // Tests have no internet.
      final other = await EpisodeAlerts.showFor(
        const AlertOpen(id: 99, title: 'Other', cover: 'c'),
      );
      expect((other.id, other.title, other.coverUrl), (99, 'Other', 'c'));
    },
  );

  testWidgets('a tap opens the show over anything, and marks nothing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(() async {
      await AppSettings.load();
      await Library.instance.load();
      await AniListAccount.instance.load();
      await SourceLinks.load();
      await Playback.load();
      await Reading.load();
      await History.instance.load();
    });
    Downloads.instance = Downloads(PhoneDownloader());
    Library.instance
      ..add(show(1), LibraryStatus.watching)
      ..setWatched(show(1), 4)
      ..add(show(2), LibraryStatus.watching);
    final before = Library.instance.export();

    Map<String, Object?>? pending;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'takeOpen') return null;
      final p = pending;
      pending = null;
      return p;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> tap(Map<String, Object?> what) async {
      pending = what;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('open')),
        (_) {},
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: AlertOpener.navigator,
        home: const Scaffold(body: Text('Home')),
      ),
    );
    AlertOpener.start(null);
    DetailScreen page() =>
        tester.widget(find.byType(DetailScreen, skipOffstage: false));

    await tap({'id': 1, 'title': 'Show 1', 'episode': 5});
    expect(page().anime.id, 1);
    expect(page().play, (number: 5.0, url: null));
    // The player is already up, over that page.
    expect(find.byTooltip('Previous episode'), findsOneWidget);

    // Another alert replaces that page instead of piling up.
    await tap({'id': 2, 'title': 'Show 2'});
    expect(page().anime.id, 2);
    expect(page().play, isNull);
    expect(find.byTooltip('Previous episode'), findsNothing);
    AlertOpener.navigator.currentState!.pop();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Home'), findsOneWidget);
    expect(find.byType(DetailScreen), findsNothing);

    expect(Library.instance.export(), before);
  });
}
