import 'package:material_ui/material_ui.dart';

import '../data/anime.dart';
import '../engine/engine.dart';
import '../player/play_request.dart';
import '../widgets/note.dart';

/// Browser preview: chapters only open on the phone.
Future<void> openReader(
  BuildContext context, {
  required Anime anime,
  required String showKey,
  required SourceInfo source,
  required List<SourceEpisode> episodes,
  required int index,
  WatchEpisode? watch,
}) async {
  ScaffoldMessenger.of(context).note('Chapters open on the phone');
}
