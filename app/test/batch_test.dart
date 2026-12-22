import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/episode_alerts.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/skip_times.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Anime show(String title, {int? id, bool manga = false}) => Anime(
  id: id,
  title: title,
  color: const Color(0xFF000000),
  episodes: 12,
  genres: const [],
  description: '',
  manga: manga,
);

void main() {
  group('skip times', () {
    const body = '''
{"found":true,"results":[
 {"interval":{"startTime":1300.5,"endTime":1390},"skipType":"ed","skipId":"b"},
 {"interval":{"startTime":90,"endTime":179.75},"skipType":"op","skipId":"a"},
 {"interval":{"startTime":5,"endTime":3},"skipType":"op","skipId":"bad"},
 {"interval":{"startTime":0,"endTime":30},"skipType":"mixed-op","skipId":"c"},
 {"interval":{"startTime":10,"endTime":20},"skipType":"weird","skipId":"d"}
],"message":"ok","statusCode":200}''';

    test('reads AniSkip answers', () {
      final spans = parseSkipTimes(body);
      expect(spans.map((s) => s.kind), [
        SkipKind.intro,
        SkipKind.intro,
        SkipKind.ending,
      ]);
      expect(spans[1].start, const Duration(seconds: 90));
      expect(spans[1].end, const Duration(milliseconds: 179750));
      expect(parseSkipTimes('{"found":false,"results":[]}'), isEmpty);
      expect(parseSkipTimes('not json'), isEmpty);
    });

    test('the button shows inside a part, not in its last second', () {
      final spans = parseSkipTimes(body);
      expect(spanAt(spans, const Duration(seconds: 100))?.kind, SkipKind.intro);
      expect(spanAt(spans, const Duration(seconds: 179)), isNull);
      expect(spanAt(spans, const Duration(seconds: 500)), isNull);
      expect(
        spanAt(spans, const Duration(seconds: 1350))?.kind.label,
        'Skip ending',
      );
    });

    // Real AniSkip answers for One Piece episode 1 (MAL 21). On a 24:38
    // video the length-matched answer puts the opening at 0:04–1:34 and the
    // ending in mid-episode; the song really plays from about 0:30 to 2:00.
    const length = Duration(milliseconds: 1477974);
    const matched = '''
{"found":true,"results":[
 {"interval":{"startTime":4.129,"endTime":94.129},"skipType":"op","skipId":"1","episodeLength":1484.783},
 {"interval":{"startTime":866.173,"endTime":956.173},"skipType":"ed","skipId":"2","episodeLength":1477.9}
]}''';
    const overall = '''
{"found":true,"results":[
 {"interval":{"startTime":28.783,"endTime":118.783},"skipType":"op","skipId":"3","episodeLength":1500.04},
 {"interval":{"startTime":1387.996,"endTime":1500},"skipType":"ed","skipId":"4","episodeLength":1500.146},
 {"interval":{"startTime":186.231,"endTime":276.231},"skipType":"mixed-op","skipId":"5","episodeLength":1439.98},
 {"interval":{"startTime":1401,"endTime":1435},"skipType":"mixed-ed","skipId":"6","episodeLength":1435.06},
 {"interval":{"startTime":132.773,"endTime":201.296},"skipType":"recap","skipId":"7","episodeLength":1444}
]}''';

    test('an ending in mid-episode is not plausible', () {
      final m = parseSkipTimes(matched);
      expect(m.first.videoLength, const Duration(milliseconds: 1484783));
      expect(plausibleSpan(m.first, length), isTrue);
      expect(plausibleSpan(m.last, length), isFalse);
      expect(trustworthy(m, length), isFalse);
      expect(trustworthy(const [], length), isFalse);
    });

    test('a suspect answer gives way to the most-voted times', () {
      final spans = chooseSkips(
        parseSkipTimes(matched),
        parseSkipTimes(overall),
        length,
      );
      // Entries from videos 35+ seconds shorter are left out, the ending
      // stops at the end of this video.
      expect(spans.map((s) => s.kind), [SkipKind.intro, SkipKind.ending]);
      expect(spans.first.end, const Duration(milliseconds: 118783));
      expect(spans.last.end, length);
      expect(spanAt(spans, const Duration(seconds: 20)), isNull);
      expect(spanAt(spans, const Duration(seconds: 98))?.kind, SkipKind.intro);
    });

    test('a sound answer is used as it is', () {
      final good = parseSkipTimes(overall).take(2).toList();
      final spans = chooseSkips(good, const [], const Duration(seconds: 1500));
      expect(spans, hasLength(2));
      expect(spans.first.start, const Duration(milliseconds: 28783));
    });

    test('overlapping parts keep the first one', () {
      final spans = chooseSkips(
        const [
          SkipSpan(
            SkipKind.recap,
            Duration(seconds: 50),
            Duration(seconds: 120),
          ),
          SkipSpan(
            SkipKind.intro,
            Duration(seconds: 10),
            Duration(seconds: 100),
          ),
          SkipSpan(
            SkipKind.ending,
            Duration(seconds: 1300),
            Duration(seconds: 1390),
          ),
        ],
        const [],
        const Duration(minutes: 24),
      );
      expect(spans.map((s) => s.kind), [SkipKind.intro, SkipKind.ending]);
    });

    test('odd episode numbers ask nothing', () async {
      for (final ep in [null, 0.0, 6.5]) {
        expect(
          await SkipTimes.find(
            aniListId: 1,
            episode: ep,
            length: const Duration(minutes: 24),
          ),
          isEmpty,
        );
      }
    });
  });

  test('alerts watch library Watching anime and the AniList list', () {
    final lib = [
      LibraryEntry(anime: show('A', id: 1), status: LibraryStatus.watching),
      LibraryEntry(anime: show('B', id: 2), status: LibraryStatus.planning),
      LibraryEntry(anime: show('C'), status: LibraryStatus.watching),
      LibraryEntry(
        anime: show('M', id: 4, manga: true),
        status: LibraryStatus.watching,
      ),
    ];
    const aniList = [AlertShow(3, 'D', null), AlertShow(1, 'A again', null)];
    final found = showsToWatch(lib, aniList);
    expect([for (final s in found) (s.id, s.title)], [(1, 'A'), (3, 'D')]);
    final many = [for (var i = 100; i < 300; i++) AlertShow(i, 'x', null)];
    expect(showsToWatch(const [], many), hasLength(100));
  });
}
