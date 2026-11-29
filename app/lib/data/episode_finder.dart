import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import 'anime.dart';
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
class EpisodeFinder extends ChangeNotifier {
  EpisodeFinder(this.anime, {SourceLink? link}) : _fixed = link {
    Engine.sources.addListener(_onSources);
    _onSources();
  }

  final Anime anime;

  /// Set when the show was opened from a source's own catalogue.
  final SourceLink? _fixed;

  static const _searchTimeout = Duration(seconds: 25);
  static const _detailTimeout = Duration(seconds: 40);

  FinderState state = FinderState.searching;
  SourceLink? link;
  List<SourceEpisode> episodes = const [];
  String? problem;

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
    super.dispose();
  }

  void _set(FinderState s, {String? problem}) {
    if (_disposed) return;
    state = s;
    this.problem = problem;
    notifyListeners();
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

  Future<void> _load(
    SourceLink l,
    int generation, {
    bool chosen = false,
  }) async {
    link = l;
    episodes = const [];
    _set(FinderState.loading);
    try {
      final source = _installed(l.sourceKey);
      if (source == null) throw const RepoError('This source isn\'t installed');
      final found = await Engine.episodes(
        source,
        l.show,
        total: anime.episodes,
      ).timeout(_detailTimeout);
      if (_disposed || generation != _generation) return;
      // Only a match that actually answered is worth remembering, and it
      // never replaces one you have for a source that's merely not there now.
      final saved = SourceLinks.of(_showKey);
      if (chosen ||
          saved == null ||
          saved.sourceKey == l.sourceKey ||
          l == _fixed ||
          _uninstalled(saved.sourceKey)) {
        SourceLinks.save(_showKey, l);
      }
      episodes = found;
      _set(FinderState.ready);
    } catch (e) {
      if (_disposed || generation != _generation) return;
      _set(FinderState.failed, problem: sourceProblem(e));
    }
  }
}
