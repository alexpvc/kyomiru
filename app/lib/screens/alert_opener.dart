import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/episode_alerts.dart';
import 'detail_screen.dart';

/// Opens what a new-episode alert asks for: the show's page, and from its
/// Watch button the episode too. When no source has that episode yet, you
/// stay on the show's page. Opening never marks anything as watched.
class AlertOpener {
  AlertOpener._();

  /// The app's navigator, so an alert can open a page from anywhere.
  static final navigator = GlobalKey<NavigatorState>();

  /// Bumped per tap: the last alert you tapped wins.
  static int _tap = 0;

  /// Call once at startup, with the alert that started the app, if one did.
  static void start(AlertOpen? first) {
    EpisodeAlerts.onOpen((open) => unawaited(show(open)));
    if (first != null) unawaited(show(first));
  }

  static Future<void> show(AlertOpen open) async {
    final tap = ++_tap;
    final anime = await EpisodeAlerts.showFor(open);
    // On a cold start the first frame can come before the window has a size.
    for (var i = 0; i < 100 && !_ready; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (tap != _tap || !_ready) return;
    final nav = navigator.currentState!;
    if (nav.canPop()) {
      // Close what's open first; a video has to stop and let go of the
      // screen before the next one can start.
      nav.popUntil((r) => r.isFirst);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (tap != _tap || !nav.mounted) return;
    }
    final episode = open.episode;
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => DetailScreen(
            anime: anime,
            play: episode == null
                ? null
                : (number: episode.toDouble(), url: null),
          ),
        ),
      ),
    );
  }

  static bool get _ready {
    final context = navigator.currentContext;
    return context != null &&
        navigator.currentState != null &&
        !(MediaQuery.maybeSizeOf(context)?.isEmpty ?? true);
  }
}
