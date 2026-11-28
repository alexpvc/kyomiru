import 'dart:io';

import 'package:dartotsu_extension_bridge/dartotsu_extension_bridge.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// The network the extension engine uses for every request: one shared
/// HTTPS-capable client plus a small cookie jar.
///
/// The engine needs the app to provide this. Without it, it falls back to an
/// internal client that can't open https:// links, so no repo would load.
class AppNetwork extends BridgeNetwork {
  AppNetwork();

  late final http.Client _client = IOClient(
    HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 30),
  );

  /// No overall time limit: big downloads (extension packages) take a while.
  late final http.Client _download = IOClient(
    HttpClient()..connectionTimeout = const Duration(seconds: 20),
  );

  @override
  http.Client get httpClient => _client;

  @override
  http.Client get downloadClient => _download;

  /// Cookies per host, kept for this app session. Sites behind Cloudflare
  /// hand out a clearance cookie once a check passes; keeping it here lets
  /// every extension reuse it instead of being checked again.
  final _jar = <String, Map<String, String>>{};

  @override
  Future<String?> getCookies(String url) async {
    final host = Uri.tryParse(url)?.host;
    final cookies = host == null ? null : _jar[host];
    if (cookies == null || cookies.isEmpty) return null;
    return cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  @override
  Future<void> setCookies(String url, List<String> cookies) async {
    final host = Uri.tryParse(url)?.host;
    if (host == null || host.isEmpty) return;
    final jar = _jar.putIfAbsent(host, () => {});
    for (final raw in cookies) {
      // "name=value; Path=/; ..." -> name, value
      final pair = raw.split(';').first.trim();
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      jar[pair.substring(0, eq).trim()] = pair.substring(eq + 1).trim();
    }
  }
}
