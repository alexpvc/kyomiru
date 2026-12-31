import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import 'anime.dart';
import 'episode_lists.dart';
import 'library.dart';
import 'matching.dart';
import 'source_links.dart';

enum FinderState {
  /// No engine (browser preview) or no installed sources.
  noSources,
  searching,
  loading,
  ready,

  /// Sources answered, but nothing was close enough to pick by itself.
  noMatch,
  failed,
}

/// What's happening behind a list that's already on screen.
enum ListRefresh {
  idle,

  /// The saved list is showing while the source is asked for the current one.
  running,

  /// The source didn't answer, or listed nothing; the saved list stays.
  failed,
}

typedef FetchEpisodes = Future<List<SourceEpisode>> Function(
  SourceInfo source,
  SourceShow show, {
  int total,
});

/// Waits for all [futures], but once one answer is [good] only [grace]
/// longer, so dead sources don't hold up a match. Missing answers are null.
Future<List<T?>> firstGood<T>(
  List<Future<T?>> futures, {
  required bool Function(T?) good,
  Duration grace = const Duration(milliseconds: 700),
}) {
  final results = List<T?>.filled(futures.length, null);
  final done = Completer<List<T?>>();
  var left = futures.length;
  Timer? timer;
  void finish() {
    timer?.cancel();
    if (!done.isCompleted) done.complete(results);
  }

  if (futures.isEmpty) finish();
  for (final (i, f) in futures.indexed) {
    f
        .then<void>((r) {
          if (done.isCompleted) return;
          results[i] = r;
          if (good(r)) timer ??= Timer(grace, finish);
        })
        .catchError((Object _) {})
        .whenComplete(() {
          if (--left == 0) finish();
        });
  }
  return done.future;
}

/// Finds a show's real episodes: uses the remembered source, or searches the
/// installed ones for the best match.
///
/// A show opened before is [FinderState.ready] at once with its saved list,
/// which is then refreshed in the background (see [refresh]).
class EpisodeFinder extends ChangeNotifier {
  EpisodeFinder(
    this.anime, {
    SourceLink? link,
    @visibleForTesting this._fetch = Engine.episodes,
  }) : _fixed = link {
    Engine.sources.addListener(_onSources);
    _onSources();
  }

  final Anime anime;

  /// Set when the show was opened from a source's own catalogue.
  final SourceLink? _fixed;

  final FetchEpisodes _fetch;

  static const _searchTimeout = Duration(seconds: 25);
  static const _detailTimeout = Duration(seconds: 40);

  FinderState state = FinderState.searching;
  SourceLink? link;
  List<SourceEpisode> episodes = const [];
  String? problem;

  /// The background refresh of a list that's already showing. Separate from
  /// this finder's own notifications, which only come when the list or the
  /// state changes: an unchanged refresh keeps the same [episodes] object and
  /// is only heard here. A changed list is in place before this turns idle.
  ValueListenable<ListRefresh> get refresh => _refresh;
  final _refresh = ValueNotifier(ListRefresh.idle);

  /// Asked before a list that's already showing is refreshed: the refresh
  /// waits for the answer, so an episode you're opening gets the source first.
  Future<void>? Function()? beforeRefresh;

  /// Why the last refresh failed, while [refresh] says so.
  String? refreshProblem;

  bool _started = false;
  bool _disposed = false;

  /// Bumped on every new lookup, so answers to an older one are ignored.
  int _generation = 0;

  String get _showKey => Library.keyOf(anime);

  SourceInfo? get source => link == null ? null : _installed(link!.sourceKey);

  static SourceInfo? _installed(String key) =>
      Engine.sources.value.installed.where((s) => s.key == key).firstOrNull;

  @override
  void dispose() {
    _disposed = true;
    Engine.sources.removeListener(_onSources);
    _refresh.dispose();
    super.dispose();
  }

  void _set(FinderState s, {String? problem}) {
    if (_disposed) return;
    state = s;
    this.problem = problem;
    notifyListeners();
  }

  void _setRefresh(ListRefresh r, {String? problem}) {
    if (_disposed) return;
    refreshProblem = problem;
    _refresh.value = r;
  }

  /// Starts once the installed sources are known.
  void _onSources() {
    if (_started) return;
    final s = Engine.sources.value;
    final mine = s.installedFor(manga: anime.manga);
    if (!Engine.supported || (mine.isEmpty && !s.loading)) {
      _set(FinderState.noSources);
      return;
    }
    // Sources load one kind after another; wait for all of them, unless the
    // remembered one is already there.
    final saved = _fixed ?? SourceLinks.of(_showKey);
    final savedReady = saved != null && _installed(saved.sourceKey) != null;
    if (s.loading && !savedReady) {
      _set(FinderState.searching);
      return;
    }
    _started = true;
    unawaited(_find(saved));
  }

  Future<void> retry() => _find(link ?? _fixed ?? SourceLinks.of(_showKey));

  /// You picked this match yourself; remember it.
  Future<void> choose(SourceInfo source, SourceShow show) {
    _started = true;
    return _load(
      SourceLink(sourceKey: source.key, show: show),
      ++_generation,
      chosen: true,
    );
  }

  Future<void> _find(SourceLink? saved) async {
    final generation = ++_generation;
    if (saved != null && _installed(saved.sourceKey) != null) {
      return _load(saved, generation);
    }
    link = null;
    _setRefresh(ListRefresh.idle);
    _set(FinderState.searching);

    final last = SourceLinks.lastSource(manga: anime.manga);
    final sources = [...Engine.sources.value.matchable(manga: anime.manga)]
      ..sort((a, b) => (b.key == last ? 1 : 0) - (a.key == last ? 1 : 0));
    final results = await firstGood([
      for (final s in sources) _bestOn(s),
    ], good: (r) => r != null && r.score >= autoMatchScore);
    if (_disposed || generation != _generation) return;

    SourceLink? best;
    var bestScore = 0;
    var answered = false;
    for (final (i, r) in results.indexed) {
      if (r == null) continue;
      answered = true;
      final show = r.show;
      // Strictly better, so on a tie the last used source wins.
      if (show != null && r.score > bestScore) {
        bestScore = r.score;
        best = SourceLink(sourceKey: sources[i].key, show: show);
      }
    }
    if (best != null && bestScore >= autoMatchScore) {
      return _load(best, generation);
    }
    _set(
      answered ? FinderState.noMatch : FinderState.failed,
      problem: answered ? null : 'Your sources didn\'t answer',
    );
  }

  /// The closest show on one source; null when the source failed.
  Future<({SourceShow? show, int score})?> _bestOn(SourceInfo source) async {
    final titles = [anime.title, ...anime.altTitles];
    SourceShow? best;
    var bestScore = 0;
    var answered = false;
    // One wording at a time, until something good turns up.
    for (final query in searchQueries(titles)) {
      try {
        final page = await Engine.search(
          source,
          query,
          1,
        ).timeout(_searchTimeout);
        answered = true;
        for (final show in page.shows) {
          final score = matchScore(show.title, titles);
          if (score > bestScore) {
            best = show;
            bestScore = score;
          }
        }
      } catch (e) {
        debugPrint('EpisodeFinder: ${source.name} failed ($e)');
      }
      if (bestScore >= autoMatchScore) break;
    }
    return answered ? (show: best, score: bestScore) : null;
  }

  /// Whether [key] is really gone, and not just slow or unable to start: its
  /// kind of source runs, without it.
  static bool _uninstalled(String key) {
    final kind = key.split(':').first;
    final installed = Engine.sources.value.installedFor(
      manga: key.startsWith('$kind:manga:'),
    );
    return installed.any((s) => s.key.startsWith('$kind:')) &&
        !installed.any((s) => s.key == key);
  }

  /// Keeps [l] as this show's source. It never replaces one you have for a
  /// source that's merely not there now, unless you chose it.
  void _remember(SourceLink l, {required bool chosen}) {
    final saved = SourceLinks.of(_showKey);
    if (chosen ||
        saved == null ||
        saved.sourceKey == l.sourceKey ||
        l == _fixed ||
        _uninstalled(saved.sourceKey)) {
      SourceLinks.save(_showKey, l);
    }
  }

  Future<void> _load(
    SourceLink l,
    int generation, {
    bool chosen = false,
  }) async {
    // Asked again for what's already showing: leave it there meanwhile.
    final showing =
        state == FinderState.ready &&
        episodes.isNotEmpty &&
        link?.sourceKey == l.sourceKey &&
        link?.show.url == l.show.url;
    link = l;
    if (!showing) {
      episodes = const [];
      _setRefresh(ListRefresh.idle);
      _set(FinderState.loading);
      if (_installed(l.sourceKey) != null) {
        final stored = await EpisodeLists.read(l);
        if (_disposed || generation != _generation) return;
        if (stored != null) episodes = stored;
      }
    }
    final kept = episodes.isNotEmpty;
    if (kept) {
      // It answered before, so your choice counts even if it's down now.
      if (chosen) _remember(l, chosen: true);
      _setRefresh(ListRefresh.running);
      if (!showing) _set(FinderState.ready);
      final wait = beforeRefresh?.call();
      if (wait != null) {
        await wait;
        if (_disposed || generation != _generation) return;
      }
    }
    try {
      final source = _installed(l.sourceKey);
      if (source == null) throw const RepoError('This source isn\'t installed');
      final found = await _fetch(
        source,
        l.show,
        total: anime.episodes,
      ).timeout(_detailTimeout);
      if (generation != _generation) return;
      final changed = !EpisodeLists.same(found, episodes);
      // Also when the page was closed meanwhile: it's there next time.
      if (changed) unawaited(EpisodeLists.save(l, found));
      if (_disposed) return;
      // Only a match that actually answered is worth remembering.
      _remember(l, chosen: chosen);
      if (kept && found.isEmpty) {
        _setRefresh(
          ListRefresh.failed,
          problem: 'The source listed no ${anime.unit}s this time',
        );
        return;
      }
      if (kept && !changed) {
        _setRefresh(ListRefresh.idle);
        return;
      }
      episodes = found;
      _setRefresh(ListRefresh.idle);
      _set(FinderState.ready);
    } catch (e) {
      if (_disposed || generation != _generation) return;
      if (kept) {
        _setRefresh(ListRefresh.failed, problem: sourceProblem(e));
      } else {
        _set(FinderState.failed, problem: sourceProblem(e));
      }
    }
  }
}
