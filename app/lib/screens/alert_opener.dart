import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/anime.dart';
import '../data/episode_alerts.dart';
import '../data/history.dart' show episodeName;
import '../data/update_alerts.dart';
import '../player/player.dart';
import '../widgets/update_dialog.dart';
import 'detail_screen.dart';

/// Opens what a new-episode alert asks for: the show's page, and from its
/// Watch button the episode too. When no source has that episode yet, you
/// stay on the show's page. Opening never marks anything as watched.
///
/// Also opens the update pop-up from a "Kyomiru is out" alert.
class AlertOpener {
  AlertOpener._();

  /// The app's navigator, so an alert can open a page from anywhere.
  static final navigator = GlobalKey<NavigatorState>();

  /// Bumped per tap: the last alert you tapped wins.
  static int _tap = 0;

  /// Call once at startup, with the alert that started the app, if one did.
  static void start(AlertOpen? first, {UpdateOpen? update}) {
    EpisodeAlerts.onOpen((open) => unawaited(show(open)));
    UpdateAlerts.onOpen((open) => unawaited(showUpdate(open)));
    if (first != null) unawaited(show(first));
    if (update != null) unawaited(showUpdate(update));
  }

  static Future<void> show(AlertOpen open) async {
    final tap = ++_tap;
    final episode = open.episode;
    if (episode != null) {
      final nav = await _home(tap);
      unawaited(
        nav?.push(
          MaterialPageRoute<void>(
            builder: (_) => _AlertEpisode(open: open, episode: episode),
          ),
        ),
      );
      return;
    }
    final anime = await EpisodeAlerts.showFor(open);
    final nav = await _home(tap);
    if (nav == null) return;
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => DetailScreen(anime: anime)),
      ),
    );
  }

  /// The pop-up with what's new, whatever the 12 hours between checks or
  /// "Remind me later" say: you asked for it.
  static Future<void> showUpdate(UpdateOpen open) async {
    if (UpdateDialog.isOpen) return; // already there, maybe downloading
    final context = (await _home(++_tap))?.context;
    if (context == null || !context.mounted) return;
    final release = open.release;
    if (release == null) {
      await UpdateDialog.checkNow(context);
    } else if (open.isNews) {
      await UpdateDialog.show(context, release, sample: open.sample);
    }
  }

  /// Closes what's open and gives the navigator, or null when a later [tap]
  /// took over.
  static Future<NavigatorState?> _home(int tap) async {
    // On a cold start the first frame can come before the window has a size.
    for (var i = 0; i < 100 && !_ready; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (tap != _tap || !_ready) return null;
    final nav = navigator.currentState!;
    if (nav.canPop()) {
      // Close what's open first; a video has to stop and let go of the
      // screen before the next one can start.
      nav.popUntil((r) => r.isFirst);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (tap != _tap || !nav.mounted) return null;
    }
    return nav;
  }

  static bool get _ready {
    final context = navigator.currentContext;
    return context != null &&
        navigator.currentState != null &&
        !(MediaQuery.maybeSizeOf(context)?.isEmpty ?? true);
  }
}

/// The page under an alert's Watch button. The player opens over it at once,
/// with the title and cover the alert knew; the show itself may have to be
/// looked up first.
class _AlertEpisode extends StatefulWidget {
  const _AlertEpisode({required this.open, required this.episode});

  final AlertOpen open;
  final int episode;

  @override
  State<_AlertEpisode> createState() => _AlertEpisodeState();
}

class _AlertEpisodeState extends State<_AlertEpisode> {
  late final _request = PlayRequest(
    EpisodeAlerts.fromAlert(widget.open),
    label: episodeName('', widget.episode.toDouble()),
    overShowPage: true,
  );
  Anime? _anime;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(openPlayer(context, _request));
    });
    EpisodeAlerts.showFor(widget.open).then((anime) {
      if (mounted) setState(() => _anime = anime);
    });
  }

  @override
  Widget build(BuildContext context) {
    final anime = _anime;
    if (anime == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.open.title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return DetailScreen(
      anime: anime,
      play: (number: widget.episode.toDouble(), url: null),
      request: _request,
    );
  }
}
