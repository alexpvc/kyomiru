import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/repo_info.dart';

/// One piece of a page: a picture file and its size. Most pages are one
/// piece; very tall ones are cut into several.
class PagePiece {
  const PagePiece(this.file, this.width, this.height);

  final File file;
  final int width;
  final int height;
}

/// A page that's on the phone.
class PageFile {
  const PageFile(this.pieces);

  final List<PagePiece> pieces;

  /// Height over width of the whole page.
  double get shape =>
      pieces.fold(0, (h, p) => h + p.height) / pieces.first.width;
}

typedef FetchPage = Future<Uint8List> Function(SourcePageImage page);

/// Downloads pages and keeps them for a while, so going back is instant and
/// uses no data. A few at a time, the ones you need first.
class PageStore {
  PageStore(this.folder, this._fetch, {this.maxBytes = 300 * 1024 * 1024});

  final Directory folder;
  final FetchPage _fetch;

  /// More than this is cleared, oldest first, by [prune].
  final int maxBytes;

  static const parallel = 3;

  /// Taller than this, a page is cut into pieces this high.
  static const _tall = 4500;
  static const _piece = 2500;

  static const _channel = MethodChannel('animeapp/reader');

  final _asked = <String, Future<PageFile>>{};
  final _queue = <(String, Future<void> Function())>[];
  int _running = 0;

  /// A name for a page that doesn't change when its link does.
  static String keyOf(SourceInfo source, SourceEpisode chapter, int page) {
    // FNV-1a, 64 bits kept in two halves: short and good enough here.
    var a = 0x811c9dc5, b = 0x1000193;
    for (final c in utf8.encode('${source.key}\n${chapter.url}')) {
      a = ((a ^ c) * 0x01000193) & 0xffffffff;
      b = ((b + c) * 0x01000195 + (b >> 7)) & 0xffffffff;
    }
    return '${a.toRadixString(16)}${b.toRadixString(16)}_$page';
  }

  /// The page's file, downloading it when needed. [urgent] goes before
  /// everything still waiting.
  Future<PageFile> get(
    String key,
    SourcePageImage page, {
    bool urgent = false,
  }) {
    if (urgent) {
      final i = _queue.indexWhere((q) => q.$1 == key);
      if (i > 0) _queue.insert(0, _queue.removeAt(i));
    }
    return _asked[key] ??= _enqueue(key, page, urgent);
  }

  Future<PageFile> _enqueue(String key, SourcePageImage page, bool urgent) {
    final done = Completer<PageFile>();
    Future<void> job() async {
      try {
        done.complete(await _load(key, page));
      } catch (e, s) {
        // Asked again, it tries again.
        unawaited(_asked.remove(key));
        done.completeError(e, s);
      }
    }

    final entry = (key, job);
    urgent ? _queue.insert(0, entry) : _queue.add(entry);
    _next();
    // Not everyone waits for a page that's only fetched ahead.
    done.future.ignore();
    return done.future;
  }

  void _next() {
    while (_running < parallel && _queue.isNotEmpty) {
      final (_, job) = _queue.removeAt(0);
      _running++;
      unawaited(
        job().whenComplete(() {
          _running--;
          _next();
        }),
      );
    }
  }

  /// Drops what hasn't started, when you leave.
  void cancelWaiting() {
    for (final (key, _) in _queue) {
      unawaited(_asked.remove(key));
    }
    _queue.clear();
  }

  Future<PageFile> _load(String key, SourcePageImage page) async {
    final file = File('${folder.path}/$key');
    final note = File('${file.path}.json');
    if (await note.exists()) {
      try {
        return _read(file, jsonDecode(await note.readAsString()) as List);
      } catch (_) {
        // Damaged: get it again.
      }
    }
    await folder.create(recursive: true);
    final bytes = await _download(page);
    final (width, height) = await _size(bytes);
    // Written aside first, so a crash can't leave half a page behind.
    final temp = File('${file.path}.new');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);

    var sizes = [
      [width, height],
    ];
    var names = [''];
    if (height > _tall && height > width * 2) {
      try {
        final heights = await _channel.invokeListMethod<int>('cut', {
          'path': file.path,
          'height': _piece,
        });
        if (heights != null && heights.length > 1) {
          sizes = [
            for (final h in heights) [width, h],
          ];
          names = [for (var i = 0; i < heights.length; i++) '.$i'];
          await file.delete();
        }
      } catch (e) {
        // Shown in one piece, only less sharp.
        debugPrint('PageStore: not cut ($e)');
      }
    }
    final saved = [
      for (final (i, s) in sizes.indexed) [names[i], ...s],
    ];
    await note.writeAsString(jsonEncode(saved));
    return _read(file, saved);
  }

  PageFile _read(File file, List<dynamic> saved) {
    final pieces = [
      for (final s in saved.cast<List<dynamic>>())
        PagePiece(File('${file.path}${s[0]}'), s[1] as int, s[2] as int),
    ];
    if (pieces.isEmpty || pieces.any((p) => !p.file.existsSync())) {
      throw const FileSystemException('A page is missing');
    }
    return PageFile(pieces);
  }

  Future<Uint8List> _download(SourcePageImage page) async {
    for (var attempt = 1; ; attempt++) {
      try {
        final bytes = await _fetch(page);
        if (bytes.isEmpty) throw const RepoError('The page came back empty');
        return bytes;
      } catch (_) {
        if (attempt == 3) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }
  }

  static Future<(int, int)> _size(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final d = await ui.ImageDescriptor.encoded(buffer);
      final size = (d.width, d.height);
      d.dispose();
      if (size.$1 <= 0 || size.$2 <= 0) {
        throw const RepoError('The page isn\'t a picture');
      }
      return size;
    } on RepoError {
      rethrow;
    } catch (_) {
      throw const RepoError('The page isn\'t a picture');
    } finally {
      buffer.dispose();
    }
  }

  /// Clears the oldest pages when there are too many. Never throws.
  Future<void> prune() async {
    try {
      if (!await folder.exists()) return;
      final files = <(File, FileStat)>[];
      await for (final f in folder.list()) {
        if (f is File) files.add((f, await f.stat()));
      }
      var total = files.fold<int>(0, (sum, f) => sum + f.$2.size);
      if (total <= maxBytes) return;
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final (f, stat) in files) {
        // Some room, so this doesn't run on every chapter.
        if (total < maxBytes * 0.7) break;
        await f.delete();
        total -= stat.size;
      }
    } catch (e) {
      debugPrint('PageStore: could not clear old pages ($e)');
    }
  }
}
