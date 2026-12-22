import 'dart:async';

import 'package:flutter/services.dart';

/// One extension repository the user added, as the app shows it.
class RepoInfo {
  const RepoInfo({
    required this.url,
    required this.name,
    required this.kind,
    required this.managerId,
    this.iconUrl,
    this.manga = false,
  });

  final String url;

  /// The repo's own name, or a short form of its link when it has none.
  final String name;

  /// Which ecosystem it belongs to: "Aniyomi", "Mangayomi", "CloudStream"...
  final String kind;

  /// The engine part that runs it (internal id).
  final String managerId;

  /// Added for its manga sources.
  final bool manga;

  final String? iconUrl;
}

/// What adding a repo produced.
class RepoAdded {
  const RepoAdded(
    this.repo,
    this.sourceCount, {
    this.mangaCount = 0,
    this.alreadyAdded = false,
  });

  final RepoInfo repo;

  /// How many anime sources it offers.
  final int sourceCount;

  /// How many manga sources it offers.
  final int mangaCount;

  final bool alreadyAdded;
}

/// One anime or manga source from a repo: installed, or available to install.
class SourceInfo {
  const SourceInfo({
    required this.key,
    required this.name,
    required this.lang,
    required this.version,
    required this.kind,
    required this.repoUrl,
    required this.installed,
    this.updateTo,
    this.iconUrl,
    this.nsfw = false,
    this.manga = false,
  });

  /// Has manga, not anime.
  final bool manga;

  /// Unique across engine parts: `part:sourceId` (`part:manga:sourceId`).
  final String key;
  final String name;

  /// Language code from the repo, e.g. "en", "all", "pt-br".
  final String lang;
  final String version;

  /// "Aniyomi", "Mangayomi", "CloudStream" or "Sora".
  final String kind;
  final String repoUrl;
  final bool installed;

  /// Newer version in the repo, when an installed source can be updated.
  final String? updateTo;
  final String? iconUrl;

  /// Marked 18+ by its repo. Many repos put this on ordinary sites too, as
  /// "may have some 18+ shows".
  final bool nsfw;

  /// A site for adults only, as far as its name tells.
  bool get adultOnly =>
      nsfw &&
      RegExp(
        r'hentai|hanime|rule ?34|oppai|hstream|haho|porn|xxx|doujin',
        caseSensitive: false,
      ).hasMatch(name);
}

/// Why a source failed, in words that say what to do.
String sourceProblem(Object e) {
  final text = e is PlatformException ? (e.message ?? e.code) : '$e';
  final t = text.toLowerCase();
  if (e is TimeoutException || t.contains('timeout')) {
    return 'Took too long to answer';
  }
  if (t.contains('unable to resolve host')) {
    return 'Its site is gone, or you\'re offline';
  }
  if (t.contains('json') || t.contains('unexpected token')) {
    return 'Its site changed; update this source or use another';
  }
  if (t.contains('cloudflare') || t.contains('http error 403')) {
    return 'Its site blocked the request';
  }
  final code = RegExp(r'http error (\d{3})').firstMatch(t)?[1];
  if (code != null) return 'Its site answered with an error ($code)';
  return text;
}

/// Everything the Sources page shows.
class SourcesState {
  const SourcesState({
    this.installed = const [],
    this.available = const [],
    this.loading = false,
    this.problems = const [],
  });

  /// The state Browse shows: one entry per source. A source that is
  /// installed is dropped from [available], and repeats are dropped, so no
  /// source is ever listed twice (two tiles with the same key make the
  /// whole Browse list fail to draw, e.g. just after an install).
  factory SourcesState.listing({
    required Iterable<SourceInfo> installed,
    required Iterable<SourceInfo> available,
    bool loading = false,
    List<String> problems = const [],
  }) {
    final seen = <String>{};
    return SourcesState(
      installed: [
        for (final s in installed)
          if (seen.add(s.key)) s,
      ],
      available: [
        for (final s in available)
          if (seen.add(s.key)) s,
      ],
      loading: loading,
      problems: problems,
    );
  }

  final List<SourceInfo> installed;
  final List<SourceInfo> available;

  /// Installed anime sources, or the manga ones.
  List<SourceInfo> installedFor({required bool manga}) => [
    for (final s in installed)
      if (s.manga == manga) s,
  ];

  /// Installed sources to list and search. With 18+ sources off, adult-only
  /// sites are left out; ordinary sites that carry the mark stay.
  List<SourceInfo> visible({required bool adult, bool manga = false}) => [
    for (final s in installedFor(manga: manga))
      if (adult || !s.adultOnly) s,
  ];

  /// Where the app looks for an AniList show by itself: never adult-only
  /// sites, since those shows aren't on them.
  List<SourceInfo> matchable({bool manga = false}) =>
      visible(adult: false, manga: manga);
  final bool loading;

  /// Repos that couldn't be read this time, as messages for the user.
  final List<String> problems;
}

/// One show in a source's catalogue.
class SourceShow {
  const SourceShow({required this.title, required this.url, this.cover});

  final String title;

  /// The source's own link for the show (passed back to load details).
  final String url;
  final String? cover;
}

/// One episode (or chapter) on a source.
class SourceEpisode {
  const SourceEpisode({
    required this.url,
    required this.name,
    this.number,
    this.thumbnail,
    this.filler = false,
    this.group = '',
  });

  /// Who translated it (manga).
  final String group;

  /// The source's own link (passed back to get the video or pages).
  final String url;
  final String name;

  /// Episode number as the app counts it; null when the source gives none.
  final double? number;
  final String? thumbnail;
  final bool filler;
}

/// One way to play an episode: a server, quality or language.
class SourceVideo {
  const SourceVideo({
    required this.url,
    required this.label,
    this.headers = const {},
    this.subtitles = const [],
    this.audios = const [],
  });

  final String url;
  final String label;

  /// Sent with the video request; many servers refuse it without them.
  final Map<String, String> headers;
  final List<SourceTrack> subtitles;
  final List<SourceTrack> audios;
}

/// One page of a chapter, as the source gives it.
class SourcePageImage {
  const SourcePageImage({
    required this.url,
    this.headers = const {},
    this.process,
  });

  final String url;
  final Map<String, String> headers;

  /// Puts the downloaded picture in order, for sources that scramble theirs.
  final Future<Uint8List> Function(Uint8List)? process;
}

/// A chapter's number, when the source only gives it in the name:
/// "Vol.2 Ch.12.5 - Rain", "Chapter 7", "#3", "48". Null when there's none.
double? chapterNumberIn(String name) {
  for (final p in [
    r'\b(?:chapter|chap|ch|episode|ep)\.?\s*(\d+(?:\.\d+)?)',
    r'#\s*(\d+(?:\.\d+)?)',
    r'^\s*(\d+(?:\.\d+)?)\b',
  ]) {
    final m = RegExp(p, caseSensitive: false).firstMatch(name);
    if (m != null) return double.parse(m[1]!);
  }
  return null;
}

/// Some sources repeat the server's name: "HD-1 - HD-1 - Sub - 1080p".
String serverLabel(String label) {
  final parts = label.split(' - ');
  return [
    for (final (i, p) in parts.indexed)
      if (i == 0 || p.trim() != parts[i - 1].trim()) p,
  ].join(' - ');
}

/// A subtitle or audio file that comes with a video.
class SourceTrack {
  const SourceTrack({required this.url, required this.label});

  final String url;
  final String label;
}

enum SettingKind { toggle, choice, multi, text }

/// One setting a source offers (preferred server, language, domain...).
class SourceSetting {
  const SourceSetting({
    required this.key,
    required this.kind,
    required this.title,
    required this.value,
    this.summary = '',
    this.options = const [],
    this.raw,
  });

  final String key;
  final SettingKind kind;
  final String title;
  final String summary;

  /// A bool for a toggle, a list of strings for multi, otherwise a string.
  final Object value;

  /// What can be chosen: what to show, and what it's stored as.
  final List<({String label, String value})> options;

  /// The engine's own object.
  final Object? raw;

  SourceSetting withValue(Object v) => SourceSetting(
    key: key,
    kind: kind,
    title: title,
    summary: summary,
    value: v,
    options: options,
    raw: raw,
  );

  String _labelOf(String v) =>
      options.where((o) => o.value == v).firstOrNull?.label ?? v;

  /// Holds something that shouldn't be shown on screen.
  bool get secret => RegExp(
    'password|token|api ?key|secret',
    caseSensitive: false,
  ).hasMatch('$title $key');

  /// What to show under the title. Sources write "%s" for the current value.
  String get detail {
    final current = switch (kind) {
      SettingKind.toggle => '',
      SettingKind.choice => _labelOf('$value'),
      SettingKind.multi => (value as List<String>).map(_labelOf).join(', '),
      SettingKind.text when secret => '$value'.isEmpty ? '' : '••••••',
      SettingKind.text => '$value',
    };
    if (summary.contains('%s')) return summary.replaceAll('%s', current);
    // A choice is only useful when you can see what's chosen.
    return current.isEmpty ? summary : current;
  }
}

/// Lines up the labels and stored values of a setting. Odd lists (a missing
/// or shorter half) fall back to whichever half exists.
List<({String label, String value})> settingOptions(
  List<String>? labels,
  List<String>? values,
) {
  final v = values ?? labels ?? const <String>[];
  return [
    for (final (i, value) in v.indexed)
      (
        label: labels != null && i < labels.length ? labels[i] : value,
        value: value,
      ),
  ];
}

/// A page of a source's catalogue.
class SourcePage {
  const SourcePage(this.shows, {this.hasNextPage = false});

  final List<SourceShow> shows;
  final bool hasNextPage;
}

/// A readable language name for a source's language code.
String languageName(String code) {
  const names = {
    'all': 'Multi',
    'en': 'English',
    'es': 'Spanish',
    'es-419': 'Spanish (Latin America)',
    'pt': 'Portuguese',
    'pt-br': 'Portuguese (Brazil)',
    'fr': 'French',
    'de': 'German',
    'it': 'Italian',
    'ru': 'Russian',
    'ar': 'Arabic',
    'tr': 'Turkish',
    'id': 'Indonesian',
    'vi': 'Vietnamese',
    'th': 'Thai',
    'hi': 'Hindi',
    'ja': 'Japanese',
    'ko': 'Korean',
    'zh': 'Chinese',
    'pl': 'Polish',
    'uk': 'Ukrainian',
  };
  // Three-letter codes, as used inside video files.
  const long = {
    'eng': 'en',
    'spa': 'es',
    'por': 'pt',
    'fre': 'fr',
    'fra': 'fr',
    'ger': 'de',
    'deu': 'de',
    'ita': 'it',
    'rus': 'ru',
    'ara': 'ar',
    'tur': 'tr',
    'ind': 'id',
    'vie': 'vi',
    'tha': 'th',
    'hin': 'hi',
    'jpn': 'ja',
    'kor': 'ko',
    'chi': 'zh',
    'zho': 'zh',
    'pol': 'pl',
    'ukr': 'uk',
  };
  final c = code.toLowerCase();
  return names[long[c] ?? c] ?? code.toUpperCase();
}

/// Sources whose name, language or kind contains every word of [text].
List<SourceInfo> sourcesMatching(List<SourceInfo> sources, String text) {
  final words = text.toLowerCase().split(RegExp(r'\s+'))
    ..removeWhere((w) => w.isEmpty);
  if (words.isEmpty) return sources;
  return [
    for (final s in sources)
      if (words.every(
        '${s.name} ${languageName(s.lang)} ${s.kind}'.toLowerCase().contains,
      ))
        s,
  ];
}

/// A repo that couldn't be added, with a message meant for the user.
class RepoError implements Exception {
  const RepoError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Where a repo lives, ignoring which index file or mirror is used, so the
/// same repo is recognised however its link was written:
/// `raw.githubusercontent.com/O/R/main/index.min.json`,
/// `.../O/R/refs/heads/main/index.pb` and the jsDelivr mirror
/// `gcore.jsdelivr.net/gh/O/R@main/index.min.json` all give `o/r/main`.
String repoKey(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return url.trim().toLowerCase();
  var parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();

  // Drop the index file name: repos are the folder that holds it.
  if (parts.isNotEmpty &&
      RegExp(r'\.(json|pb|gz)$', caseSensitive: false).hasMatch(parts.last)) {
    parts = parts.sublist(0, parts.length - 1);
  }

  final host = uri.host.toLowerCase();
  if (host == 'raw.githubusercontent.com') {
    // owner/repo/refs/heads/branch/... -> owner/repo/branch/...
    if (parts.length > 4 && parts[2] == 'refs' && parts[3] == 'heads') {
      parts = [parts[0], parts[1], ...parts.skip(4)];
    }
    return parts.join('/').toLowerCase();
  }
  if (host.endsWith('jsdelivr.net') && parts.length >= 3 && parts[0] == 'gh') {
    // gh/owner/repo@branch/... -> owner/repo/branch/...
    final at = parts[2].split('@');
    return [
      parts[1],
      at[0],
      if (at.length > 1) at[1],
      ...parts.skip(3),
    ].join('/').toLowerCase();
  }
  return '$host/${parts.join('/')}'.toLowerCase();
}

/// A readable name from a repo link when the repo doesn't name itself:
/// `raw.githubusercontent.com/Owner/repo/...` becomes `Owner/repo`,
/// anything else its site address (with the port, if the link has one).
String shortRepoName(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if ((uri.host == 'raw.githubusercontent.com' || uri.host == 'github.com') &&
      parts.length >= 2) {
    return '${parts[0]}/${parts[1]}';
  }
  if (uri.host.isEmpty) return url;
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

/// The name to show for a repo: its own name, unless that's missing or just
/// the index file's name ("index.json"), in which case one from its link.
String repoDisplayName(String? name, String url) {
  final n = name?.trim() ?? '';
  final isFileName = RegExp(
    r'^[\w.-]+\.(json|pb|gz)$',
    caseSensitive: false,
  ).hasMatch(n);
  return n.isEmpty || isFileName ? shortRepoName(url) : n;
}
