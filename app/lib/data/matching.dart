import 'package:dartotsu_extension_bridge/Toolkit/TitleMatch.dart';

/// Scores at or above this are picked without asking.
const autoMatchScore = 80;

final _dubSub = RegExp(
  r'[\(\[]\s*(dub|sub|dubbed|subbed|uncensored|tv)\s*[\)\]]',
  caseSensitive: false,
);

/// The season a title names ("Season 2", "2nd Season", "S2", "Part 2",
/// "III"), or null when it names none.
int? seasonOfTitle(String title) {
  final t = title.toLowerCase().trim();
  for (final p in [
    RegExp(r'\bseason\s*(\d{1,2})\b'),
    RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)\s+season\b'),
    RegExp(r'\bs(\d{1,2})\b'),
    RegExp(r'\b(?:part|cour)\s*(\d{1,2})\b'),
    RegExp(r'\s([2-9])$'),
  ]) {
    final m = p.firstMatch(t);
    if (m != null) return int.parse(m[1]!);
  }
  const roman = {'ii': 2, 'iii': 3, 'iv': 4};
  final m = RegExp(r'\s(ii|iii|iv)(?=$|\s*[:\-])').firstMatch(t);
  return m == null ? null : roman[m[1]];
}

/// How well a source's title fits a show, 0 to 100. Any of [titles] may
/// match. A different season scores 0.
int matchScore(String candidate, List<String> titles) {
  final clean = candidate.replaceAll(_dubSub, ' ');
  // The main title may skip the season that another title spells out.
  final wanted = titles.map(seasonOfTitle).whereType<int>().firstOrNull ?? 1;
  if ((seasonOfTitle(clean) ?? 1) != wanted) return 0;
  final score = bestTitleRatio([clean], titles);
  // On a tie, prefer the subbed entry; dub is one tap away in the picker.
  final dub = RegExp(r'\bdub', caseSensitive: false).hasMatch(candidate);
  return dub && score > 0 ? score - 1 : score;
}

final _tail = RegExp(
  r'(?:\s*:|\s+-|\s+season\b|\s+part\b|\s+\d{1,2}(?:st|nd|rd|th)\s+season\b'
  r'|\s+(?:ii|iii|iv)$|\s+[2-9]$).*$',
  caseSensitive: false,
);

/// What to type into a source's search, best first: the full titles, then
/// their core name without season and subtitle, since many sources only find
/// exact wording.
List<String> searchQueries(List<String> titles) {
  final main = titles.take(2).map((t) => t.trim()).toList();
  return {
    ...main,
    for (final t in main) t.replaceFirst(_tail, '').trim(),
  }.where((q) => q.length >= 2).take(4).toList();
}

/// Whether a source lists its newest episode first (most do).
bool listedNewestFirst(List<double?> numbers) {
  final known = numbers.whereType<double>().toList();
  if (known.length < 2 || known.first == known.last) return true;
  return known.first > known.last;
}

/// Episode numbers for the app, given the source's own (oldest first, null
/// when the source gives none) and AniList's episode count ([total], 0 when
/// unknown).
///
/// A source that numbers a later season on from the previous one (13-24 for
/// a 12-episode season) is shifted back to 1-12.
List<double?> numberEpisodes(List<double?> raw, {required int total}) {
  final known = raw.whereType<double>().toList();
  if (known.isEmpty) {
    return [for (var i = 1; i <= raw.length; i++) i.toDouble()];
  }
  final first = known.reduce((a, b) => a < b ? a : b);
  final last = known.reduce((a, b) => a > b ? a : b);
  final continued =
      total > 0 && first > 1 && last > total && raw.length <= total + 1;
  if (!continued) return raw;
  final shift = first.floorToDouble() - 1;
  return [for (final n in raw) n == null ? null : n - shift];
}

/// Whether marking episode [n] makes sense: a whole number inside the show's
/// known range. Keeps a wrong match from completing a show.
bool canMark(double? n, int total) =>
    n != null && n >= 1 && n == n.roundToDouble() && (total <= 0 || n <= total);
