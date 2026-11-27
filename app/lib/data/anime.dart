import 'package:material_ui/material_ui.dart';

/// One show (or manga, see [manga]), as the app displays it. Filled from AniList today, and from
/// extension sources once episodes come from them.
class Anime {
  const Anime({
    required this.title,
    required this.color,
    required this.episodes,
    required this.genres,
    required this.description,
    this.watched = 0,
    this.hasNew = false,
    this.score = 0,
    this.airing = false,
    this.altTitles = const [],
    this.id,
    this.coverUrl,
    this.bannerUrl,
    this.manga = false,
    this.country,
  });

  /// AniList ID (null for shows not from AniList).
  final int? id;

  /// Real artwork from AniList. When null, a colored gradient is drawn instead.
  final String? coverUrl;
  final String? bannerUrl;

  /// Average rating out of 10 (0 when not rated yet).
  final double score;

  /// True when a new episode came out since you last opened the app.
  final bool hasNew;

  /// Still releasing. Then [episodes] is the count aired so far, not the
  /// final total, so reaching it doesn't mean the show is finished.
  final bool airing;

  /// Something to read: then [episodes] and [watched] count chapters.
  final bool manga;

  /// Where it's from: "JP", "KR", "CN"... Null when unknown.
  final String? country;

  final String title;

  /// Other names (romaji, synonyms), for finding the show on sources.
  final List<String> altTitles;

  final Color color;

  /// Total episodes, or aired so far while [airing]. 0 when unknown.
  final int episodes;

  final int watched;
  final List<String> genres;
  final String description;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'altTitles': altTitles,
    'color': color.toARGB32(),
    'episodes': episodes,
    'genres': genres,
    'description': description,
    'score': score,
    'coverUrl': coverUrl,
    'bannerUrl': bannerUrl,
    'airing': airing,
    if (manga) 'manga': true,
    if (country != null) 'country': country,
  };

  /// Missing or odd fields fall back to safe defaults, so data saved by an
  /// older version of the app still loads.
  factory Anime.fromJson(Map<String, dynamic> a) => Anime(
    id: a['id'] as int?,
    title: (a['title'] as String?) ?? 'Untitled',
    altTitles: ((a['altTitles'] as List?) ?? const []).cast<String>(),
    color: Color((a['color'] as int?) ?? 0xFF5B6CFF),
    episodes: (a['episodes'] as int?) ?? 0,
    genres: ((a['genres'] as List?) ?? const []).cast<String>(),
    description: (a['description'] as String?) ?? '',
    score: ((a['score'] as num?) ?? 0).toDouble(),
    airing: (a['airing'] as bool?) ?? false,
    coverUrl: a['coverUrl'] as String?,
    bannerUrl: a['bannerUrl'] as String?,
    manga: (a['manga'] as bool?) ?? false,
    country: a['country'] as String?,
  );

  double get progress => episodes == 0 ? 0 : watched / episodes;

  /// All known episodes watched. For an airing show that means caught up,
  /// not finished.
  bool get allWatched => episodes > 0 && watched >= episodes;

  /// "12 episodes", "1 episode", "8 episodes so far", "Episodes unknown".
  String get episodeLabel {
    if (episodes <= 0) {
      if (manga) return airing ? 'Ongoing' : 'Chapters unknown';
      return airing ? 'Airing' : 'Episodes unknown';
    }
    final n = episodes == 1 ? '1 $unit' : '$episodes ${unit}s';
    return airing ? '$n so far' : n;
  }

  /// What it comes in.
  String get unit => manga ? 'chapter' : 'episode';

  /// Same show with a different watched count (used to show library progress).
  Anime withWatched(int value) => Anime(
    id: id,
    title: title,
    altTitles: altTitles,
    color: color,
    episodes: episodes,
    genres: genres,
    description: description,
    score: score,
    airing: airing,
    coverUrl: coverUrl,
    bannerUrl: bannerUrl,
    hasNew: hasNew,
    manga: manga,
    country: country,
    watched: value,
  );
}
