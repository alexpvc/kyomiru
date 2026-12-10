import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/backup.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/source_health.dart';
import 'package:anime_app/screens/library_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

LibraryEntry entry(
  String title, {
  double score = 0,
  int eps = 0,
  int seen = 0,
}) => LibraryEntry(
  anime: Anime(
    title: title,
    color: const Color(0xFF000000),
    episodes: eps,
    genres: const [],
    description: '',
    score: score,
  ),
  status: LibraryStatus.watching,
  watched: seen,
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.load();
  });

  group('source health', () {
    final t = DateTime(2026, 12, 10, 12);

    test('marked after two failures while other sources work', () async {
      final h = SourceHealth.instance;
      await h.load();
      h.worked('other', now: t);
      h.failed('dead', 'Its site is gone', now: t);
      expect(h.problemOf('dead'), isNull, reason: 'once can be bad luck');
      h.failed(
        'dead',
        'Its site is gone',
        now: t.add(const Duration(minutes: 1)),
      );
      expect(h.problemOf('dead'), 'Its site is gone');

      // Survives a restart.
      await h.load();
      expect(h.problemOf('dead'), 'Its site is gone');

      h.worked('dead', now: t.add(const Duration(minutes: 2)));
      expect(h.problemOf('dead'), isNull);
    });

    test('offline (nothing worked lately) blames no source', () async {
      final h = SourceHealth.instance;
      await h.load();
      final later = t.add(const Duration(hours: 3));
      h.failed('a', 'x', now: later);
      h.failed('a', 'x', now: later);
      expect(h.problemOf('a'), isNull);
    });
  });

  test('library sorts, ties keep the newest change first', () {
    final list = [
      entry('b', score: 8, eps: 12, seen: 11),
      entry('A', score: 9, eps: 24, seen: 1),
      entry('c', score: 8),
    ];
    String names(String sort) =>
        sortEntries(list, sort).map((e) => e.anime.title).join();
    expect(names('recent'), 'bAc');
    expect(names('title'), 'Abc');
    expect(names('score'), 'Abc');
    expect(names('left'), 'bAc', reason: 'unknown counts last');
  });

  test('recent searches: newest first, no repeats, 8 at most, per kind', () {
    for (final s in ['one', 'two', 'One', 'x']) {
      AppSettings.rememberSearch(s, manga: false);
    }
    expect(AppSettings.recentSearches(manga: false), ['One', 'two']);
    expect(AppSettings.recentSearches(manga: true), isEmpty);
    for (var i = 0; i < 12; i++) {
      AppSettings.rememberSearch('show $i', manga: false);
    }
    expect(AppSettings.recentSearches(manga: false), hasLength(8));
    expect(AppSettings.recentSearches(manga: false).first, 'show 11');
    AppSettings.forgetSearches(manga: false);
    expect(AppSettings.recentSearches(manga: false), isEmpty);
  });

  test('browse language is remembered per kind and goes in backups', () {
    AppSettings.setBrowseLanguage('en', manga: false);
    AppSettings.setBrowseLanguage('ja', manga: true);
    expect(AppSettings.browseLanguage(manga: false), 'en');
    expect(AppSettings.browseLanguage(manga: true), 'ja');
    AppSettings.setBrowseLanguage(null, manga: true);
    expect(AppSettings.browseLanguage(manga: true), isNull);
    for (final k in [
      'browse_lang',
      'librarySort',
      'recent_searches',
      'recent_manga_searches',
    ]) {
      expect(Backup.includes(k), isTrue, reason: k);
    }
    expect(Backup.includes('source_health'), isFalse);
  });
}
