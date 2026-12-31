import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/anime.dart';
import '../engine/repo_info.dart';

/// Everything the player needs to start.
class PlayList {
  const PlayList({
    required this.showKey,
    required this.source,
    required this.episodes,
    required this.index,
  });

  /// How the show is known in the library and in saved positions.
  final String showKey;
  final SourceInfo source;
  final List<SourceEpisode> episodes;
  final int index;
}

/// A second chance for an episode the source gave nothing for, once a list
/// that's being refreshed is here: the episode to ask for (its link may have
/// changed), or null when there's nothing new to try.
typedef SecondTry = Future<SourceEpisode?> Function();

/// Call it when asking for an episode, and what it gives when that failed.
typedef WatchEpisode = SecondTry Function(SourceEpisode episode);

/// An episode you asked to play. The player opens on it right away; whoever
/// made it finds the episode behind it, and says so with [found] or
/// [failed]. Once the player is [closed], nothing starts any more.
class PlayRequest extends ChangeNotifier {
  PlayRequest(this.anime, {this.label = '', this.overShowPage = false});

  /// For an episode that's known already.
  PlayRequest.ready(this.anime, PlayList list, {this.overShowPage = false})
    : label = '',
      _list = list;

  /// The show; may be filled in later when only its title was known.
  Anime anime;

  /// "Episode 5", until the source's own episode is here.
  final String label;

  /// The show's page is right under the player.
  final bool overShowPage;

  PlayList? _list;
  PlayList? get list => _list;

  /// What's happening, while you wait.
  String get status => _status;
  String _status = 'Getting ready…';

  /// Why it can't play.
  String? get problem => _problem;
  String? _problem;

  /// Asking again could help.
  bool get canRetry => _canRetry;
  bool _canRetry = true;

  /// The player is gone.
  bool get closed => _closed;
  bool _closed = false;

  /// The source's newer list of episodes, when one came in since.
  List<SourceEpisode>? get newer => _newer;
  List<SourceEpisode>? _newer;

  void update(List<SourceEpisode> episodes) {
    if (_closed || _list == null || identical(episodes, _newer)) return;
    if (_newer == null && identical(episodes, _list!.episodes)) return;
    _newer = episodes;
    notifyListeners();
  }

  /// Set when the episodes come from a list that may be out of date.
  WatchEpisode? watch;

  /// Why the list couldn't be refreshed, if it couldn't.
  String? Function()? refreshProblem;

  /// Done once the source has answered for the video (or won't be asked).
  Future<void> get answered => _answered.future;
  final _answered = Completer<void>();

  void answer() {
    if (!_answered.isCompleted) _answered.complete();
  }

  /// Looks for the episode again.
  VoidCallback? onRetry;

  bool get waiting => !_closed && _list == null && _problem == null;

  void waitingFor(String status) {
    if (!waiting || _status == status) return;
    _status = status;
    notifyListeners();
  }

  void found(PlayList list) {
    if (!waiting) return;
    _list = list;
    notifyListeners();
  }

  void failed(String problem, {bool canRetry = true}) {
    if (!waiting) return;
    _problem = problem;
    _canRetry = canRetry;
    notifyListeners();
  }

  void retry() {
    if (_closed || _problem == null) return;
    _problem = null;
    notifyListeners();
    onRetry?.call();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    answer();
    notifyListeners();
  }
}
