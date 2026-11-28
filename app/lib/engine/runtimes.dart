import 'dart:io';

import 'package:dartotsu_extension_bridge/Extensions/DownloadablePlugin.dart';
import 'package:dartotsu_extension_bridge/Settings/KvStore.dart';
import 'package:dartotsu_extension_bridge/dartotsu_extension_bridge.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The parts that run Aniyomi and CloudStream sources. They come inside the
/// app (our saved copies, see vendor/README.md), so nothing is downloaded
/// from, or can be changed by, the engine author's server.
class Runtimes {
  Runtimes._();

  /// Engine part id: our copy, and its version there.
  static const _bundled = {
    'aniyomi': ('assets/runtimes/aniyomiAndroid-plugin.apk', 31),
    'cloudstream': ('assets/runtimes/cloudStreamAndroid-plugin.apk', 27),
  };

  /// The engine would otherwise replace them with whatever its author
  /// published last.
  static void pin() => DownloadablePlugin.autoUpdateEnabled.value = false;

  /// Puts our copy in place when it's missing or older.
  static Future<void> prepare(Extension m) async {
    final plugin = m.plugin;
    final copy = _bundled[m.id];
    if (plugin == null || copy == null) return;
    final (asset, version) = copy;
    final versionKey = '${plugin.name}_version';
    final file = File(await plugin.getPath());
    if (await file.exists() && (getVal<int>(versionKey) ?? 0) >= version) {
      return;
    }
    final data = await rootBundle.load(asset);
    await file.parent.create(recursive: true);
    // Written aside first, so a crash can't leave half a file behind.
    final temp = File('${file.path}.new');
    await temp.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
    await temp.rename(file.path);
    setVal(versionKey, version);
    debugPrint('Runtimes: ${plugin.name} $version ready');
  }
}
