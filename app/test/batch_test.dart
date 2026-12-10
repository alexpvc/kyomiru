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
    expect(showsToWatch(lib, {3: 'D', 1: 'A again'}), {1: 'A', 3: 'D'});
    final many = {for (var i = 100; i < 300; i++) i: 'x'};
    expect(showsToWatch(const [], many), hasLength(100));
  });
}
