import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Screen, sound and floating-window control, through MainActivity.kt.
/// Nothing here throws: a phone that refuses just doesn't do it.
class PlayerWindow {
  PlayerWindow._();

  static const _channel = MethodChannel('animeapp/window');

  static Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('PlayerWindow: $method failed ($e)');
      return null;
    }
  }

  /// [onPip] tells when the floating window opens or closes; [onToggle] when
  /// its play button is tapped. Null stops listening.
  static void listen({
    void Function(bool inPip)? onPip,
    VoidCallback? onToggle,
  }) {
    if (onPip == null && onToggle == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pip') onPip?.call(call.arguments == true);
      if (call.method == 'pipToggle') onToggle?.call();
    });
  }

  static Future<void> keepScreenOn(bool on) => _call('keepScreenOn', on);

  static Future<double> brightness() async =>
      await _call<double>('getBrightness') ?? 0.5;

  /// 0 to 1; null gives brightness back to Android.
  static Future<void> setBrightness(double? v) =>
      _call('setBrightness', v ?? -1.0);

  static Future<double> volume() async =>
      await _call<double>('getVolume') ?? 0.5;

  static Future<void> setVolume(double v) => _call('setVolume', v);

  static Future<bool> pipSupported() async =>
      await _call<bool>('pipSupported') ?? false;

  static Map<String, Object> _pip(bool playing, bool auto, int w, int h) => {
    'playing': playing,
    'auto': auto,
    'width': w,
    'height': h,
  };

  static Future<void> setPip({
    required bool playing,
    required bool auto,
    int width = 16,
    int height = 9,
  }) => _call('setPip', _pip(playing, auto, width, height));

  static Future<bool> enterPip({
    required bool playing,
    int width = 16,
    int height = 9,
  }) async =>
      await _call<bool>('enterPip', _pip(playing, true, width, height)) ??
      false;
}
