import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../data/anilist.dart';
import '../data/anime.dart';
import '../data/source_links.dart';
import '../data/source_search.dart';
import '../engine/engine.dart';
import '../widgets/anime_card.dart';
import '../widgets/kind_switch.dart';
import '../widgets/layout.dart';
import '../widgets/show_card.dart';
import '../widgets/skeleton.dart';
import 'source_screen.dart';

/// Searches by title: on AniList as you type, or on all your sources at once.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.onSources = false});

  /// Start on your sources and not on AniList.
  final bool onSources;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  Timer? _debounce;
  Future<List<Anime>>? _results;
  String _text = '';
  late bool _onSources = widget.onSources;

  bool get _manga => AppSettings.manga.value;
  final _bar = TextEditingController();

  /// Fills in a recent search and runs it.
  void _again(String text) {
    _bar.text = text;
    _bar.selection = TextSelection.collapsed(offset: text.length);
    AppSettings.rememberSearch(text, manga: _manga);
    _search(text);
  }

  final _sources = SourceSearch(Engine.search);

  /// Waits until you stop typing, so we don't send a request per letter.
  /// Sources get a little longer: every one of them is asked.
  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(Duration(milliseconds: _onSources ? 700 : 400), () {
      if (mounted) _search(text.trim());
    });
  }

  void _search(String text) {
    _debounce?.cancel();
    setState(() {
      _text = text;
      final ready = text.length >= 2;
      if (!_onSources) {
        _results = ready ? AniList.search(text, manga: _manga) : null;
      }
    });
    if (_onSources && _sources.query != text) _searchSources();
  }

  void _searchSources() {
    final last = SourceLinks.lastSource(manga: _manga);
    // The one you used last comes first.
    final all = Engine.sources.value.visible(
      adult: AppSettings.adultSources.value,
      manga: _manga,
    )..sort((a, b) => (b.key == last ? 1 : 0) - (a.key == last ? 1 : 0));
    _sources.run(_text.length < 2 ? '' : _text, all);
  }

  @override
  void initState() {
    super.initState();
    Engine.sources.addListener(_onSourcesReady);
    AppSettings.manga.addListener(_onKind);
  }

  /// Sources can still be starting when you search.
  void _onSourcesReady() {
    if (!_onSources || _text.length < 2 || _sources.results.isNotEmpty) return;
    if (Engine.sources.value.installedFor(manga: _manga).isNotEmpty) {
      _searchSources();
    }
  }

  /// Anime and manga have their own results.
  void _onKind() {
    AppSettings.rememberSearch(_text, manga: !_manga);
    _results = null;
    _sources.run('', const []);
    _search(_text);
  }

  void _switch(bool onSources) {
    if (_onSources == onSources) return;
    setState(() => _onSources = onSources);
    _search(_text);
  }

  @override
  void dispose() {
    // What you were looking at when you left counts as a search.
    AppSettings.rememberSearch(_text, manga: _manga);
    _bar.dispose();
    _debounce?.cancel();
    Engine.sources.removeListener(_onSourcesReady);
    AppSettings.manga.removeListener(_onKind);
    _sources.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: SearchBar(
            // Fits inside the bar with its border.
            constraints: const BoxConstraints(minHeight: 48, maxHeight: 48),
            autoFocus: true,
            controller: _bar,
            hintText: _onSources
                ? 'Search your sources'
                : _manga
                ? 'Search manga'
                : 'Search anime',
            leading: const Icon(Icons.search_rounded),
            elevation: const WidgetStatePropertyAll(0),
            onChanged: _onChanged,
            onSubmitted: (t) {
              AppSettings.rememberSearch(t, manga: _manga);
              _search(t.trim());
            },
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: PageBody(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  for (final (label, sources) in const [
                    ('AniList', false),
                    ('Your sources', true),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: _onSources == sources,
                        onSelected: (_) => _switch(sources),
                      ),
                    ),
                  const Spacer(),
                  const KindButton(),
                ],
              ),
            ),
          ),
        ),
      ),
      body: PageBody(child: _onSources ? _sourcesBody() : _aniListBody()),
    );
  }

  Widget _hint(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );

  /// Your recent searches, or [empty] when there are none.
  Widget _recent(String empty) {
    final recent = AppSettings.recentSearches(manga: _manga);
    if (recent.isEmpty) return _hint(empty);
    final theme = Theme.of(context);
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: 4, bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Recent',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: () =>
                    setState(() => AppSettings.forgetSearches(manga: _manga)),
                child: const Text('Clear'),
              ),
            ],
          ),
        ),
        for (final r in recent)
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: Text(r, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.north_west_rounded, size: 18),
            onTap: () => _again(r),
          ),
      ],
    );
  }

  // ------------------------------------------------------------ your sources

  Widget _sourcesBody() {
    return ListenableBuilder(
      listenable: Listenable.merge([Engine.sources, _sources]),
      builder: (context, _) {
        if (!Engine.supported) {
          return _hint('Sources can be searched on the phone');
        }
        final state = Engine.sources.value;
        if (state.installedFor(manga: _manga).isEmpty) {
          return _hint(
            state.loading
                ? 'Starting your sources…'
                : 'Install a source in Browse to search it',
          );
        }
        if (_sources.results.isEmpty) {
          if (_text.isEmpty) {
            return _recent(
              'Type a title to look on every source you installed',
            );
          }
          return _hint(
            _text.isEmpty
                ? 'Type a title to look on every source you installed'
                : 'Keep typing…',
          );
        }
        return SourceResults(search: _sources);
      },
    );
  }

  // ----------------------------------------------------------------- AniList

  Widget _aniListBody() {
    if (_results == null) {
      if (_text.isEmpty) return _recent('Type a title, e.g. "Frieren"');
      return _hint(
        _text.isEmpty ? 'Type a title, e.g. "Frieren"' : 'Keep typing…',
      );
    }
    return FutureBuilder<List<Anime>>(
      future: _results,
      builder: (context, snap) {
        // A new search keeps the old answer around until it's done.
        final done = snap.connectionState == ConnectionState.done;
        if (done && snap.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text("Couldn't reach AniList"),
                TextButton.icon(
                  onPressed: () => setState(
                    () => _results = AniList.search(_text, manga: _manga),
                  ),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          );
        }
        if (!done) {
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            gridDelegate: coverGridDelegate,
            itemCount: 9,
            itemBuilder: (_, _) => const SkeletonCard(),
          );
        }
        final items = snap.data!;
        if (items.isEmpty) return _hint('No results for "$_text"');
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          gridDelegate: coverGridDelegate,
          itemCount: items.length,
          itemBuilder: (_, i) =>
              AnimeCard(anime: items[i], heroPrefix: 'search'),
        );
      },
    );
  }
}

/// A row of shows per source. Sources without results are named at the end.
class SourceResults extends StatelessWidget {
  const SourceResults({super.key, required this.search});

  final SourceSearch search;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = [
      for (final r in search.results)
        if (!r.empty && r.problem == null) r,
      // Broken ones out of the way.
      for (final r in search.results)
        if (r.problem != null) r,
    ];
    final empty = [
      for (final r in search.results)
        if (r.empty) r.source.name,
    ];
    return ListView(
      padding: EdgeInsets.only(
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        for (final r in rows)
          _ResultRow(key: ValueKey(r.source.key), search: search, result: r),
        if (empty.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
            child: Text(
              'No results on ${empty.join(', ')}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({super.key, required this.search, required this.result});

  final SourceSearch search;
  final SourceResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final r = result;
    final problem = r.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(
            r.source.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
          subtitle: Text(
            '${languageName(r.source.lang)} · ${r.source.kind}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          trailing: problem != null
              ? TextButton(
                  onPressed: () => search.retry(r),
                  child: const Text('Retry'),
                )
              : const Icon(Icons.chevron_right_rounded),
          // All of this source's results.
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  SourceScreen(source: r.source, query: search.query),
            ),
          ),
        ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              problem,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          )
        else
          SizedBox(
            height: 180 + MediaQuery.textScalerOf(context).scale(36),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: r.loading ? 4 : r.shows.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => SizedBox(
                width: 112,
                child: r.loading
                    ? const SkeletonCard()
                    : ShowCard(source: r.source, show: r.shows[i]),
              ),
            ),
          ),
      ],
    );
  }
}
