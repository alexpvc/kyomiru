import 'dart:convert';

import 'package:anime_app/data/anilist.dart';
import 'package:anime_app/data/anilist_account.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/matching.dart';
import 'package:anime_app/data/playback.dart';
import 'package:anime_app/data/progress.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/engine/repo_info.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Anime show({
  int id = 1,
  int episodes = 12,
  bool airing = false,
  String title = 'Show',
}) => Anime(
  id: id,
  title: title,
  color: const Color(0xFF336699),
  episodes: episodes,
  airing: airing,
  genres: const ['Action'],
  description: '',
);

void main() {
  group('AniList.cleanText', () {
    test('strips HTML and decodes entities', () {
      expect(
        AniList.cleanText('A<br>B <i>c</i> &amp; d &#8217;s &lt;3 &mdash; e'),
        'A\nB c & d ’s <3 — e',
      );
    });

    test('&amp;lt; stays as the literal text &lt;', () {
      expect(AniList.cleanText('x &amp;lt; y'), 'x &lt; y');
    });

    test('drops source credits and note lines', () {
      expect(
        AniList.cleanText(
          'Story here.\n\n(Source: Tapas, edited)\n\nNote: airs early',
        ),
        'Story here.',
      );
    });

    test('empty text gets a readable fallback', () {
      expect(AniList.cleanText(null), 'No description on AniList yet');
      expect(AniList.cleanText('   '), 'No description on AniList yet');
    });
  });

  group('AniList.currentSeason', () {
    test('December belongs to next year\'s winter', () {
      expect(AniList.currentSeason(DateTime(2026, 12, 5)), ('WINTER', 2027));
    });
    test('months map to seasons', () {
      expect(AniList.currentSeason(DateTime(2026, 1, 1)), ('WINTER', 2026));
      expect(AniList.currentSeason(DateTime(2026, 4, 1)), ('SPRING', 2026));
      expect(AniList.currentSeason(DateTime(2026, 7, 1)), ('SUMMER', 2026));
      expect(AniList.currentSeason(DateTime(2026, 11, 1)), ('FALL', 2026));
    });
  });

  group('Anime labels', () {
    test('episode label grammar', () {
      expect(show(episodes: 1).episodeLabel, '1 episode');
      expect(show(episodes: 12).episodeLabel, '12 episodes');
      expect(show(episodes: 8, airing: true).episodeLabel, '8 episodes so far');
      expect(show(episodes: 0).episodeLabel, 'Episodes unknown');
      expect(show(episodes: 0, airing: true).episodeLabel, 'Airing');
    });
    test('allWatched needs a known count', () {
      expect(show(episodes: 0).withWatched(3).allWatched, isFalse);
      expect(show(episodes: 3).withWatched(3).allWatched, isTrue);
    });
  });

  group('aniListUpdate', () {
    ({int progress, String status})? up(
      String? s,
      int p,
      int w, [
      bool f = false,
    ]) => aniListUpdate(status: s, progress: p, watched: w, finished: f);
    test('never lowers or repeats AniList progress', () {
      expect(up('CURRENT', 20, 3), isNull);
      expect(up('CURRENT', 3, 3), isNull);
      expect(up(null, 0, 0), isNull);
    });
    test('moves forward', () {
      expect(up('CURRENT', 3, 4), (progress: 4, status: 'CURRENT'));
      expect(up(null, 0, 1), (progress: 1, status: 'CURRENT'));
      expect(up('PLANNING', 0, 1), (progress: 1, status: 'CURRENT'));
      expect(up('CURRENT', 11, 12, true), (progress: 12, status: 'COMPLETED'));
    });
    test('keeps rewatches and leaves completed shows alone', () {
      expect(up('REPEATING', 3, 4), (progress: 4, status: 'REPEATING'));
      expect(up('COMPLETED', 0, 5), isNull);
      expect(up('COMPLETED', 12, 13), isNull);
    });
  });

  group('playback', () {
    SourceVideo v(String label) => SourceVideo(url: label, label: label);
    const min = Duration(minutes: 1);
    test('qualities in labels', () {
      expect(qualityOf('1080p · Blender'), 1080);
      expect(qualityOf('Server 2 (720P)'), 720);
      expect(qualityOf('4K'), 2160);
      expect(qualityOf('Auto (HLS)'), isNull);
      expect(wantedQuality('Auto'), isNull);
    });
    test('picks the server', () {
      final videos = [v('A 360p'), v('B 1080p'), v('C 720p'), v('D')];
      String pick(String q, [String? last]) =>
          pickVideo(videos, quality: q, lastServer: last).label;
      expect(pick('Auto'), 'A 360p');
      expect(pick('1080p'), 'B 1080p');
      expect(pick('480p'), 'A 360p');
      expect(pick('1080p', 'D'), 'D');
      expect(pick('720p', 'gone'), 'C 720p');
      expect(pickVideo([v('X'), v('Y')], quality: '720p').label, 'X');
      expect(closestQuality([720, 1080], 480), 720);
    });
    test('qualities in an HLS playlist', () {
      expect(
        hlsQualities(
          '#EXTM3U\r\n'
          '#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=100,RESOLUTION=1x480\r\na\r\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=300,CODECS="x,y",RESOLUTION=1x1080\r\nb\r\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=150,RESOLUTION=1x480\r\nc\r\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=20\r\naudio\r\n',
        ),
        {480: 150, 1080: 300},
      );
      expect(hlsQualities('#EXTM3U\n#EXTINF:10,\nseg.ts'), isEmpty);
    });
    test('subtitle default', () {
      const t = ['French', 'English · Signs & Songs', 'English · Full'];
      expect(pickSubtitle(t, null), 2);
      expect(pickSubtitle(t, 'English · Signs & Songs'), 1);
      expect(pickSubtitle(t, 'French · Forced'), 0);
      expect(pickSubtitle(t, 'German'), 2);
      expect(pickSubtitle(['GER', 'German'], null), isNull);
      expect(pickSubtitle([], null), isNull);
      expect(languageName('eng'), 'English');
      expect(languageName('ger'), 'German');
      expect(languageName('en'), 'English');
    });
    test('watched and worth resuming', () {
      expect(isWatched(min * 21, min * 24), isFalse);
      expect(isWatched(min * 22, min * 24), isTrue);
      expect(isWatched(Duration.zero, Duration.zero), isFalse);
      expect(worthResuming(const Duration(seconds: 5), min * 24), isFalse);
      expect(worthResuming(min * 10, min * 24), isTrue);
      expect(worthResuming(min * 23, min * 24), isFalse);
    });
    test('remembers positions, and forgets finished episodes', () async {
      SharedPreferences.setMockInitialValues({});
      await Playback.load();
      const e = SourceEpisode(url: 'u', name: 'E', number: 3);
      Playback.save('1', e, min * 10, min * 24);
      await Playback.load();
      expect(Playback.of('1', e)!.position, min * 10);
      // Same episode on another source.
      const other = SourceEpisode(url: 'x', name: 'E', number: 3);
      expect(Playback.of('1', other)!.position, min * 10);
      expect(Playback.of('2', e), isNull);
      Playback.save('1', e, min * 23, min * 24);
      await Playback.load();
      expect(Playback.of('1', e), isNull);
    });
    test('a server pick is dropped when the quality setting changes', () async {
      SharedPreferences.setMockInitialValues({});
      await Playback.load();
      Playback.saveServer('s', 'Auto', 'B 1080p');
      expect(Playback.serverFor('s', 'Auto'), 'B 1080p');
      expect(Playback.serverFor('s', '720p'), isNull);
    });
    test('watching only moves the library forward', () async {
      SharedPreferences.setMockInitialValues({});
      await Library.instance.load();
      watchedUpTo(show(), 3);
      expect(Library.instance.entryFor(show())!.watched, 3);
      watchedUpTo(show(), 1);
      expect(Library.instance.entryFor(show())!.watched, 3);
      // From the AniList row with 5 watched: rewatching 2 adds nothing.
      final b = show(id: 2).withWatched(5);
      watchedUpTo(b, 2);
      expect(Library.instance.entryFor(b), isNull);
      watchedUpTo(b, 6);
      expect(Library.instance.entryFor(b)!.watched, 6);
    });
  });

  group('matching', () {
    test('seasons in titles', () {
      expect(seasonOfTitle('Solo Leveling Season 2 -Arise-'), 2);
      expect(seasonOfTitle('Oshi no Ko 3rd Season'), 3);
      expect(seasonOfTitle('Mob Psycho 100 II'), 2);
      expect(seasonOfTitle('Overlord III'), 3);
      expect(seasonOfTitle('Mob Psycho 100'), isNull);
      expect(seasonOfTitle('Frieren'), isNull);
    });
    test('never picks another season', () {
      const t = ['Solo Leveling Season 2', 'Ore dake Level Up na Ken Season 2'];
      expect(matchScore('Solo Leveling', t), 0);
      expect(matchScore('Solo Leveling Season 3', t), 0);
      expect(matchScore('Solo Leveling Season 2', t), 100);
      expect(matchScore('Solo Leveling Season 2', ['Solo Leveling']), 0);
    });
    test('any title can match; unrelated ones do not', () {
      const t = ["Frieren: Beyond Journey's End", 'Sousou no Frieren'];
      expect(matchScore('Sousou no Frieren', t), 100);
      expect(matchScore('One Piece', t), lessThan(autoMatchScore));
    });
    test('searches fall back to the core name', () {
      expect(
        searchQueries(['Solo Leveling Season 2 -Arise from the Shadow-']),
        ['Solo Leveling Season 2 -Arise from the Shadow-', 'Solo Leveling'],
      );
      expect(searchQueries(["Frieren: Beyond Journey's End"]).last, 'Frieren');
      expect(searchQueries(['Mob Psycho 100 II']).last, 'Mob Psycho 100');
      expect(searchQueries(['Oshi no Ko 3rd Season']).last, 'Oshi no Ko');
      expect(searchQueries(['Hundred']), ['Hundred']);
    });
    test('sub wins a tie with dub', () {
      expect(matchScore('Naruto (Dub)', ['Naruto']), 99);
      expect(matchScore('Naruto', ['Naruto']), 100);
    });
    test('a continued count is shifted back to 1', () {
      final raw = [for (var i = 13; i <= 24; i++) i.toDouble()];
      final n = numberEpisodes(raw, total: 12);
      expect((n.first, n.last), (1.0, 12.0));
    });
    test('a list missing early episodes is left alone', () {
      expect(numberEpisodes([900, 901], total: 1180), [900, 901]);
      expect(numberEpisodes([13, 14], total: 0), [13, 14]);
    });
    test('numbers missing everywhere count up', () {
      expect(numberEpisodes([null, null], total: 2), [1, 2]);
      expect(numberEpisodes([1, null, 2], total: 2), [1, null, 2]);
    });
    test('order', () {
      expect(listedNewestFirst([3, 2, 1]), isTrue);
      expect(listedNewestFirst([1, 2, 3]), isFalse);
      expect(listedNewestFirst([null, null]), isTrue);
    });
    test('only countable episodes can be marked', () {
      expect(canMark(12, 12), isTrue);
      expect(canMark(13, 12), isFalse);
      expect(canMark(13, 0), isTrue);
      expect(canMark(12.5, 24), isFalse);
      expect(canMark(0, 12), isFalse);
      expect(canMark(null, 12), isFalse);
    });
    test('the chosen source is remembered', () async {
      SharedPreferences.setMockInitialValues({});
      await SourceLinks.load();
      SourceLinks.save(
        '1',
        const SourceLink(
          sourceKey: 'mangayomi:9',
          show: SourceShow(title: 'Show', url: 'u'),
        ),
      );
      await SourceLinks.load();
      expect(SourceLinks.of('1')!.show.url, 'u');
      expect(SourceLinks.lastSource(), 'mangayomi:9');
    });
  });

  group('repoKey', () {
    test('same repo through different files and mirrors', () {
      const a =
          'https://raw.githubusercontent.com/Owner/Repo/main/index.min.json';
      const b =
          'https://raw.githubusercontent.com/Owner/Repo/refs/heads/main/index.pb';
      const c = 'https://gcore.jsdelivr.net/gh/Owner/Repo@main/index.min.json';
      expect(repoKey(a), 'owner/repo/main');
      expect(repoKey(b), repoKey(a));
      expect(repoKey(c), repoKey(a));
    });
    test('different branches stay different', () {
      expect(
        repoKey('https://raw.githubusercontent.com/o/r/main/index.min.json'),
        isNot(
          repoKey('https://raw.githubusercontent.com/o/r/repo/index.min.json'),
        ),
      );
    });
    test('other hosts keep the host', () {
      expect(repoKey('https://example.com/a/b/index.json'), 'example.com/a/b');
    });
    test('short names', () {
      expect(
        shortRepoName(
          'https://raw.githubusercontent.com/Owner/Repo/main/x.json',
        ),
        'Owner/Repo',
      );
      expect(shortRepoName('https://example.com/x.json'), 'example.com');
      expect(
        shortRepoName('http://localhost:8099/index.json'),
        'localhost:8099',
      );
    });
    test('display name skips file names', () {
      const url = 'https://raw.githubusercontent.com/Owner/Repo/main/x.json';
      expect(repoDisplayName('index.json', url), 'Owner/Repo');
      expect(repoDisplayName('index.min.json', url), 'Owner/Repo');
      expect(repoDisplayName(null, url), 'Owner/Repo');
      expect(repoDisplayName('Cool Repo', url), 'Cool Repo');
    });
  });

  group('Library', () {
    final lib = Library.instance;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await lib.load();
    });

    test('finishing a finished show completes it', () {
      final a = show();
      lib.add(a, LibraryStatus.watching);
      lib.setWatched(a, 12);
      expect(lib.entryFor(a)!.status, LibraryStatus.completed);
    });

    test('catching up on an airing show keeps it in Watching', () {
      final a = show(episodes: 8, airing: true);
      lib.add(a, LibraryStatus.watching);
      lib.setWatched(a, 8);
      expect(lib.entryFor(a)!.status, LibraryStatus.watching);
    });

    test('watched count is kept within the episode count', () {
      final a = show(episodes: 5);
      lib.add(a, LibraryStatus.watching);
      lib.setWatched(a, 99);
      expect(lib.entryFor(a)!.watched, 5);
      lib.setWatched(a, -3);
      expect(lib.entryFor(a)!.watched, 0);
    });

    test('marking Completed fills progress for an ended show only', () {
      final ended = show(id: 1, episodes: 12);
      final airing = show(id: 2, episodes: 8, airing: true);
      lib.add(ended, LibraryStatus.completed);
      lib.add(airing, LibraryStatus.completed);
      expect(lib.entryFor(ended)!.watched, 12);
      expect(lib.entryFor(airing)!.watched, 0);
    });

    test('starting a planned show moves it to Watching', () {
      final a = show();
      lib.add(a, LibraryStatus.planning);
      lib.setWatched(a, 1);
      expect(lib.entryFor(a)!.status, LibraryStatus.watching);
    });

    test('newer info replaces the saved copy', () {
      lib.add(show(episodes: 8, airing: true), LibraryStatus.watching);
      lib.setWatched(show(episodes: 10, airing: true), 9);
      expect(lib.entryFor(show())!.anime.episodes, 10);
      expect(lib.entryFor(show())!.watched, 9);
    });

    test('remove then restore brings back progress and categories', () {
      final a = show();
      lib.add(a, LibraryStatus.watching);
      lib.setWatched(a, 4);
      lib.toggleCategory(a, 'Rewatch');
      final removed = lib.remove(a)!;
      expect(lib.entryFor(a), isNull);
      lib.restore(removed);
      expect(lib.entryFor(a)!.watched, 4);
      expect(lib.entryFor(a)!.categories, {'Rewatch'});
    });

    test('saves and loads back the same data', () async {
      final a = show(episodes: 7, airing: true);
      lib.add(a, LibraryStatus.watching);
      lib.setWatched(a, 3);
      await lib.load();
      final e = lib.entryFor(a)!;
      expect(e.watched, 3);
      expect(e.anime.airing, isTrue);
      expect(e.status, LibraryStatus.watching);
    });

    test('damaged save data never stops the app and is kept aside', () async {
      SharedPreferences.setMockInitialValues({'library': 'not json {'});
      await lib.load();
      expect(lib.all, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('library_unreadable'), 'not json {');
    });

    test('one bad entry is skipped, the rest load', () async {
      final good = {
        'anime': {'id': 5, 'title': 'Good', 'episodes': 3},
        'status': 'watching',
        'watched': 1,
      };
      SharedPreferences.setMockInitialValues({
        'library': jsonEncode([
          good,
          {'broken': true},
        ]),
      });
      await lib.load();
      expect(lib.all.single.anime.title, 'Good');
      expect(lib.skippedOnLoad, 1);
    });
  });
}
