import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers sources whose site stopped answering, so Browse can mark them.
///
/// A failure only counts while another source worked in the last
/// [_online] minutes: when everything fails at once you're offline, and no
/// source is to blame. A source is marked after [failsToMark] failures in a
/// row; one success clears it.
class SourceHealth extends ChangeNotifier {
  SourceHealth._();
  static final instance = SourceHealth._();

  static const _key = 'source_health';
  static const failsToMark = 2;
  static const _online = Duration(minutes: 10);

  SharedPreferences? _prefs;
  final _fails = <String, ({int count, String why, DateTime at})>{};

  /// When any source last worked (this session only).
  DateTime? _lastOk;

  /// Call once at startup. Never throws.
  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _fails.clear();
    try {
      final saved = jsonDecode(_prefs!.getString(_key) ?? '{}') as Map;
      for (final e in saved.entries) {
        final v = e.value as Map;
        _fails['${e.key}'] = (
          count: (v['count'] as num).toInt(),
          why: '${v['why']}',
          at: DateTime.parse('${v['at']}'),
        );
      }
    } catch (e) {
      debugPrint('SourceHealth: could not read saved data ($e)');
    }
  }

  /// Why the source is marked as not working, or null when it's fine.
  String? problemOf(String sourceKey) {
    final f = _fails[sourceKey];
    return f != null && f.count >= failsToMark ? f.why : null;
  }

  void worked(String sourceKey, {DateTime? now}) {
    _lastOk = now ?? DateTime.now();
    if (_fails.remove(sourceKey) != null) _save();
  }

  void failed(String sourceKey, String why, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final ok = _lastOk;
    if (ok == null || at.difference(ok) > _online) return;
    final count = (_fails[sourceKey]?.count ?? 0) + 1;
    _fails[sourceKey] = (count: count, why: why, at: at);
    _save();
  }

  void _save() {
    _prefs?.setString(
      _key,
      jsonEncode({
        for (final e in _fails.entries)
          e.key: {
            'count': e.value.count,
            'why': e.value.why,
            'at': e.value.at.toIso8601String(),
          },
      }),
    );
    notifyListeners();
  }
}
