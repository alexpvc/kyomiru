import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/repo_info.dart';
import 'ready_at_launch.dart';

/// One source's answer to a search across all of them.
class SourceResult {
  SourceResult(this.source);

  final SourceInfo source;
  bool loading = true;
  List<SourceShow> shows = const [];

  /// Set when the source failed.
  String? problem;

  bool get empty => !loading && problem == null && shows.isEmpty;
}

typedef SearchOne = Future<SourcePage> Function(
  SourceInfo source,
  String query,
  int page,
);

/// Searches every source at once. A slow or broken one never holds up the
/// others.
class SourceSearch extends ChangeNotifier {
  SourceSearch(this._search, {this.timeout = const Duration(seconds: 25)});

  final SearchOne _search;
  final Duration timeout;

  /// Sources asked at the same time.
  static const parallel = 4;

  String query = '';
  List<SourceResult> results = const [];

  bool _disposed = false;

  /// Bumped on every search, so answers to an older one are ignored.
  int _generation = 0;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> run(String text, List<SourceInfo> sources) async {
    final generation = ++_generation;
    if (text.isNotEmpty) ReadyAtLaunch.instance.leaveIt();
    query = text;
    results = [
      if (text.isNotEmpty)
        for (final s in sources) SourceResult(s),
    ];
    notifyListeners();
    final queue = [...results];
    Future<void> worker() async {
      while (queue.isNotEmpty && !_disposed && generation == _generation) {
        await _ask(queue.removeAt(0), generation);
      }
    }

    await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
  }

  Future<void> retry(SourceResult r) {
    r
      ..loading = true
      ..problem = null;
    notifyListeners();
    return _ask(r, _generation);
  }

  Future<void> _ask(SourceResult r, int generation) async {
    var shows = const <SourceShow>[];
    String? problem;
    try {
      final page = await _search(r.source, query, 1).timeout(timeout);
      shows = page.shows;
    } catch (e) {
      problem = sourceProblem(e);
    }
    if (_disposed || generation != _generation) return;
    r
      ..loading = false
      ..shows = shows
      ..problem = problem;
    notifyListeners();
  }
}
