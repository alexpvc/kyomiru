import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/repo_info.dart';

/// Which source, and which show on it, plays an anime.
class SourceLink {
  const SourceLink({required this.sourceKey, required this.show});

  final String sourceKey;
  final SourceShow show;

  Map<String, dynamic> toJson() => {
    'source': sourceKey,
    'title': show.title,
    'url': show.url,
    'cover': show.cover,
  };

  static SourceLink fromJson(Map<String, dynamic> j) => SourceLink(
    sourceKey: j['source'] as String,
    show: SourceShow(
      title: j['title'] as String,
      url: j['url'] as String,
      cover: j['cover'] as String?,
    ),
  );
}

/// Remembers the chosen source per show, on this phone only.
class SourceLinks {
  SourceLinks._();

  static const _key = 'source_links';
  static const _lastKey = 'last_source';
  static const _lastMangaKey = 'last_manga_source';
  static late SharedPreferences _prefs;
  static final _links = <String, SourceLink>{};

  /// Call once at startup. Never throws.
  static Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _links.clear();
    try {
      final saved = jsonDecode(_prefs.getString(_key) ?? '{}') as Map;
      for (final e in saved.entries) {
        _links['${e.key}'] = SourceLink.fromJson(
          (e.value as Map).cast<String, dynamic>(),
        );
      }
    } catch (e) {
      debugPrint('SourceLinks: could not read all saved links ($e)');
    }
  }

  static SourceLink? of(String showKey) => _links[showKey];

  /// The source used most recently; it wins ties for new shows.
  static String? lastSource({bool manga = false}) =>
      _prefs.getString(manga ? _lastMangaKey : _lastKey);

  static void save(String showKey, SourceLink link) {
    _links[showKey] = link;
    _prefs.setString(
      _key,
      jsonEncode({for (final e in _links.entries) e.key: e.value.toJson()}),
    );
    final manga = link.sourceKey.contains(':manga:');
    _prefs.setString(manga ? _lastMangaKey : _lastKey, link.sourceKey);
  }
}
