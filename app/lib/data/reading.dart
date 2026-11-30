import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_settings.dart';
import '../engine/repo_info.dart';
import 'anime.dart';

/// How the pages of a chapter are laid out.
enum ReadingMode {
  rightToLeft('Right to left', 'Manga'),
  leftToRight('Left to right', 'Western comics'),
  strip('Long strip', 'Webtoons: scroll down');

  const ReadingMode(this.label, this.detail);
  final String label;
  final String detail;

  static ReadingMode? byName(String? name) =>
      values.where((m) => m.name == name).firstOrNull;
}

/// The page you stopped on, counted from 0.
class StoppedPage {
  const StoppedPage(this.page, this.pages, this.at);

  final int page;
  final int pages;

  /// When it was saved (milliseconds), to drop the oldest first.
  final int at;

  double get fraction => pages <= 0 ? 0 : ((page + 1) / pages).clamp(0.0, 1.0);
}

/// Pages you stopped on, and how each manga is read. On this phone only.
class Reading {
  Reading._();

  static const _key = 'reading_pages';
  static const _modesKey = 'reading_modes';
  static const _max = 500;

  static late SharedPreferences _prefs;
  static final _pages = <String, StoppedPage>{};
  static final _modes = <String, String>{};

  /// Call once at startup. Never throws.
  static Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _pages.clear();
    _modes.clear();
    try {
      final saved = jsonDecode(_prefs.getString(_key) ?? '{}') as Map;
      for (final e in saved.entries) {
        final v = e.value as List;
        _pages['${e.key}'] = StoppedPage(v[0] as int, v[1] as int, v[2] as int);
      }
      final modes = jsonDecode(_prefs.getString(_modesKey) ?? '{}') as Map;
      for (final e in modes.entries) {
        _modes['${e.key}'] = '${e.value}';
      }
    } catch (e) {
      debugPrint('Reading: could not read everything ($e)');
    }
  }

  /// Same chapter, whichever source it's read from.
  static String chapterKey(String showKey, SourceEpisode c) =>
      c.number != null ? '$showKey/n:${c.number}' : '$showKey/u:${c.url}';

  static StoppedPage? of(String showKey, SourceEpisode c) =>
      _pages[chapterKey(showKey, c)];

  /// Remembers the page. The first page and the last one aren't worth coming
  /// back to.
  static void save(String showKey, SourceEpisode c, int page, int pages) {
    final key = chapterKey(showKey, c);
    _pages.remove(key);
    if (page > 0 && page < pages - 1) {
      _pages[key] = StoppedPage(
        page,
        pages,
        DateTime.now().millisecondsSinceEpoch,
      );
      if (_pages.length > _max) {
        final oldest = _pages.entries.reduce(
          (a, b) => a.value.at <= b.value.at ? a : b,
        );
        _pages.remove(oldest.key);
      }
    }
    _write();
  }

  static void clear() {
    _pages.clear();
    _write();
  }

  static void _write() => _prefs.setString(
    _key,
    jsonEncode({
      for (final e in _pages.entries)
        e.key: [e.value.page, e.value.pages, e.value.at],
    }),
  );

  /// The mode you chose for this manga; null follows the settings.
  static ReadingMode? chosenMode(String showKey) =>
      ReadingMode.byName(_modes[showKey]);

  static void chooseMode(String showKey, ReadingMode? mode) {
    if (mode == null) {
      _modes.remove(showKey);
    } else {
      _modes[showKey] = mode.name;
    }
    _prefs.setString(_modesKey, jsonEncode(_modes));
  }

  /// How to read it: your choice, else the setting, else what fits. Korean
  /// and Chinese comics are long strips; so is anything with very tall pages
  /// ([pageShape] is height over width, once a page is known).
  static ReadingMode modeFor(String showKey, Anime a, {double? pageShape}) =>
      chosenMode(showKey) ??
      ReadingMode.byName(AppSettings.readingMode) ??
      autoMode(a, pageShape: pageShape);

  static ReadingMode autoMode(Anime a, {double? pageShape}) {
    if (pageShape != null && pageShape > 2.2) return ReadingMode.strip;
    return switch (a.country) {
      'KR' || 'CN' || 'TW' => ReadingMode.strip,
      _ => ReadingMode.rightToLeft,
    };
  }
}

/// The chapter that comes [step] (1 or -1) after the one at [index], oldest
/// first. The same chapter from another translator doesn't count as the next
/// one; when the next has several, the same translator is preferred. Null
/// when there's none.
int? neighbourChapter(List<SourceEpisode> chapters, int index, int step) {
  final here = chapters[index];
  int? first;
  for (var i = index + step; i >= 0 && i < chapters.length; i += step) {
    final c = chapters[i];
    if (c.number != null && c.number == here.number) continue;
    if (first == null) {
      first = i;
      if (c.group == here.group || c.number == null) return i;
    } else {
      if (c.number != chapters[first].number) break;
      if (c.group == here.group) return i;
    }
  }
  return first;
}
