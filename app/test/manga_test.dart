import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/anilist.dart';
import 'package:anime_app/data/anilist_account.dart';
import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/downloads.dart';
import 'package:anime_app/data/history.dart';
import 'package:anime_app/data/library.dart';
import 'package:anime_app/data/playback.dart';
import 'package:anime_app/data/reading.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/engine/downloader_stub.dart';
import 'package:anime_app/engine/repo_info.dart';
import 'package:anime_app/reader/page_store.dart';
import 'package:anime_app/reader/page_view.dart';
import 'package:anime_app/reader/reader_native.dart';
import 'package:anime_app/reader/strip_view.dart';
import 'package:anime_app/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Anime manga({int? id = 50, int chapters = 0, String? country = 'JP'}) => Anime(
  id: id,
  title: 'Book',
  color: const Color(0xFF336699),
  episodes: chapters,
  airing: chapters == 0,
  genres: const ['Drama'],
  description: 'A story',
  manga: true,
  country: country,
);

SourceEpisode ch(double? n, {String group = '', String? url}) => SourceEpisode(
  url: url ?? 'c$n$group',
  name: 'Chapter $n',
  number: n,
  group: group,
);

SourceInfo src(String name, {bool isManga = true}) => SourceInfo(
  key: 'aniyomi:${isManga ? 'manga:' : ''}$name',
  name: name,
  lang: 'en',
  version: '1',
  kind: 'Aniyomi',
  repoUrl: '',
  installed: true,
  manga: isManga,
);

Future<void> fresh() async {
  SharedPreferences.setMockInitialValues({});
  await AppSettings.load();
  AppSettings.manga.value = false;
  await Library.instance.load();
  await AniListAccount.instance.load();
  await SourceLinks.load();
  await Playback.load();
  await Reading.load();
  await History.instance.load();
  Downloads.instance = Downloads(PhoneDownloader());
}

/// Pages that are already there, all one shape.
class FakeStore extends PageStore {
  FakeStore({this.width = 800, this.height = 1200, this.broken = const {}})
    : super(Directory('none'), (_) async => Uint8List(0));

  final int width;
  final int height;
  final Set<int> broken;
  final asked = <String>[];

  @override
  Future<PageFile> get(
    String key,
    SourcePageImage page, {
    bool urgent = false,
  }) async {
    asked.add(page.url);
    if (broken.contains(int.parse(key.split('_').last))) {
      throw const RepoError('HTTP error 404');
    }
    return PageFile([PagePiece(File('none/$key'), width, height)]);
  }
}

Future<Uint8List> png(int w, int h) async {
  final r = ui.PictureRecorder();
  Canvas(r).drawColor(const Color(0xFF112233), BlendMode.src);
  final image = await r.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  setUp(fresh);

  group('numbers and names', () {
    test('finds a chapter number in a name', () {
      expect(chapterNumberIn('Vol.2 Ch.12.5 - Rain'), 12.5);
      expect(chapterNumberIn('Chapter 7'), 7);
      expect(chapterNumberIn('chapter.103: Home'), 103);
      expect(chapterNumberIn('#3 Start'), 3);
      expect(chapterNumberIn('48'), 48);
      expect(chapterNumberIn('Prologue'), isNull);
      expect(chapterNumberIn('Extra: a day off'), isNull);
    });

    test('says chapter, not episode', () {
      expect(episodeName('', 4, manga: true), 'Chapter 4');
      expect(episodeName('Prologue', null, manga: true), 'Prologue');
      expect(manga(chapters: 12).episodeLabel, '12 chapters');
      expect(manga().episodeLabel, 'Ongoing');
    });
  });

  test('finding a source by name, language or kind', () {
    final all = [src('MangaDex'), src('Weeb Central')];
    List<String> find(String t) => [
      for (final s in sourcesMatching(all, t)) s.name,
    ];
    expect(find(''), hasLength(2));
    expect(find(' dex '), ['MangaDex']);
    expect(find('central english'), ['Weeb Central']);
    expect(find('aniyomi'), hasLength(2));
    expect(find('nothing'), isEmpty);
  });

  group('next chapter', () {
    test('skips the same chapter from another group', () {
      final list = [
        ch(1, group: 'A'),
        ch(1, group: 'B'),
        ch(2, group: 'B'),
        ch(2, group: 'A'),
        ch(3, group: 'A'),
      ];
      expect(neighbourChapter(list, 0, 1), 3);
      expect(neighbourChapter(list, 1, 1), 2);
      expect(neighbourChapter(list, 4, -1), 3);
      expect(neighbourChapter(list, 4, 1), isNull);
      expect(neighbourChapter(list, 0, -1), isNull);
    });

    test('takes another group when yours stopped', () {
      final list = [ch(1, group: 'A'), ch(2, group: 'B'), ch(3, group: 'A')];
      expect(neighbourChapter(list, 0, 1), 1);
    });

    test('works without numbers', () {
      final list = [ch(null, url: 'a'), ch(null, url: 'b')];
      expect(neighbourChapter(list, 0, 1), 1);
    });
  });

  group('reading mode', () {
    test('follows the country, then the shape, then your choice', () {
      expect(Reading.autoMode(manga()), ReadingMode.rightToLeft);
      expect(Reading.autoMode(manga(country: 'KR')), ReadingMode.strip);
      expect(
        Reading.autoMode(manga(country: null), pageShape: 5),
        ReadingMode.strip,
      );
      AppSettings.readingMode = 'leftToRight';
      expect(Reading.modeFor('50', manga()), ReadingMode.leftToRight);
      Reading.chooseMode('50', ReadingMode.strip);
      expect(Reading.modeFor('50', manga()), ReadingMode.strip);
      Reading.chooseMode('50', null);
      expect(Reading.modeFor('50', manga()), ReadingMode.leftToRight);
    });

    test('is remembered', () async {
      Reading.chooseMode('50', ReadingMode.strip);
      Reading.save('50', ch(3), 4, 20);
      await Reading.load();
      expect(Reading.chosenMode('50'), ReadingMode.strip);
      expect(Reading.of('50', ch(3))?.page, 4);
    });

    test('first and last page are not kept', () {
      Reading.save('50', ch(3), 4, 20);
      Reading.save('50', ch(3), 19, 20);
      expect(Reading.of('50', ch(3)), isNull);
      Reading.save('50', ch(3), 0, 20);
      expect(Reading.of('50', ch(3)), isNull);
    });
  });

  group('anime and manga stay apart', () {
    test('with the same title', () {
      final a = Anime.fromJson({'title': 'Book'});
      final m = manga(id: null);
      expect(Library.keyOf(a), isNot(Library.keyOf(m)));
      Library.instance
        ..add(a, LibraryStatus.watching)
        ..add(m, LibraryStatus.watching);
      expect(Library.instance.kind(manga: true).single.anime.manga, isTrue);
      expect(Library.instance.kind(manga: false).single.anime.manga, isFalse);
    });

    test('old library keys have not changed', () {
      expect(Library.keyOf(Anime.fromJson({'title': 'Book'})), 'title:Book');
    });

    test('sources', () {
      final state = SourcesState(
        installed: [src('A', isManga: false), src('M')],
      );
      expect(state.visible(adult: true).single.name, 'A');
      expect(state.visible(adult: true, manga: true).single.name, 'M');
      expect(state.matchable(manga: true).single.name, 'M');
    });

    test('the last used source', () {
      SourceLink link(SourceInfo s) => SourceLink(
        sourceKey: s.key,
        show: const SourceShow(title: 'Book', url: 'u'),
      );
      SourceLinks.save('1', link(src('A', isManga: false)));
      SourceLinks.save('2', link(src('M')));
      expect(SourceLinks.lastSource(), 'aniyomi:A');
      expect(SourceLinks.lastSource(manga: true), 'aniyomi:manga:M');
    });

    test('history', () async {
      History.instance.recordPage(manga(), ch(2), 3, 10, flush: true);
      final item = History.instance.kind(manga: true).single;
      expect(item.label, 'Chapter 2');
      expect(item.finished, isFalse);
      expect(item.fraction, closeTo(0.4, 0.001));
      expect(History.instance.kind(manga: false), isEmpty);
      await History.instance.load();
      expect(History.instance.items.single.page, 3);
      History.instance.clear();
      expect(History.instance.items, hasLength(1));
      History.instance.clear(manga: true);
      expect(History.instance.items, isEmpty);
    });

    test('continue reading', () {
      History.instance.recordPage(manga(), ch(2), 3, 10);
      var next = continueWatching(History.instance.items, const []).single;
      expect(next.label, 'Chapter 2 · 6 pages left');
      History.instance.recordPage(manga(), ch(2), 9, 10);
      next = continueWatching(History.instance.items, const []).single;
      expect(next.label, 'Chapter 3');
    });

    test('AniList manga', () {
      final a = AniList.toAnime({
        'id': 7,
        'type': 'MANGA',
        'chapters': 40,
        'countryOfOrigin': 'KR',
        'title': {'english': null, 'romaji': 'Book'},
        'coverImage': {'extraLarge': null, 'color': null},
        'status': 'FINISHED',
      });
      expect((a.manga, a.episodes, a.country), (true, 40, 'KR'));
      expect(Anime.fromJson(a.toJson()).manga, isTrue);
      expect(a.withWatched(3).manga, isTrue);
    });
  });

  group('page store', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('pages'));
    tearDown(() => dir.deleteSync(recursive: true));

    testWidgets('downloads once, keeps it, tries again after a failure', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final picture = await png(40, 60);
        var calls = 0;
        var fail = true;
        Future<Uint8List> fetch(SourcePageImage p) async {
          calls++;
          if (fail) throw const RepoError('HTTP error 500');
          return picture;
        }

        const page = SourcePageImage(url: 'u');
        var store = PageStore(dir, fetch);
        await expectLater(store.get('k', page), throwsA(isA<RepoError>()));
        expect(calls, 3);
        fail = false;
        calls = 0;
        final f = await store.get('k', page);
        expect((f.pieces.single.width, f.pieces.single.height), (40, 60));
        expect(f.shape, 1.5);
        await store.get('k', page);
        expect(calls, 1);
        // After a restart it's still there.
        store = PageStore(dir, fetch);
        await store.get('k', page);
        expect(calls, 1);
      });
    });

    testWidgets('something that is not a picture is an error', (tester) async {
      await tester.runAsync(() async {
        final store = PageStore(dir, (_) async => utf8.encode('<html>'));
        await expectLater(
          store.get('k', const SourcePageImage(url: 'u')),
          throwsA(isA<RepoError>()),
        );
      });
    });

    testWidgets('clears old pages', (tester) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 10; i++) {
          File('${dir.path}/p$i')
            ..writeAsBytesSync(Uint8List(100))
            ..setLastModifiedSync(DateTime(2026, 1, 1 + i));
        }
        await PageStore(dir, (_) async => Uint8List(0), maxBytes: 600).prune();
        final left = dir.listSync().map((f) => f.path).toList();
        expect(left.length, 4);
        expect(left.every((p) => !p.endsWith('p0')), isTrue);
      });
    });

    test('a page keeps its name', () {
      final a = PageStore.keyOf(src('M'), ch(1), 0);
      expect(PageStore.keyOf(src('M'), ch(1), 0), a);
      expect(PageStore.keyOf(src('M'), ch(2), 0), isNot(a));
      expect(PageStore.keyOf(src('N'), ch(1), 0), isNot(a));
    });
  });

  testWidgets('long strip: a page loading above the screen does not move it', (
    tester,
  ) async {
    final waits = [for (var i = 0; i < 6; i++) Completer<PageFile>()];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StripView(
            count: 6,
            start: 0,
            file: (i) => waits[i].future,
            end: const SizedBox(),
            onPage: (_) {},
            onTap: () {},
            onMove: () {},
            onPastEnd: () {},
          ),
        ),
      ),
    );
    Finder page(int i) => find.byWidgetPredicate(
      (w) => w is PagePicture && w.page == i,
      skipOffstage: false,
    );
    // Scrolled past page 1 while it was still loading.
    tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position
        .jumpTo(1100);
    await tester.pump();
    var top = tester.getTopLeft(page(1)).dy;
    expect(tester.getBottomLeft(page(0)).dy, lessThan(0));
    // It turns out to be a tall manhwa page.
    waits[0].complete(PageFile([PagePiece(File('none/0'), 100, 500)]));
    await tester.pump();
    await tester.pump();
    expect(tester.getTopLeft(page(1)).dy, moreOrLessEquals(top));
    expect(tester.getSize(page(0)).height, moreOrLessEquals(720 * 5.0));
    // A page below the screen just grows.
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    scroll.position.jumpTo(scroll.position.pixels + 300);
    await tester.pump();
    top = tester.getTopLeft(page(1)).dy;
    final third = tester.getTopLeft(page(2)).dy;
    waits[2].complete(PageFile([PagePiece(File('none/2'), 100, 300)]));
    await tester.pump();
    await tester.pump();
    expect(tester.getTopLeft(page(1)).dy, moreOrLessEquals(top));
    expect(tester.getTopLeft(page(2)).dy, moreOrLessEquals(third));
  });

  group('long strip: double tap', () {
    // Six pages of 720 x 1440 on an 800 x 600 screen.
    final seen = <int>[];
    Finder page(int i) => find.byWidgetPredicate(
      (w) => w is PagePicture && w.page == i,
      skipOffstage: false,
    );
    const card = Key('end card');
    ScrollPosition scroll(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position;

    Future<void> strip(WidgetTester tester, {int start = 0}) async {
      seen.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StripView(
              count: 6,
              start: start,
              file: (i) async =>
                  PageFile([PagePiece(File('none/$i'), 100, 200)]),
              end: const SizedBox.expand(key: card),
              onPage: seen.add,
              onTap: () {},
              onMove: () {},
              onPastEnd: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    /// Double taps and calls [frame] after every frame until it settles.
    Future<void> doubleTap(
      WidgetTester tester,
      Offset at,
      void Function() frame,
    ) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(at);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final p = scroll(tester);
        expect(
          p.pixels,
          inInclusiveRange(p.minScrollExtent - 0.01, p.maxScrollExtent + 0.01),
          reason: 'frame $i is outside the strip',
        );
        frame();
      }
    }

    Future<void> toEnd(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
        await tester.pump();
      }
    }

    double width(WidgetTester tester, Finder f) => tester.getRect(f).width;

    testWidgets('at the top shows no gap', (tester) async {
      await strip(tester);
      const at = Offset(400, 500);
      void noGap() =>
          expect(tester.getTopLeft(page(0)).dy, lessThanOrEqualTo(0.01));
      await doubleTap(tester, at, noGap);
      expect(width(tester, page(0)), moreOrLessEquals(1440));
      // Back to the very top while zoomed in, then out.
      scroll(tester).jumpTo(0);
      await tester.pump();
      await doubleTap(tester, at, noGap);
      expect(width(tester, page(0)), moreOrLessEquals(720));
      expect(tester.getTopLeft(page(0)).dy, moreOrLessEquals(0));
    });

    testWidgets('at the end shows no gap', (tester) async {
      await strip(tester);
      await toEnd(tester);
      void noGap() => expect(
        tester.getBottomLeft(find.byKey(card)).dy,
        greaterThanOrEqualTo(599.99),
      );
      for (final y in [590.0, 300.0, 20.0]) {
        await doubleTap(tester, Offset(400, y), noGap);
        expect(scroll(tester).viewportDimension, moreOrLessEquals(300));
        await toEnd(tester);
        await doubleTap(tester, Offset(400, y), noGap);
        expect(scroll(tester).viewportDimension, moreOrLessEquals(600));
        await toEnd(tester);
      }
    });

    testWidgets('keeps the tapped spot still, in every frame', (tester) async {
      await strip(tester, start: 2);
      scroll(tester).jumpTo(500);
      await tester.pump();
      const at = Offset(300, 450);
      double spot() {
        final r = tester.getRect(page(2));
        return (at.dy - r.top) / r.height;
      }

      final before = spot();
      for (var i = 0; i < 2; i++) {
        await doubleTap(
          tester,
          at,
          () => expect(spot(), moreOrLessEquals(before, epsilon: 0.001)),
        );
      }
    });

    testWidgets('near the end the tapped spot stays too', (tester) async {
      await strip(tester);
      await toEnd(tester);
      const at = Offset(300, 100);
      double spot() {
        final r = tester.getRect(page(5));
        return (at.dy - r.top) / r.height;
      }

      final before = spot();
      await doubleTap(
        tester,
        at,
        () => expect(spot(), moreOrLessEquals(before, epsilon: 0.001)),
      );
      expect(width(tester, page(5)), moreOrLessEquals(1440));
    });

    testWidgets('does not mark the last page while it is off screen', (
      tester,
    ) async {
      await strip(tester);
      await toEnd(tester);
      for (final y in [20.0, 300.0, 590.0]) {
        await toEnd(tester);
        scroll(tester).jumpTo(scroll(tester).maxScrollExtent - 420 - 1500);
        await tester.pump();
        seen.clear();
        for (var i = 0; i < 2; i++) {
          await doubleTap(tester, Offset(400, y), () {});
        }
        expect(seen, isNotEmpty);
        expect(seen, everyElement(4), reason: 'tapped at $y');
      }
    });
  });

  group('reader', () {
    Future<FakeStore> open(
      WidgetTester tester, {
      Anime? anime,
      int pages = 5,
      FakeStore? store,
      List<SourceEpisode>? chapters,
      int index = 0,
      bool empty = false,
    }) async {
      final s = store ?? FakeStore();
      final a = anime ?? manga();
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(const Color(0xFFF2A541), Brightness.dark),
          home: ReaderScreen(
            anime: a,
            showKey: Library.keyOf(a),
            source: src('M'),
            chapters: chapters ?? [ch(1), ch(2)],
            index: index,
            store: s,
            findPages: (_, c) async => [
              if (!empty)
                for (var i = 0; i < pages; i++)
                  SourcePageImage(url: '${c.url}/$i'),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return s;
    }

    Future<void> tapAt(WidgetTester tester, double x) async {
      await tester.tapAt(Offset(x, 400));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('right to left: the left side turns forward', (tester) async {
      await open(tester);
      expect(find.text('1 / 5'), findsOneWidget);
      await tapAt(tester, 20);
      expect(find.text('2 / 5'), findsOneWidget);
      await tapAt(tester, 380);
      expect(find.text('1 / 5'), findsOneWidget);
    });

    testWidgets('left to right: the other way around', (tester) async {
      Reading.chooseMode('50', ReadingMode.leftToRight);
      await open(tester);
      await tapAt(tester, 380);
      expect(find.text('2 / 5'), findsOneWidget);
    });

    testWidgets('the last page marks the chapter read, then the next opens', (
      tester,
    ) async {
      await open(tester);
      for (var i = 0; i < 3; i++) {
        await tapAt(tester, 20);
      }
      expect(Library.instance.entryFor(manga()), isNull);
      await tapAt(tester, 20);
      expect(Library.instance.entryFor(manga())!.watched, 1);
      expect(History.instance.items.single.finished, isTrue);
      await tapAt(tester, 20);
      expect(find.text('Next: Chapter 2'), findsOneWidget);
      await tapAt(tester, 20);
      await tester.pump();
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.text('Chapter 2.0'), findsOneWidget);
    });

    testWidgets('going back from the first page opens the one before', (
      tester,
    ) async {
      await open(tester, index: 1);
      await tapAt(tester, 380);
      await tester.pump();
      await tester.pump();
      expect(find.text('5 / 5'), findsOneWidget);
      expect(find.text('Chapter 1.0'), findsOneWidget);
    });

    testWidgets('a quick look is not reading', (tester) async {
      await open(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(History.instance.items, isEmpty);
    });

    testWidgets('opens where you stopped', (tester) async {
      Reading.save('50', ch(1), 2, 5);
      await open(tester);
      expect(find.text('3 / 5'), findsOneWidget);
    });

    testWidgets('a chapter outside the known count marks nothing', (
      tester,
    ) async {
      final a = manga(chapters: 3);
      await open(tester, anime: a, chapters: [ch(9)], pages: 2);
      await tapAt(tester, 20);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(Library.instance.entryFor(a), isNull);
    });

    testWidgets('no pages says so', (tester) async {
      await open(tester, empty: true);
      expect(find.text('M gave no pages'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('a broken page can be tried again', (tester) async {
      await open(tester, store: FakeStore(broken: {0}));
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('Page 1:'), findsOneWidget);
    });

    testWidgets('long strip scrolls through the pages to the end', (
      tester,
    ) async {
      await open(tester, anime: manga(country: 'KR'));
      expect(find.byType(CustomScrollView), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('2 / 5'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
      }
      expect(find.text('5 / 5'), findsOneWidget);
      expect(Library.instance.entryFor(manga())!.watched, 1);
      expect(find.text('Next: Chapter 2'), findsOneWidget);
    });

    testWidgets('long strip: pulling past the end opens the next', (
      tester,
    ) async {
      await open(tester, anime: manga(country: 'KR'), pages: 1);
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
      }
      await tester.pump();
      await tester.pump();
      expect(find.text('Chapter 2.0'), findsOneWidget);
    });

    testWidgets('long strip opens where you stopped, and scrolls back up', (
      tester,
    ) async {
      Reading.save('50', ch(1), 3, 5);
      await open(tester, anime: manga(country: 'KR'));
      expect(find.text('4 / 5'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('3 / 5'), findsOneWidget);
    });

    testWidgets('very tall pages switch to long strip by themselves', (
      tester,
    ) async {
      await open(
        tester,
        anime: manga(country: null),
        store: FakeStore(height: 6000),
      );
      await tester.pump();
      expect(find.byType(CustomScrollView), findsOneWidget);
    });

    testWidgets('double tap zooms, and the sides no longer turn', (
      tester,
    ) async {
      await open(tester);
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(const Offset(200, 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapAt(tester, 20);
      expect(find.text('1 / 5'), findsOneWidget);
    });
  });
}
