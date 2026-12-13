import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/backup.dart';
import 'package:anime_app/data/history.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/stats.dart';
import 'package:anime_app/screens/stats_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Anime show(int id, {bool manga = false, int episodes = 24}) => Anime(
  id: id,
  title: 'Show $id',
  color: const Color(0xFF222222),
  episodes: episodes,
  genres: const [],
  description: '',
  manga: manga,
);

HistoryItem episode(Anime a, double n, {int minutes = 24, int at = 0}) =>
    HistoryItem(
      anime: a,
      url: 'u$n',
      name: '',
      number: n,
      at: DateTime(2026, 12, 1, 0, at),
      position: Duration(minutes: minutes),
      duration: const Duration(minutes: 24),
    );

HistoryItem chapter(Anime a, double n, int page, int pages) => HistoryItem(
  anime: a,
  url: 'c$n',
  name: '',
  number: n,
  at: DateTime(2026, 12, 1),
  page: page,
  pages: pages,
);

void main() {
  test('episodes: the library count or finished history, the higher', () {
    final a = show(1), b = show(2), m = show(3, manga: true);
    final s = summarize(
      library: [
        LibraryEntry(anime: a, status: LibraryStatus.watching, watched: 12),
        // Saved but never started: not counted.
        LibraryEntry(anime: show(9), status: LibraryStatus.planning),
        LibraryEntry(anime: m, status: LibraryStatus.watching, watched: 40),
      ],
      history: [
        episode(a, 13), // finished, but the library already says 12
        episode(b, 1),
        episode(b, 2),
        episode(b, 3, minutes: 5), // started, not finished
        chapter(m, 41, 3, 20),
      ],
      watched: const Duration(hours: 1),
      pages: 300,
    );
    expect(s.anime.titles, 2);
    expect(s.anime.done, 12 + 2);
    expect(s.manga.titles, 1);
    expect(s.manga.done, 40);
    expect(s.pages, 300);
    // 14 episodes of about 24 minutes.
    expect(s.estimated, const Duration(minutes: 14 * 24));
  });

  test('the estimate is never below the measured time', () {
    final s = summarize(
      library: const [],
      history: const [],
      watched: const Duration(hours: 2),
      pages: 0,
    );
    expect(s.estimated, const Duration(hours: 2));
  });

  test('time counts while playing, not when jumping', () {
    final st = Stats.instance;
    st.watched = Duration.zero;
    final t = DateTime(2026, 12, 13, 20);
    st.played('1/n:1.0', const Duration(minutes: 1), now: t);
    st.played(
      '1/n:1.0',
      const Duration(minutes: 1, seconds: 10),
      now: t.add(const Duration(seconds: 10)),
    );
    expect(st.watched, const Duration(seconds: 10));
    // Skipped ahead five minutes in two seconds: not watched.
    st.played(
      '1/n:1.0',
      const Duration(minutes: 6, seconds: 10),
      now: t.add(const Duration(seconds: 12)),
    );
    expect(st.watched, const Duration(seconds: 10));
    // Another episode starts from scratch.
    st.played(
      '1/n:2.0',
      const Duration(minutes: 10),
      now: t.add(const Duration(seconds: 20)),
    );
    expect(st.watched, const Duration(seconds: 10));
  });

  test('pages count once, reading back and forth', () {
    final st = Stats.instance;
    st.pages = 0;
    for (final p in [0, 1, 2, 1, 2, 3]) {
      st.read('5/n:1.0', p);
    }
    expect(st.pages, 4);
  });

  test('first run starts from history, then keeps its own count', () async {
    final a = show(1), m = show(3, manga: true);
    SharedPreferences.setMockInitialValues({});
    await History.instance.load();
    History.instance.restore([
      episode(a, 1),
      episode(a, 2, minutes: 10),
      chapter(m, 1, 19, 20),
    ]);
    final now = DateTime(2026, 12, 13);
    await Stats.instance.load(now: now);
    expect(Stats.instance.since, now);
    expect(Stats.instance.watched, const Duration(minutes: 34));
    expect(Stats.instance.pages, 20);
    // Reading the same chapter again adds nothing.
    Stats.instance.read(chapter(m, 1, 0, 20).key, 19, flush: true);
    expect(Stats.instance.pages, 20);

    final prefs = await SharedPreferences.getInstance();
    expect(Backup.collect(prefs).containsKey(Stats.key), isTrue);
    // Loaded again: the saved count, not a new start.
    await Stats.instance.load(now: DateTime(2027));
    expect(Stats.instance.since, now);
    expect(Stats.instance.pages, 20);
  });

  test('hours label', () {
    expect(hoursLabel(const Duration(minutes: 35)), '35 min');
    expect(hoursLabel(const Duration(minutes: 65)), '1 h 5 min');
    expect(hoursLabel(const Duration(hours: 42, minutes: 5)), '42 h');
  });

  testWidgets('the Stats page shows the numbers', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await History.instance.load();
    await Library.instance.load();
    await Stats.instance.load(now: DateTime(2026, 12, 13));
    await tester.pumpWidget(const MaterialApp(home: StatsScreen()));
    expect(find.text('Shows'), findsOneWidget);
    expect(find.text('Pages'), findsOneWidget);
    expect(find.textContaining('13 December 2026'), findsOneWidget);
  });
}
