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
    notifyListeners();
  }
}
