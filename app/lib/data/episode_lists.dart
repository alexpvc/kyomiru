import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../engine/engine.dart';
import 'source_links.dart';

/// A show's saved episodes, and the source and show they came from.
typedef SavedEpisodes = ({SourceLink link, List<SourceEpisode> episodes});

/// The episode (or chapter) lists of shows you opened, one small file each,
/// so a page can show them at once and refresh them afterwards.
///
/// Only a cache: it sits in the app's cache folder, so it's in no backup and
/// Android may clear it. Nothing stays in memory, and a missing or damaged
/// file just counts as not saved.
class EpisodeLists {
  EpisodeLists._();

  /// More shows than this, and the ones not opened for longest are dropped.
  static const maxShows = 150;

  static const _format = 1;

  /// Tests point this at their own folder.
  @visibleForTesting
  static Directory? folder;

  /// Saves run one after another, so they can't get in each other's way.
  static Future<void> _saving = Future.value();

  /// For Continue watching and the player: the source remembered for
  /// [showKey] (`Library.keyOf(anime)`) with its saved episodes, or null when
  /// there are none. Reads one small file, never the network, never throws.
  ///
  /// The list can be out of date, so a new episode may be missing. Just after
  /// the app starts, the source itself may not be running yet: look it up in
  /// [Engine.sources] by `link.sourceKey`, and wait while that is loading.
  /// Once loading is done, a source that isn't installed gives null here.
  static Future<SavedEpisodes?> ofShow(String showKey) async {
    final link = SourceLinks.of(showKey);
    if (link == null) return null;
    final sources = Engine.sources.value;
    if (!sources.loading &&
        !sources.installed.any((s) => s.key == link.sourceKey)) {
      return null;
    }
    final episodes = await read(link);
    return episodes == null ? null : (link: link, episodes: episodes);
  }

  /// The saved list for this show on this source; null when there is none.
  /// Never empty.
  static Future<List<SourceEpisode>?> read(SourceLink link) async {
    try {
      final file = await _file(link);
      if (!await file.exists()) return null;
      final j = jsonDecode(await file.readAsString()) as Map;
      // The names are hashes, so make sure it's really this show.
      if (j['format'] != _format ||
          j['source'] != link.sourceKey ||
          j['show'] != link.show.url) {
        return null;
      }
      final episodes = [
        for (final e in j['episodes'] as List) _episode(e as Map),
      ];
      if (episodes.isEmpty) return null;
      try {
        // Its date tells when it was last used.
        await file.setLastModified(DateTime.now());
      } catch (_) {}
      return episodes;
    } catch (e) {
      debugPrint('EpisodeLists: could not read a list ($e)');
      return null;
    }
  }

  /// Saves the list; an empty one is ignored. Never throws.
  static Future<void> save(SourceLink link, List<SourceEpisode> episodes) =>
      episodes.isEmpty
      ? Future.value()
      : _saving = _saving.then((_) => _save(link, episodes));

  static Future<void> _save(
    SourceLink link,
    List<SourceEpisode> episodes,
  ) async {
    try {
      final file = await _file(link);
      final isNew = !await file.exists();
      await file.parent.create(recursive: true);
      // Written aside first, so a crash can't leave half a list behind.
      final temp = File('${file.path}.new');
      await temp.writeAsString(
        jsonEncode({
          'format': _format,
          'source': link.sourceKey,
          'show': link.show.url,
          'episodes': [for (final e in episodes) _json(e)],
        }),
        flush: true,
      );
      await temp.rename(file.path);
      if (isNew) await _prune(file);
    } catch (e) {
      debugPrint('EpisodeLists: could not save a list ($e)');
    }
  }

  static Future<void> _prune(File justSaved) async {
    final others = <(File, DateTime)>[];
    await for (final f in justSaved.parent.list()) {
      if (f is! File || _name(f) == _name(justSaved)) continue;
      if (f.path.endsWith('.new')) {
        // Left by a save that was cut off.
        await f.delete();
      } else {
        others.add((f, (await f.stat()).modified));
      }
    }
    others.sort((a, b) => b.$2.compareTo(a.$2));
    for (final (f, _) in others.skip(maxShows - 1)) {
      await f.delete();
    }
  }

  static String _name(File f) => f.uri.pathSegments.last;

  static Future<File> _file(SourceLink link) async {
    final dir =
        folder ??
        Directory('${(await getTemporaryDirectory()).path}/episode_lists');
    // Two simple 32-bit hashes: short and good enough, as the file says
    // which show it is.
    var a = 0x811c9dc5, b = 0x1000193;
    for (final c in utf8.encode('${link.sourceKey}\n${link.show.url}')) {
      a = ((a ^ c) * 0x01000193) & 0xffffffff;
      b = ((b + c) * 0x01000195 + (b >> 7)) & 0xffffffff;
    }
    return File('${dir.path}/${a.toRadixString(16)}_${b.toRadixString(16)}');
  }

  static Map<String, dynamic> _json(SourceEpisode e) => {
    'url': e.url,
    'name': e.name,
    'number': ?e.number,
    'thumb': ?e.thumbnail,
    if (e.filler) 'filler': true,
    if (e.group.isNotEmpty) 'group': e.group,
  };

  static SourceEpisode _episode(Map j) => SourceEpisode(
    url: j['url'] as String,
    name: j['name'] as String,
    number: (j['number'] as num?)?.toDouble(),
    thumbnail: j['thumb'] as String?,
    filler: j['filler'] as bool? ?? false,
    group: j['group'] as String? ?? '',
  );

  /// Whether both lists hold the same episodes, in the same order.
  static bool same(List<SourceEpisode> a, List<SourceEpisode> b) {
    if (a.length != b.length) return false;
    for (final (i, x) in a.indexed) {
      final y = b[i];
      if (x.url != y.url ||
          x.name != y.name ||
          x.number != y.number ||
          x.thumbnail != y.thumbnail ||
          x.filler != y.filler ||
          x.group != y.group) {
        return false;
      }
    }
    return true;
  }
}
