import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import '../data/anime.dart';
import '../engine/engine.dart';

/// Browser preview: videos only play on the phone.
Future<void> openPlayer(
  BuildContext context, {
  required Anime anime,
  required String showKey,
  required SourceInfo source,
  required List<SourceEpisode> episodes,
  required int index,
}) async {
  ScaffoldMessenger.of(context).note('Videos play on the phone');
}
