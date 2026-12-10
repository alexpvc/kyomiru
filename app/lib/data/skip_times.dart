import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'anilist.dart';

/// Part of an episode you can skip: the opening, the ending or a recap.
enum SkipKind {
  intro('Skip intro'),
  ending('Skip ending'),
  recap('Skip recap');

  const SkipKind(this.label);
  final String label;
}

class SkipSpan {
  const SkipSpan(this.kind, this.start, this.end);
  final SkipKind kind;
  final Duration start;
  final Duration end;

  @override
  String toString() => '${kind.name} $start–$end';
}

/// Reads AniSkip's answer. Unknown kinds and broken entries are left out.
List<SkipSpan> parseSkipTimes(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map || json['found'] != true) return const [];
    final spans = <SkipSpan>[];
    for (final r in json['results'] as List? ?? const []) {
      if (r is! Map) continue;
      final kind = switch (r['skipType']) {
        'op' || 'mixed-op' => SkipKind.intro,
        'ed' || 'mixed-ed' => SkipKind.ending,
        'recap' => SkipKind.recap,
        _ => null,
      };
      final i = r['interval'];
      if (kind == null || i is! Map) continue;
      final s = i['startTime'], e = i['endTime'];
      if (s is! num || e is! num || e <= s) continue;
      spans.add(
        SkipSpan(
          kind,
          Duration(milliseconds: (s * 1000).round()),
          Duration(milliseconds: (e * 1000).round()),
        ),
      );
    }
    return spans..sort((a, b) => a.start.compareTo(b.start));
  } catch (_) {
    return const [];
  }
}

/// The span you're in at [position], if there's still more than a second
/// of it left to skip.
SkipSpan? spanAt(List<SkipSpan> spans, Duration position) {
  for (final s in spans) {
    if (position >= s.start && position < s.end - const Duration(seconds: 1)) {
      return s;
    }
  }
  return null;
}

/// Opening and ending times from AniSkip (api.aniskip.com), a free database
/// people fill in while watching. Optional: when it can't answer, there's
/// simply no Skip button.
class SkipTimes {
  SkipTimes._();

  /// AniList id to MyAnimeList id, which AniSkip uses. Kept for the session.
  static final _mal = <int, int?>{};

  static Future<List<SkipSpan>> find({
    required int aniListId,
    required double? episode,
    required Duration length,
  }) async {
    if (episode == null || episode < 1 || episode != episode.roundToDouble()) {
      return const [];
    }
    try {
      final mal = await _malId(aniListId);
      if (mal == null) return const [];
      final types = [
        'op',
        'ed',
        'mixed-op',
        'mixed-ed',
        'recap',
      ].map((t) => 'types%5B%5D=$t').join('&');
      final url = Uri.parse(
        'https://api.aniskip.com/v2/skip-times/$mal/${episode.round()}'
        '?$types&episodeLength=${length.inSeconds}',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 10));
      // 404 means nobody has added times for this episode yet.
      return res.statusCode == 200 ? parseSkipTimes(res.body) : const [];
    } catch (e) {
      debugPrint('SkipTimes: $e');
      return const [];
    }
  }

  static Future<int?> _malId(int aniListId) async {
    if (_mal.containsKey(aniListId)) return _mal[aniListId];
    final data = await AniList.graphql(
      r'query($id: Int) { Media(id: $id) { idMal } }',
      variables: {'id': aniListId},
    );
    final mal = (data['Media'] as Map?)?['idMal'] as int?;
    return _mal[aniListId] = mal;
  }
}
