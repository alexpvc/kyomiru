import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import 'updates.dart';

/// "Kyomiru 0.1.3 is out" alerts. The checking runs in Android
/// (UpdateAlerts.kt), about once a day, even when the app is closed. Here the
/// switch is passed on, and a tapped alert comes back.
class UpdateAlerts {
  UpdateAlerts._();

  static const _channel = MethodChannel('animeapp/updates');

  /// Call once at startup.
  static void start() {
    AppSettings.updateAlerts.addListener(_send);
    _send();
  }

  static Future<void> _send() => _call('watch', AppSettings.updateAlerts.value);

  /// The update pop-up opened for [version]: its alert goes away, and there
  /// won't be another one about it.
  static Future<void> seen(String version, {bool sample = false}) =>
      _call('seen', {'version': version, 'sample': sample});

  /// Test builds: the alert for a made-up release, right away.
  static Future<void> sample() => _call('sample', {
    'tag': Release.sampleJson['tag_name'],
    'release': jsonEncode(Release.sampleJson),
  });

  static Future<void> _call(String method, Object? arguments) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Browser preview or tests: no alerts.
    } catch (e) {
      debugPrint('UpdateAlerts: $e');
    }
  }

  /// Calls [run] whenever an alert is tapped while the app is running.
  static void onOpen(void Function(UpdateOpen) run) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'open') return;
      final open = await takeOpen();
      if (open != null) run(open);
    });
  }

  /// The tapped alert, once; null when there's none.
  static Future<UpdateOpen?> takeOpen() async {
    try {
      return UpdateOpen.fromMap(await _channel.invokeMapMethod('takeOpen'));
    } catch (_) {
      return null; // browser preview or tests
    }
  }
}

/// What a tapped alert is about.
class UpdateOpen {
  const UpdateOpen(this.release, {this.sample = false});

  /// The release as the check found it, so the pop-up needs no second
  /// request. Null when that's lost or damaged: ask GitHub again.
  final Release? release;
  final bool sample;

  /// False once this version is installed: then there's nothing to show.
  bool get isNews {
    final latest = release?.version, mine = Updates.installed;
    return sample ||
        latest != null && mine != null && Updates.isNewer(latest, mine);
  }

  static UpdateOpen? fromMap(Map<String, dynamic>? m) {
    if (m == null) return null;
    Release? release;
    try {
      release = Release.fromJson(
        jsonDecode(m['release'] as String) as Map<String, dynamic>,
      );
    } catch (_) {}
    return UpdateOpen(release, sample: m['sample'] == true);
  }
}
