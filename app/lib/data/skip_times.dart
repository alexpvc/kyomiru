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
  const SkipSpan(this.kind, this.start, this.end, {this.videoLength});
  final SkipKind kind;
  final Duration start;
  final Duration end;

  /// How long the video was for the person who entered these times.
  final Duration? videoLength;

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
      final s = i['startTime'], e = i['endTime'], l = r['episodeLength'];
      if (s is! num || e is! num || e <= s) continue;
      spans.add(
        SkipSpan(
          kind,
          _ms(s),
          _ms(e),
          videoLength: l is num && l > 0 ? _ms(l) : null,
        ),
      );
    }
    return spans..sort((a, b) => a.start.compareTo(b.start));
  } catch (_) {
    return const [];
  }
}

Duration _ms(num seconds) => Duration(milliseconds: (seconds * 1000).round());

/// Whether [s] can be right for a video of [length]. AniSkip is filled in
/// by hand and some entries are plainly wrong, like an ending in the middle
/// of the episode.
bool plausibleSpan(SkipSpan s, Duration length) {
  // Entries made on a slightly longer video may run a little past the end.
  if (s.start < Duration.zero ||
      s.start >= length ||
      s.end > length + const Duration(seconds: 30)) {
    return false;
  }
  const longestSong = Duration(minutes: 4);
  return switch (s.kind) {
    // Openings and recaps come in the first part of an episode.
    SkipKind.intro => s.start < length * 0.4 && s.end - s.start <= longestSong,
    SkipKind.recap => s.start < length * 0.4,
    // Endings close it, at most a preview comes after them.
    SkipKind.ending => s.end >= length * 0.75 && s.end - s.start <= longestSong,
  };
}

/// Whether AniSkip's answer for this video length can be used as it is.
bool trustworthy(List<SkipSpan> matched, Duration length) =>
    matched.isNotEmpty && matched.every((s) => plausibleSpan(s, length));

/// Picks the times to use for a video of [length].
///
/// [matched] is AniSkip's answer for this video length. If any part of it
/// is impossible, the whole answer is suspect (one person's wrong entries
/// tend to come together) and [overall], the most-voted times for the
/// episode, is used instead: only entries made on a video within half a
/// minute of this one's length, so they line up. Overlapping parts are
/// dropped, and ends are kept inside the video.
List<SkipSpan> chooseSkips(
  List<SkipSpan> matched,
  List<SkipSpan> overall,
  Duration length,
) {
  final picked = trustworthy(matched, length)
      ? matched
      : overall.where(
          (s) =>
              s.videoLength != null &&
              (s.videoLength! - length).abs() <= const Duration(seconds: 30) &&
              plausibleSpan(s, length),
        );
  final kept = <SkipSpan>[];
  for (final s in picked.toList()..sort((a, b) => a.start.compareTo(b.start))) {
    if (kept.isNotEmpty && s.start < kept.last.end) continue;
    kept.add(
      s.end > length
          ? SkipSpan(s.kind, s.start, length, videoLength: s.videoLength)
          : s,
    );
  }
  return kept;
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
      final ep = episode.round();
      // AniSkip picks the times entered on videos about this long.
      final matched = await _ask(mal, ep, length.inSeconds);
      // 0 asks for the most-voted times, whatever the video length.
      final overall = trustworthy(matched, length)
          ? const <SkipSpan>[]
          : await _ask(mal, ep, 0);
      return chooseSkips(matched, overall, length);
    } catch (e) {
      debugPrint('SkipTimes: $e');
      return const [];
    }
  }

  static Future<List<SkipSpan>> _ask(int mal, int episode, int seconds) async {
    final types = [
      'op',
      'ed',
      'mixed-op',
      'mixed-ed',
      'recap',
    ].map((t) => 'types%5B%5D=$t').join('&');
    final url = Uri.parse(
      'https://api.aniskip.com/v2/skip-times/$mal/$episode'
      '?$types&episodeLength=$seconds',
    );
    final res = await http.get(url).timeout(const Duration(seconds: 10));
    // 404 means nobody has added times for this episode yet.
    return res.statusCode == 200 ? parseSkipTimes(res.body) : const [];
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
