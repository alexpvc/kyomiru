import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'anime.dart';

/// AniList no longer accepts the saved login (expired or revoked).
class AniListAuthError implements Exception {
  const AniListAuthError();

  @override
  String toString() => 'Your AniList login has expired. Log in again.';
}

/// Reads public anime info from AniList (https://anilist.co). No login needed.
/// AniList's API uses GraphQL: we send a query describing which fields we want,
/// and it answers with exactly those fields as JSON.
class AniList {
  AniList._();

  static final _endpoint = Uri.parse('https://graphql.anilist.co');

  /// The show fields every query asks for (see [toAnime]).
  static const fields = _fields;

  static const _fields = '''
    id
    type
    chapters
    countryOfOrigin
    title { english romaji }
    synonyms
    coverImage { extraLarge color }
    bannerImage
    averageScore
    episodes
    genres
    description(asHtml: false)
    status
    nextAiringEpisode { episode }
  ''';

  /// How long to wait for AniList before showing "Retry".
  static const _timeout = Duration(seconds: 15);

  /// What's hot on AniList right now.
  static Future<List<Anime>> trending({bool manga = false}) =>
      _page(args: 'sort: TRENDING_DESC', manga: manga);

  /// The manga most people read.
  static Future<List<Anime>> popularManga() =>
      _page(args: 'sort: POPULARITY_DESC', manga: true);

  /// Most popular shows of the current season (e.g. Fall 2026).
  static Future<List<Anime>> seasonal() {
    final (season, year) = currentSeason();
    return _page(
      args: 'sort: POPULARITY_DESC, season: $season, seasonYear: $year',
    );
  }

  /// Title search, best matches first.
  static Future<List<Anime>> search(String text, {bool manga = false}) => _page(
    manga: manga,
    args: r'search: $search, sort: SEARCH_MATCH',
    variableDecl: r'($search: String)',
    variables: {'search': text},
  );

  /// One show or manga, or null when AniList doesn't have it.
  static Future<Anime?> byId(int id) async {
    final data = await graphql(
      'query (\$id: Int) { Media(id: \$id) { $_fields } }',
      variables: {'id': id},
    );
    final media = data['Media'];
    return media is Map ? toAnime(media.cast<String, dynamic>()) : null;
  }

  static (String, int) currentSeason([DateTime? now]) {
    final d = now ?? DateTime.now();
    return switch (d.month) {
      12 => ('WINTER', d.year + 1),
      1 || 2 => ('WINTER', d.year),
      3 || 4 || 5 => ('SPRING', d.year),
      6 || 7 || 8 => ('SUMMER', d.year),
      _ => ('FALL', d.year),
    };
  }

  static Future<List<Anime>> _page({
    required String args,
    bool manga = false,
    String variableDecl = '',
    Map<String, dynamic> variables = const {},
  }) async {
    final query =
        'query $variableDecl { Page(page: 1, perPage: 24) { '
        'media(type: ${manga ? 'MANGA, format_not: NOVEL' : 'ANIME'}, '
        'isAdult: false, $args) { $_fields } } }';
    final data = await graphql(query, variables: variables);
    final page = data['Page'];
    if (page is! Map) throw Exception('AniList sent an unexpected answer');
    final media = (page['media'] as List).cast<Map<String, dynamic>>();
    return media.map(toAnime).toList();
  }

  /// Sends one GraphQL request and returns its `data`. With a [token] it
  /// acts as the logged-in user. Throws [AniListAuthError] when the token is
  /// no longer accepted, so the app can log out.
  static Future<Map<String, dynamic>> graphql(
    String query, {
    Map<String, dynamic> variables = const {},
    String? token,
  }) async {
    final response = await http
        .post(
          _endpoint,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'query': query, 'variables': variables}),
        )
        .timeout(_timeout);
    if (response.statusCode == 401 ||
        (token != null &&
            response.statusCode == 400 &&
            response.body.contains('Invalid token'))) {
      throw const AniListAuthError();
    }
    if (response.statusCode == 429) {
      throw Exception('AniList is busy, try again in a minute');
    }
    if (response.statusCode != 200) {
      throw Exception('AniList answered ${response.statusCode}');
    }
    final data = (jsonDecode(response.body) as Map)['data'];
    if (data is! Map) throw Exception('AniList sent an unexpected answer');
    return data.cast<String, dynamic>();
  }

  /// Turns one AniList media object (with [fields]) into the app's [Anime].
  static Anime toAnime(Map<String, dynamic> m) {
    final title = m['title'] as Map<String, dynamic>;
    final cover = m['coverImage'] as Map<String, dynamic>;
    final next = m['nextAiringEpisode'] as Map<String, dynamic>?;
    final airedSoFar = next == null ? null : (next['episode'] as int) - 1;
    final total = m['episodes'] as int?;
    final releasing = m['status'] == 'RELEASING';
    final manga = m['type'] == 'MANGA';
    return Anime(
      id: m['id'] as int,
      title: (title['english'] ?? title['romaji'] ?? 'Untitled') as String,
      altTitles: [
        if (title['english'] != null && title['romaji'] != null)
          title['romaji'] as String,
        ...((m['synonyms'] as List?) ?? const []).whereType<String>(),
      ],
      color: _hex(cover['color'] as String?),
      coverUrl: cover['extraLarge'] as String?,
      bannerUrl: m['bannerImage'] as String?,
      score: ((m['averageScore'] as int?) ?? 0) / 10,
      // While airing, count what has aired: a planned total (e.g. 24) would
      // list episodes that don't exist yet.
      episodes: manga
          ? (m['chapters'] as int?) ?? 0
          : releasing
          ? (airedSoFar ?? total ?? 0)
          : (total ?? 0),
      airing: releasing,
      manga: manga,
      country: m['countryOfOrigin'] as String?,
      genres: ((m['genres'] as List?) ?? const []).cast<String>(),
      description: cleanText(m['description'] as String?),
    );
  }

  static Color _hex(String? hex) {
    if (hex == null || hex.length != 7) return const Color(0xFF5B6CFF);
    return Color(int.parse('FF${hex.substring(1)}', radix: 16));
  }

  /// AniList descriptions contain a little HTML (<br>, <i>); show plain text.
  static String cleanText(String? text) {
    if (text == null || text.trim().isEmpty) {
      return 'No description on AniList yet';
    }
    return text
        .replaceAll(RegExp(r'<br\s*/?>'), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&#039;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&mdash;', '—')
        .replaceAll('&ndash;', '–')
        .replaceAll('&hellip;', '…')
        // Numeric entities like &#8217; (’).
        .replaceAllMapped(
          RegExp(r'&#(\d{2,6});'),
          (m) => String.fromCharCode(int.parse(m[1]!)),
        )
        // Last, so "&amp;lt;" becomes "&lt;" and not "<".
        .replaceAll('&amp;', '&')
        // Drop editor notes: "(Source: …)" credits and "Note: …" paragraphs.
        .replaceAll(RegExp(r'\(Source:[^)]*\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'^\s*Notes?:.*$', multiLine: true), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}
