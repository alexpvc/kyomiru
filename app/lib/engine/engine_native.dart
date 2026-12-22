import 'dart:async';

import 'package:dartotsu_extension_bridge/Extensions/RepoGuard.dart';
import 'package:dartotsu_extension_bridge/Network/MClient.dart';
import 'package:dartotsu_extension_bridge/dartotsu_extension_bridge.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../data/matching.dart';
import '../data/source_health.dart';
import 'app_network.dart';
import 'repo_info.dart';
import 'runtimes.dart';

export 'repo_info.dart';

/// Phone: the real engine (our pinned copy in D:\AnimeApp\vendor).
class Engine {
  Engine._();

  static const supported = true;

  static String? _problem;

  /// Set when the engine failed to start, for showing in the UI.
  static String? get problem => _problem;

  static final _ready = Completer<bool>();

  /// Every anime and manga repo the user added, across all ecosystems.
  static final ValueNotifier<List<RepoInfo>> repos = ValueNotifier(const []);

  /// Engine parts that can run anime, in the order we try them when a
  /// link's format can't be recognised up front.
  static const _animeManagers = ['aniyomi', 'mangayomi', 'cloudstream', 'sora'];
  static const _mangaManagers = ['aniyomi', 'mangayomi', 'aidoku', 'sora'];

  static const _types = [ItemType.anime, ItemType.manga];

  static const _kindNames = {
    'aniyomi': 'Aniyomi',
    'mangayomi': 'Mangayomi',
    'cloudstream': 'CloudStream',
    'sora': 'Sora',
    'aidoku': 'Aidoku',
  };

  /// Starts the engine once at launch. A failure is remembered instead of
  /// crashing, so the rest of the app (AniList, library) still works.
  static Future<void> init() async {
    try {
      await DartotsuExtensionBridge.init(
        // Required in practice: the engine's built-in fallback client can't
        // open https:// links (see app_network.dart).
        network: AppNetwork(),
        onLog: (log, _) => debugPrint('[engine] $log'),
      );
      Runtimes.pin();
      _refresh();
      _ready.complete(true);
      unawaited(refreshSources());
    } catch (e) {
      _problem = 'The extension engine could not start: $e';
      debugPrint('[engine] $_problem');
      _ready.complete(false);
    }
  }

  static Future<void> _whenReady() async {
    if (!await _ready.future) {
      throw RepoError(_problem ?? 'The extension engine is not running');
    }
  }

  static List<Extension> _managers(ItemType type) {
    final all = DartotsuExtensionBridge.extensions.managers;
    return [
      for (final id in type == ItemType.manga ? _mangaManagers : _animeManagers)
        ...all.where((m) => m.id == id && m.supports(type)),
    ];
  }

  static RepoInfo _info(Extension m, Repo r, ItemType type) => RepoInfo(
    url: r.url,
    name: repoDisplayName(r.name, r.url),
    kind: _kindNames[m.id] ?? m.name,
    managerId: m.id,
    iconUrl: r.iconUrl,
    manga: type == ItemType.manga,
  );

  static void _refresh() {
    repos.value = List.unmodifiable([
      for (final t in _types)
        for (final m in _managers(t))
          for (final r in m.loadRepos(t)) _info(m, r, t),
    ]);
  }

  /// Adds whatever repo link was pasted, for its anime sources, its manga
  /// sources or both.
  static Future<RepoAdded> addRepo(String input) async {
    await _whenReady();

    final String url;
    try {
      url = normalizeRepoUrl(input);
    } on RepoException catch (e) {
      throw RepoError(e.message);
    }

    // Read the index once to recognise its format.
    final format = await _sniff(url);
    RepoAdded? anime, manga;
    RepoError? problem;
    for (final t in _types) {
      try {
        final added = await _addAs(url, t, format);
        t == ItemType.manga ? manga = added : anime = added;
      } on RepoError catch (e) {
        problem ??= e;
      }
    }
    if (anime == null && manga == null) {
      // Each half only says it found none of its own.
      if (problem!.message.startsWith('This repository has no')) {
        throw const RepoError(
          'This repository has no anime or manga sources this app can use.',
        );
      }
      throw problem;
    }
    // A new half of a repo counts as added.
    final fresh = [?anime, ?manga].where((a) => !a.alreadyAdded).firstOrNull;
    if (fresh != null) unawaited(refreshSources());
    return RepoAdded(
      (fresh ?? anime ?? manga)!.repo,
      anime == null || (fresh != null && anime.alreadyAdded)
          ? 0
          : anime.sourceCount,
      mangaCount: manga == null || (fresh != null && manga.alreadyAdded)
          ? 0
          : manga.sourceCount,
      alreadyAdded: fresh == null,
    );
  }

  /// Adds a repo for one kind: works out which ecosystem it belongs to and
  /// hands it to that part of the engine.
  static Future<RepoAdded> _addAs(
    String url,
    ItemType type,
    RepoFormat? format,
  ) async {
    final managers = _managers(type);

    // Already added under some engine part? Compared by where the repo
    // lives, not the exact file: the engine may have saved a different index
    // file or a mirror of the same repo.
    final key = repoKey(url);
    for (final m in managers) {
      final existing = m.loadRepos(type).where((r) => repoKey(r.url) == key);
      if (existing.isNotEmpty) {
        return RepoAdded(
          _info(m, existing.first, type),
          _sourceCount(m, existing.first, type),
          alreadyAdded: true,
        );
      }
    }

    final ordered = [
      // The engine part that reads this format goes first...
      ...managers.where(
        (m) => format != null && m.repoFormats.contains(format),
      ),
      // ...then the rest, in case the format wasn't recognised.
      ...managers.where(
        (m) => format == null || !m.repoFormats.contains(format),
      ),
    ];
    if (ordered.isEmpty) {
      throw const RepoError('No extension support is available');
    }
    if (format != null && !ordered.first.repoFormats.contains(format)) {
      throw RepoError(
        'This is a ${format.label} repository, which has no sources '
        'this app can use.',
      );
    }

    RepoException? firstError;
    for (final m in ordered) {
      try {
        final before = {for (final r in m.loadRepos(type)) r.url};
        await m.addRepo(url, type).drain<void>();
        _refresh();
        final now = m.loadRepos(type);
        // The engine saves the index URL that actually worked (for Aniyomi
        // repos that can be index.pb or a mirror), not always the one pasted,
        // so look for whatever is new rather than for the pasted link.
        final added = now.where((r) => !before.contains(r.url)).firstOrNull;
        if (added != null) {
          return RepoAdded(_info(m, added, type), _sourceCount(m, added, type));
        }
        // No error and nothing new: the engine found it already added.
        final same = now.where((r) => repoKey(r.url) == key).firstOrNull;
        if (same != null) {
          return RepoAdded(
            _info(m, same, type),
            _sourceCount(m, same, type),
            alreadyAdded: true,
          );
        }
      } on RepoException catch (e) {
        // The matching engine part's message is the useful one; keep it.
        firstError ??= e;
        // A recognised format that failed won't work elsewhere either.
        if (format != null && m.repoFormats.contains(format)) break;
      } catch (e) {
        firstError ??= RepoException('Could not add the repository: $e');
      }
    }
    throw RepoError(
      firstError?.message ?? 'This link is not a repository this app can read.',
    );
  }

  /// Sources a repo offers: the count the engine saved with it, or
  /// the loaded list when it is the engine part's current repo.
  static int _sourceCount(Extension m, Repo r, ItemType type) {
    final saved = int.tryParse(r.extensions ?? '');
    if (saved != null) return saved;
    if (m.state(type).activeRepo.value?.url == r.url) {
      return m.state(type).rawAvailable.value.length;
    }
    return 0;
  }

  /// Downloads the index and guesses its format; null when it can't tell
  /// (some repos are a folder link, not one file, and are found later).
  static Future<RepoFormat?> _sniff(String url) async {
    try {
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      return detectRepoFormat(res.bodyBytes, url: url);
    } catch (_) {
      return null;
    }
  }

  static Future<void> removeRepo(RepoInfo repo) async {
    await _whenReady();
    final type = repo.manga ? ItemType.manga : ItemType.anime;
    final m = _managers(type).where((m) => m.id == repo.managerId).firstOrNull;
    await m?.removeRepo(repo.url, type);
    _refresh();
    unawaited(refreshSources());
  }

  // ---------------------------------------------------------------- sources

  /// Installed and installable sources, across every repo.
  static final ValueNotifier<SourcesState> sources = ValueNotifier(
    const SourcesState(loading: true),
  );

  /// The engine's own objects behind each [SourceInfo.key]; `key#new` is
  /// the newer repo version of an installed source.
  static final _engineSources = <String, Source>{};

  /// These engine parts start a Java runtime (downloaded on first use), so
  /// they're only started once you have a repo for them.
  static const _heavy = {'aniyomi', 'cloudstream'};

  static String _sourceKey(Extension m, Source s, ItemType type) =>
      '${m.id}:${type == ItemType.manga ? 'manga:' : ''}${s.id}';

  static SourceInfo _sourceInfo(
    Extension m,
    Source s,
    ItemType type, {
    required bool installed,
    String? updateTo,
    Source? inRepo,
  }) => SourceInfo(
    key: _sourceKey(m, s, type),
    manga: type == ItemType.manga,
    name: s.name ?? 'Unnamed source',
    lang: (s.lang ?? 'all').toLowerCase(),
    version: s.version ?? '?',
    kind: _kindNames[m.id] ?? m.name,
    repoUrl: s.repo ?? '',
    installed: installed,
    updateTo: updateTo,
    // Installed packages don't always say; the repo does.
    iconUrl: (s.iconUrl?.startsWith('http') ?? false)
        ? s.iconUrl
        : inRepo?.iconUrl ?? s.iconUrl,
    nsfw: (s.isNsfw ?? false) || (inRepo?.isNsfw ?? false),
  );

  static Future<void>? _refreshing;

  /// Reads every repo again and works out what's installed, installable and
  /// updatable. Calls made while one is running share it.
  static Future<void> refreshSources() =>
      _refreshing ??= _refreshSources().whenComplete(() => _refreshing = null);

  static Future<void> _refreshSources() async {
    if (!await _ready.future) {
      sources.value = SourcesState(problems: [?_problem]);
      return;
    }
    final old = sources.value;
    sources.value = SourcesState(
      installed: old.installed,
      available: old.available,
      loading: true,
    );

    final installed = <SourceInfo>[];
    final available = <SourceInfo>[];
    final problems = <String>[];
    final objects = <String, Source>{};

    for (final (type, m) in [
      for (final t in _types)
        for (final m in _managers(t)) (t, m),
    ]) {
      final repos = m.loadRepos(type);
      if (repos.isEmpty && _heavy.contains(m.id)) continue;
      final kind = _kindNames[m.id] ?? m.name;
      try {
        await Runtimes.prepare(m);
        if (!await m.ensureInitialized()) {
          problems.add(
            '$kind sources could not start: ${m.initError ?? 'no reason given'}',
          );
          continue;
        }
        await m.fetchInstalledExtensions(type);
      } catch (e) {
        problems.add('$kind sources could not start: $e');
        continue;
      }

      // Show what's installed right away; reading repos can take a while.
      final have = m.state(type).installed.value;
      for (final s in have) {
        if (s.id != null) _engineSources[_sourceKey(m, s, type)] = s;
      }
      // The old Available list may still hold a source just installed.
      sources.value = SourcesState.listing(
        installed: [
          ...sources.value.installed.where(
            (i) =>
                i.manga != (type == ItemType.manga) ||
                !i.key.startsWith('${m.id}:'),
          ),
          for (final s in have)
            if (s.id != null) _sourceInfo(m, s, type, installed: true),
        ],
        available: sources.value.available,
        loading: true,
      );

      // Newest version of each source across this part's repos.
      final newest = <String, Source>{};
      for (final r in repos) {
        try {
          for (final s in await m.fetchRepo(r, type)) {
            final id = s.id;
            if (id == null) continue;
            final seen = newest[id];
            if (seen == null ||
                m.compareVersions(s.version ?? '0', seen.version ?? '0') > 0) {
              newest[id] = s;
            }
          }
        } catch (e) {
          problems.add('${repoDisplayName(r.name, r.url)} could not be read');
        }
      }

      final installedIds = <String>{};
      for (final s in m.state(type).installed.value) {
        if (s.id == null) continue;
        installedIds.add(s.id!);
        final key = _sourceKey(m, s, type);
        objects[key] = s;
        final fresh = newest[s.id];
        final newer =
            fresh != null &&
            m.compareVersions(fresh.version ?? '0', s.version ?? '0') > 0;
        if (newer) objects['$key#new'] = fresh;
        installed.add(
          _sourceInfo(
            m,
            s,
            type,
            installed: true,
            updateTo: newer ? fresh.version : null,
            inRepo: fresh,
          ),
        );
      }
      for (final s in newest.values) {
        if (installedIds.contains(s.id)) continue;
        objects[_sourceKey(m, s, type)] = s;
        available.add(_sourceInfo(m, s, type, installed: false));
      }
    }

    int byName(SourceInfo a, SourceInfo b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());
    _engineSources
      ..clear()
      ..addAll(objects);
    sources.value = SourcesState.listing(
      installed: installed..sort(byName),
      available: available..sort(byName),
      problems: problems,
    );
  }

  static (Extension, Source) _resolve(String key) {
    final parts = key.split(':');
    final type = parts.length > 2 && parts[1] == 'manga'
        ? ItemType.manga
        : ItemType.anime;
    final m = _managers(type).where((m) => m.id == parts.first).firstOrNull;
    final s = _engineSources[key];
    if (m == null || s == null) {
      throw const RepoError('This source is no longer available; refresh');
    }
    return (m, s);
  }

  /// Installs a source, reporting progress from 0 to 1.
  static Future<void> install(
    SourceInfo source, {
    void Function(double)? onProgress,
  }) async {
    await _whenReady();
    final (m, s) = _resolve(source.key);
    await m.installSource(s).forEach((p) => onProgress?.call(p));
    await refreshSources();
  }

  /// Replaces an installed source with its newer repo version.
  static Future<void> update(
    SourceInfo source, {
    void Function(double)? onProgress,
  }) async {
    await _whenReady();
    final (m, _) = _resolve(source.key);
    final fresh = _engineSources['${source.key}#new'];
    if (fresh == null) return;
    await m.updateSource(fresh).forEach((p) => onProgress?.call(p));
    await refreshSources();
  }

  static Future<void> uninstall(SourceInfo source) async {
    await _whenReady();
    final (m, s) = _resolve(source.key);
    await m.uninstallSource(s);
    await refreshSources();
  }

  // --------------------------------------------------------------- settings

  /// What an installed source lets you set. Empty when it has no settings.
  static Future<List<SourceSetting>> settings(SourceInfo source) async {
    await _whenReady();
    final (_, s) = _resolve(source.key);
    return [for (final p in await s.methods.getPreference()) ?_setting(p)];
  }

  static SourceSetting? _setting(SourcePreference p) {
    final key = p.key;
    if (key == null) return null;
    SourceSetting make(
      SettingKind kind,
      String? title,
      String? summary,
      Object value, [
      List<({String label, String value})> options = const [],
    ]) => SourceSetting(
      key: key,
      kind: kind,
      title: (title?.trim().isNotEmpty ?? false) ? title!.trim() : key,
      summary: summary?.trim() ?? '',
      value: value,
      options: options,
      raw: p,
    );

    final check = p.checkBoxPreference;
    if (check != null) {
      return make(
        SettingKind.toggle,
        check.title,
        check.summary,
        check.value ?? false,
      );
    }
    final toggle = p.switchPreferenceCompat;
    if (toggle != null) {
      return make(
        SettingKind.toggle,
        toggle.title,
        toggle.summary,
        toggle.value ?? false,
      );
    }
    final list = p.listPreference;
    if (list != null) {
      final options = settingOptions(list.entries, list.entryValues);
      if (options.isEmpty) return null;
      final i = list.valueIndex ?? -1;
      // The index is what Mangayomi keeps current; the others fill in both.
      final value = i >= 0 && i < options.length
          ? options[i].value
          : list.value ?? options.first.value;
      return make(SettingKind.choice, list.title, list.summary, value, options);
    }
    final multi = p.multiSelectListPreference;
    if (multi != null) {
      return make(SettingKind.multi, multi.title, multi.summary, [
        ...?multi.values,
      ], settingOptions(multi.entries, multi.entryValues));
    }
    final text = p.editTextPreference;
    if (text != null) {
      return make(
        SettingKind.text,
        text.title ?? text.dialogTitle,
        text.summary ?? text.dialogMessage,
        text.value ?? text.text ?? '',
      );
    }
    return null;
  }

  static Future<void> saveSetting(
    SourceInfo source,
    SourceSetting setting,
    Object value,
  ) async {
    await _whenReady();
    final (_, s) = _resolve(source.key);
    final raw = setting.raw! as SourcePreference;
    if (!await s.methods.setPreference(raw, value)) {
      throw const RepoError('The source refused this value');
    }
  }

  // -------------------------------------------------------------- catalogue

  static SourcePage _page(Pages p) => SourcePage([
    for (final d in p.list)
      if (d.url != null)
        SourceShow(
          title: (d.title?.trim().isNotEmpty ?? false) ? d.title! : 'Untitled',
          url: d.url!,
          cover: d.cover,
        ),
  ], hasNextPage: p.hasNextPage);

  /// A page of what's popular on an installed source.
  static Future<SourcePage> popular(SourceInfo source, int page) async {
    await _whenReady();
    final (_, s) = _resolve(source.key);
    return _watch(source, () async => _page(await s.methods.getPopular(page)));
  }

  /// Notes whether the source's site answered, for Browse to mark dead ones.
  static Future<T> _watch<T>(SourceInfo source, Future<T> Function() f) async {
    try {
      final r = await f();
      SourceHealth.instance.worked(source.key);
      return r;
    } catch (e) {
      SourceHealth.instance.failed(source.key, sourceProblem(e));
      rethrow;
    }
  }

  /// A show's episodes on an installed source, oldest first. [total] is
  /// AniList's episode count (0 when unknown), used to line up numbering.
  static Future<List<SourceEpisode>> episodes(
    SourceInfo source,
    SourceShow show, {
    int total = 0,
  }) async {
    await _whenReady();
    final (_, s) = _resolve(source.key);
    final detail = await s.methods.getDetail(
      DMedia(title: show.title, url: show.url, cover: show.cover),
    );
    double? numberOf(DEpisode e) {
      final n = double.tryParse(e.episodeNumber);
      if (n != null && n.isFinite && n >= 0) return n;
      return source.manga ? chapterNumberIn(e.name ?? '') : null;
    }

    var list = [
      for (final e in detail.episodes ?? const <DEpisode>[])
        if (e.url != null) e,
    ];
    if (listedNewestFirst(list.map(numberOf).toList())) {
      list = list.reversed.toList();
    }
    // Chapters count on through the whole story, so theirs are used as given.
    final numbers = source.manga
        ? list.map(numberOf).toList()
        : numberEpisodes(list.map(numberOf).toList(), total: total);
    return [
      for (final (i, e) in list.indexed)
        SourceEpisode(
          url: e.url!,
          name: e.name?.trim() ?? '',
          number: numbers[i],
          thumbnail: e.thumbnail,
          filler: e.filler ?? false,
          group: e.scanlator?.trim() ?? '',
        ),
    ];
  }

  /// A chapter's pages, in reading order.
  static Future<List<SourcePageImage>> pages(
    SourceInfo source,
    SourceEpisode chapter,
  ) async {
    await _whenReady();
    final (_, s) = _resolve(source.key);
    final found = await s.methods.getPageList(
      DEpisode(
        url: chapter.url,
        name: chapter.name,
        scanlator: chapter.group.isEmpty ? null : chapter.group,
        episodeNumber: chapter.number?.toString() ?? '',
      ),
    );
    return [
      for (final p in found)
        if (p.url.isNotEmpty)
          SourcePageImage(
            url: p.url,
            headers: p.headers ?? const {},
            process: p.process,
          ),
    ];
  }

  static final _pageClient = MClient.init();

  /// Downloads one page.
  static Future<Uint8List> pageBytes(SourcePageImage page) async {
    final res = await _pageClient
        .get(Uri.parse(page.url), headers: page.headers)
        .timeout(const Duration(seconds: 40));
    if (res.statusCode != 200) {
      throw RepoError('HTTP error ${res.statusCode}');
    }
    final process = page.process;
    return process == null ? res.bodyBytes : process(res.bodyBytes);
  }

  /// The ways to play an episode, in the source's own order.
  static Future<List<SourceVideo>> videos(
    SourceInfo source,
    SourceEpisode episode,
  ) async {
    await _whenReady();
    final (_, s) = _resolve(source.key);
    final found = await s.methods.getVideoList(
      DEpisode(
        url: episode.url,
        name: episode.name,
        thumbnail: episode.thumbnail,
        episodeNumber: episode.number?.toString() ?? '',
      ),
    );
    List<SourceTrack> tracks(List<Track>? list) => [
      for (final t in list ?? const <Track>[])
        if (t.file?.isNotEmpty ?? false)
          SourceTrack(url: t.file!, label: t.label ?? ''),
    ];
    return [
      for (final (i, v) in found.indexed)
        if (v.url.isNotEmpty)
          SourceVideo(
            url: v.url,
            label: serverLabel(
              [v.quality.isNotEmpty ? v.quality : (v.title ?? '')].firstWhere(
                (l) => l.isNotEmpty,
                orElse: () => 'Server ${i + 1}',
              ),
            ),
            headers: v.headers ?? const {},
            subtitles: tracks(v.subtitles),
            audios: tracks(v.audios),
          ),
    ];
  }

  /// Searches an installed source by title.
  static Future<SourcePage> search(
    SourceInfo source,
    String query,
    int page,
  ) async {
    await _whenReady();
    final (_, s) = _resolve(source.key);
    return _watch(
      source,
      () async => _page(await s.methods.search(query, page, const [])),
    );
  }
}
