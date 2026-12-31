import 'dart:async';
import 'dart:io';

import 'package:anime_app/data/anime.dart';
import 'package:anime_app/data/backup.dart';
import 'package:anime_app/data/episode_finder.dart';
import 'package:anime_app/data/episode_lists.dart';
import 'package:anime_app/data/source_links.dart';
import 'package:anime_app/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

SourceInfo src(String id) => SourceInfo(
  key: 'mangayomi:$id',
  name: id,
  lang: 'en',
  version: '1',
  kind: 'Mangayomi',
  repoUrl: '',
  installed: true,
);

SourceLink linkTo(String source, [String url = '/show']) => SourceLink(
  sourceKey: 'mangayomi:$source',
  show: SourceShow(title: 'Show', url: url),
);

/// New objects each time, as a source gives them.
List<SourceEpisode> eps(int count, [String from = 'a']) => [
  for (var n = 1; n <= count; n++)
    SourceEpisode(url: '$from$n', name: 'Episode $n', number: n.toDouble()),
];

const show = Anime(
  id: 7,
  title: 'Show',
  color: Colors.red,
  episodes: 12,
  genres: [],
  description: '',
);

/// A source whose answers the test gives by hand.
class Answers {
  final asked = <(String, Completer<List<SourceEpisode>>)>[];

  Future<List<SourceEpisode>> call(
    SourceInfo source,
    SourceShow show, {
    int total = 0,
  }) {
    final c = Completer<List<SourceEpisode>>();
    asked.add((source.name, c));
    return c.future;
  }

  /// Waits until the source was asked [count] times.
  Future<void> wait(int count) => until(() => asked.length >= count);
}

Future<void> until(bool Function() done) async {
  for (var i = 0; !done(); i++) {
    if (i > 500) fail('Waited too long');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Waits for saves still under way: they run one after another.
Future<void> saved() => EpisodeLists.save(linkTo('one', '/last'), eps(1));

/// Lets answers be handled.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late Directory folder;
  late Answers answers;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('episode_lists');
    EpisodeLists.folder = folder;
    SharedPreferences.setMockInitialValues({});
    await SourceLinks.load();
    Engine.sources.value = SourcesState(installed: [src('one'), src('two')]);
    answers = Answers();
  });

  tearDown(() async {
    await saved();
    EpisodeLists.folder = null;
    await folder.delete(recursive: true);
  });

  EpisodeFinder open() {
    final f = EpisodeFinder(show, fetch: answers.call);
    addTearDown(f.dispose);
    return f;
  }

  /// Opens the show with [count] episodes saved, up to the refresh.
  Future<EpisodeFinder> openSaved(int count) async {
    SourceLinks.save('7', linkTo('one'));
    await EpisodeLists.save(linkTo('one'), eps(count));
    final f = open();
    await answers.wait(1);
    return f;
  }

  List<File> files() => folder.listSync().whereType<File>().toList();

  group('the finder', () {
    test('first time: waits for the source, then saves its list', () async {
      SourceLinks.save('7', linkTo('one'));
      final f = open();
      await answers.wait(1);
      expect(f.state, FinderState.loading);
      expect(f.refresh.value, ListRefresh.idle);
      answers.asked.single.$2.complete(eps(3));
      await until(() => f.state == FinderState.ready);
      await saved();
      expect(await EpisodeLists.read(linkTo('one')), hasLength(3));
    });

    test('shows the saved list first, then the new one', () async {
      final f = await openSaved(3);
      expect(f.state, FinderState.ready);
      expect(f.episodes, hasLength(3));
      expect(f.refresh.value, ListRefresh.running);

      var told = 0;
      int? whenIdle;
      f.addListener(() => told++);
      f.refresh.addListener(() => whenIdle = f.episodes.length);
      answers.asked.single.$2.complete(eps(4));
      await until(() => f.refresh.value == ListRefresh.idle);
      await settle();
      expect(f.episodes, hasLength(4));
      expect(whenIdle, 4, reason: 'the new list is there before idle');
      expect(told, 1);
      expect(await EpisodeLists.read(linkTo('one')), hasLength(4));
    });

    test('works while other kinds of sources are still starting', () async {
      Engine.sources.value = SourcesState(
        installed: [src('one')],
        loading: true,
      );
      final f = await openSaved(3);
      expect(f.state, FinderState.ready);
    });

    test('an unchanged refresh keeps the same list, silently', () async {
      final f = await openSaved(3);
      final before = f.episodes;
      var told = 0;
      f.addListener(() => told++);
      answers.asked.single.$2.complete(eps(3));
      await until(() => f.refresh.value == ListRefresh.idle);
      await settle();
      expect(identical(f.episodes, before), isTrue);
      expect(told, 0);
    });

    test('a failed refresh keeps the list; retry works', () async {
      final f = await openSaved(3);
      final before = f.episodes;
      answers.asked.single.$2.completeError(const RepoError('down'));
      await until(() => f.refresh.value == ListRefresh.failed);
      expect(f.state, FinderState.ready);
      expect(identical(f.episodes, before), isTrue);
      expect(f.refreshProblem, isNotNull);

      unawaited(f.retry());
      await answers.wait(2);
      expect(f.refresh.value, ListRefresh.running);
      expect(f.refreshProblem, isNull);
      expect(identical(f.episodes, before), isTrue);
      answers.asked[1].$2.complete(eps(4));
      await until(() => f.episodes.length == 4);
      expect(f.refresh.value, ListRefresh.idle);
    });

    test('an empty refresh keeps the list, also on the phone', () async {
      final f = await openSaved(3);
      answers.asked.single.$2.complete([]);
      await until(() => f.refresh.value == ListRefresh.failed);
      await settle();
      expect(f.state, FinderState.ready);
      expect(f.episodes, hasLength(3));
      expect(await EpisodeLists.read(linkTo('one')), hasLength(3));
    });

    test('the refresh lets a video go first', () async {
      SourceLinks.save('7', linkTo('one'));
      await EpisodeLists.save(linkTo('one'), eps(3));
      final video = Completer<void>();
      final f = open()..beforeRefresh = () => video.future;
      await until(() => f.state == FinderState.ready);
      await settle();
      expect(answers.asked, isEmpty);
      expect(f.refresh.value, ListRefresh.running);
      video.complete();
      await answers.wait(1);
      answers.asked.single.$2.complete(eps(4));
      await until(() => f.episodes.length == 4);
    });

    test('without a saved list, a failure still shows', () async {
      SourceLinks.save('7', linkTo('one'));
      final f = open();
      await answers.wait(1);
      answers.asked.single.$2.completeError(const RepoError('down'));
      await until(() => f.state == FinderState.failed);
      expect(f.refresh.value, ListRefresh.idle);
    });

    test('changing source mid-refresh: the old answer is ignored', () async {
      final f = await openSaved(3);
      unawaited(f.choose(src('two'), linkTo('two').show));
      expect(f.episodes, isEmpty, reason: 'the other source\'s list');
      expect(f.refresh.value, ListRefresh.idle);
      await answers.wait(2);
      answers.asked[1].$2.complete(eps(2, 'b'));
      await until(() => f.state == FinderState.ready);
      answers.asked[0].$2.complete(eps(9));
      await settle();
      expect(f.episodes.map((e) => e.url), ['b1', 'b2']);
      expect(f.link!.sourceKey, 'mangayomi:two');
      expect(SourceLinks.of('7')!.sourceKey, 'mangayomi:two');
      expect(await EpisodeLists.read(linkTo('one')), hasLength(3));
    });

    test('a chosen source with a saved list shows at once', () async {
      await EpisodeLists.save(linkTo('two'), eps(5, 'b'));
      final f = await openSaved(3);
      unawaited(f.choose(src('two'), linkTo('two').show));
      await answers.wait(2);
      expect(f.episodes, hasLength(5));
      answers.asked[1].$2.completeError(const RepoError('down'));
      await until(() => f.refresh.value == ListRefresh.failed);
      expect(f.episodes, hasLength(5));
      expect(SourceLinks.of('7')!.sourceKey, 'mangayomi:two');
    });

    test('closing the page mid-refresh still saves the answer', () async {
      SourceLinks.save('7', linkTo('one'));
      final f = EpisodeFinder(show, fetch: answers.call);
      await answers.wait(1);
      f.dispose();
      answers.asked.single.$2.complete(eps(3));
      await until(() => files().any((f) => !f.path.endsWith('.new')));
      await settle();
      expect(await EpisodeLists.read(linkTo('one')), hasLength(3));
    });
  });

  group('the saved lists', () {
    test('keep every field', () async {
      const full = SourceEpisode(
        url: 'u',
        name: 'Ch. 10.5 «é»',
        number: 10.5,
        thumbnail: 't',
        filler: true,
        group: 'Team',
      );
      const bare = SourceEpisode(url: 'v', name: '');
      await EpisodeLists.save(linkTo('one'), const [full, bare]);
      final back = await EpisodeLists.read(linkTo('one'));
      expect(EpisodeLists.same(back!, const [full, bare]), isTrue);
    });

    test('are apart per source and per show', () async {
      await EpisodeLists.save(linkTo('one'), eps(1));
      await EpisodeLists.save(linkTo('two'), eps(2));
      await EpisodeLists.save(linkTo('one', '/other'), eps(3));
      expect(await EpisodeLists.read(linkTo('one')), hasLength(1));
      expect(await EpisodeLists.read(linkTo('two')), hasLength(2));
      expect(await EpisodeLists.read(linkTo('one', '/other')), hasLength(3));
    });

    test('any changed field counts as changed', () {
      const e = SourceEpisode(url: 'u', name: 'n', number: 1);
      for (final other in const [
        SourceEpisode(url: 'x', name: 'n', number: 1),
        SourceEpisode(url: 'u', name: 'x', number: 1),
        SourceEpisode(url: 'u', name: 'n', number: 2),
        SourceEpisode(url: 'u', name: 'n', number: 1, thumbnail: 'x'),
        SourceEpisode(url: 'u', name: 'n', number: 1, filler: true),
        SourceEpisode(url: 'u', name: 'n', number: 1, group: 'x'),
      ]) {
        expect(EpisodeLists.same(const [e], [other]), isFalse);
      }
    });

    test('drop the show not opened for longest', () async {
      final start = DateTime(2026);
      for (var i = 0; i < EpisodeLists.maxShows; i++) {
        final before = {for (final f in files()) f.path};
        await EpisodeLists.save(linkTo('one', '/$i'), eps(1));
        files()
            .singleWhere((f) => !before.contains(f.path))
            .setLastModifiedSync(start.add(Duration(days: i)));
      }
      // Opened again, so no longer the oldest.
      await EpisodeLists.read(linkTo('one', '/0'));
      await EpisodeLists.save(linkTo('one', '/new'), eps(1));
      expect(files(), hasLength(EpisodeLists.maxShows));
      expect(await EpisodeLists.read(linkTo('one', '/0')), isNotNull);
      expect(await EpisodeLists.read(linkTo('one', '/1')), isNull);
      expect(await EpisodeLists.read(linkTo('one', '/2')), isNotNull);
      expect(await EpisodeLists.read(linkTo('one', '/new')), isNotNull);
    });

    test('a damaged file counts as not saved', () async {
      SourceLinks.save('7', linkTo('one'));
      await EpisodeLists.save(linkTo('one'), eps(3));
      for (final text in ['{"format":1,"epi', '[]', '{}', '']) {
        files().single.writeAsStringSync(text);
        expect(await EpisodeLists.read(linkTo('one')), isNull);
      }
      final f = open();
      await answers.wait(1);
      expect(f.state, FinderState.loading);
      answers.asked.single.$2.complete(eps(3));
      await until(() => f.state == FinderState.ready);
      await settle();
      expect(await EpisodeLists.read(linkTo('one')), hasLength(3));
    });

    test('are not in a backup', () {
      expect(Backup.includes('episode_lists'), isFalse);
    });
  });

  group('ofShow', () {
    test('gives the remembered source and its list', () async {
      expect(await EpisodeLists.ofShow('7'), isNull);
      SourceLinks.save('7', linkTo('one'));
      expect(await EpisodeLists.ofShow('7'), isNull);
      await EpisodeLists.save(linkTo('one'), eps(3));
      final saved = await EpisodeLists.ofShow('7');
      expect(saved!.link.sourceKey, 'mangayomi:one');
      expect(saved.episodes, hasLength(3));
    });

    test('nothing for an uninstalled source, but waits for loading', () async {
      SourceLinks.save('7', linkTo('one'));
      await EpisodeLists.save(linkTo('one'), eps(3));
      Engine.sources.value = SourcesState(installed: [src('two')]);
      expect(await EpisodeLists.ofShow('7'), isNull);
      Engine.sources.value = const SourcesState(loading: true);
      expect(await EpisodeLists.ofShow('7'), isNotNull);
    });
  });
}
