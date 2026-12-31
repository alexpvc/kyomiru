import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import 'play_request.dart';

/// Browser preview: videos only play on the phone.
Future<void> openPlayer(BuildContext context, PlayRequest request) async {
  ScaffoldMessenger.of(context).note('Videos play on the phone');
  request.close();
}
