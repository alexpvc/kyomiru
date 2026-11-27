import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'anime.dart';

/// The fixed lists, matching AniList's list names.
enum LibraryStatus {
  watching('Watching', 'Reading'),
  planning('Plan to watch', 'Plan to read'),
  completed('Completed'),
  dropped('Dropped');

  const LibraryStatus(this.label, [this._manga]);
  final String label;
  final String? _manga;

  String labelFor({required bool manga}) => manga ? _manga ?? label : label;
}

/// One show saved in your library: its info, which list it's in,
/// how many episodes you've watched, and any custom categories.
class LibraryEntry {
  LibraryEntry({
    required this.anime,
    required this.status,
    this.watched = 0,
    Set<String>? categories,
    DateTime? updatedAt,
  }) : categories = categories ?? {},
       updatedAt = updatedAt ?? DateTime.now();

  /// The show's info as last seen (refreshed whenever it's opened again).
  Anime anime;
  LibraryStatus status;
  int watched;
  final Set<String> categories;
  DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'anime': anime.toJson(),
    'status': status.name,
    'watched': watched,
    'categories': categories.toList(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  /// Reads a saved entry. Missing or odd fields fall back to safe defaults,
  /// so data saved by an older version of the app still loads.
  factory LibraryEntry.fromJson(Map<String, dynamic> j) {
    final a = j['anime'] as Map<String, dynamic>;
    return LibraryEntry(
      anime: Anime.fromJson(a),
      status:
          LibraryStatus.values
              .where((s) => s.name == j['status'])
              .firstOrNull ??
          LibraryStatus.planning,
      watched: (j['watched'] as int?) ?? 0,
      categories: ((j['categories'] as List?) ?? const [])
          .cast<String>()
          .toSet(),
      updatedAt:
          DateTime.tryParse((j['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// Your library, saved on the device. Screens listen to it and rebuild
/// whenever something is added, moved or removed.
class Library extends ChangeNotifier {
  Library._();
  static final instance = Library._();

  static const _key = 'library';
  late SharedPreferences _prefs;
  final _entries = <String, LibraryEntry>{};

  /// Shows are identified by AniList ID (never shared by an anime and a
  /// manga), or by title for ones that aren't on AniList.
  static String keyOf(Anime a) =>
      a.id?.toString() ?? '${a.manga ? 'manga' : 'title'}:${a.title}';

  /// Entries that couldn't be read at startup (kept aside, never deleted).
  int skippedOnLoad = 0;

  /// Loads the saved library. Never throws: a damaged save must not stop the
  /// app from starting. Unreadable data is copied to 'library_unreadable'
  /// instead of being overwritten, so it can still be recovered.
  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _entries.clear();
    skippedOnLoad = 0;
    final raw = _prefs.getString(_key);
    if (raw == null) return;
    List<dynamic> list;
    try {
      list = jsonDecode(raw) as List;
    } catch (e) {
      debugPrint('Library: saved data is unreadable ($e)');
      await _prefs.setString('${_key}_unreadable', raw);
      return;
    }
    for (final j in list) {
      try {
        final e = LibraryEntry.fromJson((j as Map).cast<String, dynamic>());
        _entries[keyOf(e.anime)] = e;
      } catch (e) {
        skippedOnLoad++;
        debugPrint('Library: skipped an unreadable entry ($e)');
      }
    }
    if (skippedOnLoad > 0) {
      await _prefs.setString('${_key}_unreadable', raw);
    }
  }

  void _save() {
    _prefs.setString(
      _key,
      jsonEncode(_entries.values.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  LibraryEntry? entryFor(Anime a) => _entries[keyOf(a)];

  /// Newest activity first; anime and manga together.
  List<LibraryEntry> get all =>
      _entries.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  /// Only the anime, or only the manga.
  List<LibraryEntry> kind({required bool manga}) => [
    for (final e in all)
      if (e.anime.manga == manga) e,
  ];

  /// Keeps the saved info current: when a show is opened from AniList again,
  /// its episode count, airing state and artwork replace the old copy.
  void _refreshInfo(LibraryEntry e, Anime a) {
    if (a.id != null && a.id == e.anime.id) e.anime = a.withWatched(0);
  }

  /// Puts a show in a list. Moving it to Completed marks every episode
  /// watched (when the total is known and it has finished airing).
  void add(Anime a, LibraryStatus status) {
    final e = _entries[keyOf(a)] ?? LibraryEntry(anime: a, status: status);
    _entries[keyOf(a)] = e;
    _refreshInfo(e, a);
    e
      ..status = status
      ..updatedAt = DateTime.now();
    if (status == LibraryStatus.completed &&
        !e.anime.airing &&
        e.anime.episodes > 0) {
      e.watched = e.anime.episodes;
    }
    _save();
  }

  /// Sets how many episodes are watched. Finishing the last one of a show
  /// that has ended moves it to Completed (an airing show stays in
  /// Watching: more episodes are coming). Starting a planned or completed
  /// show moves it to Watching.
  void setWatched(Anime a, int value) {
    final e = _entries[keyOf(a)];
    if (e == null) return;
    _refreshInfo(e, a);
    final total = e.anime.episodes;
    e
      ..watched = value < 0 ? 0 : (total > 0 && value > total ? total : value)
      ..updatedAt = DateTime.now();
    if (total > 0 && e.watched >= total && !e.anime.airing) {
      e.status = LibraryStatus.completed;
    } else if (e.watched > 0 &&
        (e.status == LibraryStatus.planning ||
            e.status == LibraryStatus.completed)) {
      e.status = LibraryStatus.watching;
    }
    _save();
  }

  /// Removes a show and returns what was removed, so it can be put back.
  LibraryEntry? remove(Anime a) {
    final removed = _entries.remove(keyOf(a));
    if (removed != null) _save();
    return removed;
  }

  /// Puts back an entry taken out with [remove] (the "Undo" button).
  void restore(LibraryEntry e) {
    _entries[keyOf(e.anime)] = e;
    _save();
  }

  void toggleCategory(Anime a, String category) {
    final e = _entries[keyOf(a)];
    if (e == null) return;
    _refreshInfo(e, a);
    if (!e.categories.remove(category)) e.categories.add(category);
    e.updatedAt = DateTime.now();
    _save();
  }

  /// Removes a custom category from every show (when the category is deleted).
  void forgetCategory(String category) {
    for (final e in _entries.values) {
      e.categories.remove(category);
    }
    _save();
  }

  /// Everything as JSON text, for backups (G3).
  String export() =>
      jsonEncode(_entries.values.map((e) => e.toJson()).toList());
}
