import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import '../app_settings.dart';
import '../brand.dart';
import '../data/anilist.dart';
import '../data/anilist_account.dart';
import '../data/history.dart';
import '../data/library.dart';
import '../data/anime.dart';
import '../data/ready_at_launch.dart';
import '../widgets/kind_switch.dart';
import '../widgets/layout.dart';
import '../widgets/account.dart';
import '../widgets/anime_card.dart';
import '../widgets/motion.dart';
import '../widgets/net_image.dart';
import '../widgets/skeleton.dart';
import '../theme.dart';
import 'detail_screen.dart';
import 'downloads_screen.dart';
import 'history_screen.dart';
import 'search_screen.dart';
import '../widgets/opening.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late Future<List<Anime>> _trending;
  late Future<List<Anime>> _seasonal;

  /// Your AniList "Watching" list; null while logged out.
  Future<List<Anime>>? _aniList;

  final _account = AniListAccount.instance;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(
      ReadyAtLaunch.instance.start(home: _loaded(), opening: Opening.gone),
    );
    Library.instance.addListener(_onLibraryChanged);
    History.instance.addListener(_onLibraryChanged);
    _account.listsRevision.addListener(_onAniListChanged);
    AppSettings.manga.addListener(_onKind);
  }

  @override
  void dispose() {
    Library.instance.removeListener(_onLibraryChanged);
    History.instance.removeListener(_onLibraryChanged);
    _account.listsRevision.removeListener(_onAniListChanged);
    AppSettings.manga.removeListener(_onKind);
    super.dispose();
  }

  /// Ends once every row has its answer; false when AniList can't be reached.
  Future<bool> _loaded() async {
    final rows = [_trending, _seasonal, ?_aniList];
    var online = false;
    for (final row in rows) {
      try {
        await row;
        online = true;
      } catch (_) {}
    }
    return online;
  }

  void _onLibraryChanged() => setState(() {});

  void _onAniListChanged() => setState(_loadAniList);

  void _onKind() => setState(_load);

  bool get _manga => AppSettings.manga.value;

  void _loadAniList() {
    _aniList = _account.loggedIn ? _account.watching(manga: _manga) : null;
  }

  void _load() {
    _trending = AniList.trending(manga: _manga);
    // The opening waits for this row (it never waits long).
    _trending.whenComplete(() => Opening.ready.value = true).ignore();
    // The opening's panels show the banner's picture, and trending covers
    // where there's nothing to continue.
    _trending.then((items) {
      String? art(Anime a) => a.bannerUrl ?? a.coverUrl;
      if (items.isNotEmpty) Opening.setArt(1, art(items.first));
      if (Opening.art.value[0] == null && items.length > 7) {
        Opening.setArt(0, items[6].coverUrl);
        Opening.setArt(2, items[7].coverUrl);
      }
    }).ignore();
    _seasonal = _manga ? AniList.popularManga() : AniList.seasonal();
    _loadAniList();
  }

  Future<void> _refresh() async {
    setState(_load);
    await Future.wait([_trending, _seasonal, ?_aniList])
        .catchError((_) => <List<Anime>>[]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toContinue = continueWatching(
      History.instance.kind(manga: _manga),
      Library.instance.kind(manga: _manga),
    );
    // Filled once the app checks your library for new episodes (badge feature).
    final newEpisodes = <Anime>[];
    // The first two Continue cards' pictures, for the opening's panels.
    if (!Opening.finished) {
      for (var i = 0; i < 2 && i < toContinue.length; i++) {
        final a = toContinue[i].anime;
        Opening.setArt(i == 0 ? 0 : 2, a.bannerUrl ?? a.coverUrl);
      }
    }
    final (season, year) = AniList.currentSeason();
    final seasonName = '${season[0]}${season.substring(1).toLowerCase()} $year';

    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        slivers: [
          SliverSafeArea(
            bottom: false,
            sliver: SliverToBoxAdapter(child: _Header(theme: theme)),
          ),
          SliverToBoxAdapter(
            child: _Loader(
              future: _trending,
              height: 210,
              onRetry: () => setState(_load),
              placeholder: const Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: SkeletonBox(height: 196, radius: 16),
              ),
              builder: (items) => _BannerCarousel(
                // Each kind starts at its own first banner.
                key: ValueKey(_manga),
                items: items.take(6).toList(),
              ),
            ),
          ),
          if (newEpisodes.isNotEmpty) ...[
            const SliverToBoxAdapter(child: _SectionTitle('New episodes')),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 120,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: newEpisodes.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) => _NewEpisodeCard(anime: newEpisodes[i]),
                ),
              ),
            ),
          ],
          if (toContinue.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: _SectionTitle(
                _manga ? 'Continue reading' : 'Continue watching',
              ),
            ),
            SliverToBoxAdapter(child: _ContinueRow(items: toContinue)),
          ],
          if (_aniList != null) ...[
            SliverToBoxAdapter(
              child: _SectionTitle(
                _manga ? 'Reading on AniList' : 'Watching on AniList',
              ),
            ),
            SliverToBoxAdapter(
              child: _Loader(
                future: _aniList!,
                height: 215,
                onRetry: () => setState(_loadAniList),
                placeholder: const _SkeletonRow(),
                builder: (items) => items.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        child: Text(
                          _manga
                              ? 'Nothing in your AniList Reading list'
                              : 'Nothing in your AniList Watching list',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : _CardRow(
                        items: items,
                        showProgress: true,
                        heroPrefix: 'anilist',
                      ),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: _SectionTitle('Trending now')),
          SliverToBoxAdapter(
            child: _Loader(
              future: _trending,
              height: 215,
              onRetry: () => setState(_load),
              placeholder: const _SkeletonRow(),
              builder: (items) => _CardRow(
                items: items.skip(6).toList(),
                heroPrefix: 'trending',
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: _SectionTitle(
              _manga ? 'Most read' : 'Popular this season · $seasonName',
            ),
          ),
          FutureBuilder<List<Anime>>(
            future: _seasonal,
            builder: (context, snap) {
              if (!snap.hasData && !snap.hasError) {
                // Pulsing gray cards while the season loads.
                return SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    0,
                    20,
                    bottomClearance(context),
                  ),
                  sliver: SliverGrid.builder(
                    gridDelegate: coverGridDelegate,
                    itemCount: 9,
                    itemBuilder: (_, _) => const SkeletonCard(),
                  ),
                );
              }
              if (!snap.hasData) {
                return SliverToBoxAdapter(
                  child: _Loader(
                    future: _seasonal,
                    height: 200,
                    onRetry: () => setState(_load),
                    builder: (_) => const SizedBox(),
                  ),
                );
              }
              final items = snap.data!;
              return SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  0,
                  20,
                  bottomClearance(context),
                ),
                sliver: SliverGrid.builder(
                  gridDelegate: coverGridDelegate,
                  itemCount: items.length,
                  itemBuilder: (_, i) =>
                      AnimeCard(anime: items[i], heroPrefix: 'season'),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Shows [placeholder] while loading, a retry button on failure, otherwise [builder].
class _Loader extends StatelessWidget {
  const _Loader({
    required this.future,
    required this.height,
    required this.onRetry,
    required this.builder,
    this.placeholder,
  });

  final Future<List<Anime>> future;
  final double height;
  final Widget? placeholder;
  final VoidCallback onRetry;
  final Widget Function(List<Anime>) builder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Anime>>(
      future: future,
      builder: (context, snap) {
        if (snap.hasData) return builder(snap.data!);
        if (!snap.hasError && placeholder != null) return placeholder!;
        return SizedBox(
          height: height,
          child: Center(
            child: snap.hasError
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text("Couldn't reach AniList"),
                      TextButton.icon(
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  )
                : const CircularProgressIndicator(),
          ),
        );
      },
    );
  }
}

/// A row of pulsing gray cards, shown while a row of shows loads.
class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 215,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, _) =>
            const SizedBox(width: 112, child: SkeletonCard()),
      ),
    );
  }
}

class _CardRow extends StatelessWidget {
  const _CardRow({
    required this.items,
    required this.heroPrefix,
    this.showProgress = false,
  });

  final List<Anime> items;
  final bool showProgress;
  final String heroPrefix;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 215,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => SizedBox(
          width: 112,
          child: AnimeCard(
            anime: items[i],
            showProgress: showProgress,
            heroPrefix: heroPrefix,
          ),
        ),
      ),
    );
  }
}

/// Shows to pick up again: a wide picture, the episode and what's left of it.
class _ContinueRow extends StatelessWidget {
  const _ContinueRow({required this.items});

  final List<ContinueItem> items;

  static const _width = 220.0;

  void _open(BuildContext context, ContinueItem item) {
    if (item.played) {
      openAndPlay(context, item.anime, (number: item.number, url: item.url));
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DetailScreen(anime: item.anime),
        ),
      );
    }
  }

  Future<void> _menu(BuildContext context, ContinueItem item) async {
    final messenger = ScaffoldMessenger.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('Open its page'),
              onTap: () => Navigator.pop(context, 'open'),
            ),
            if (item.played)
              ListTile(
                leading: const Icon(Icons.history_toggle_off_rounded),
                title: const Text('Remove from history'),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (choice == 'open' && context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DetailScreen(anime: item.anime),
        ),
      );
    } else if (choice == 'remove') {
      final gone = History.instance.removeShow(Library.keyOf(item.anime));
      messenger.note(
        'Removed ${item.anime.title}',
        action: 'Undo',
        onAction: () => History.instance.restore(gone),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = MediaQuery.textScalerOf(context).scale(44);
    return SizedBox(
      height: _width * 9 / 16 + 8 + text,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final item = items[i];
          return SizedBox(
            key: i < 2 ? Opening.cardKeys[i] : null,
            width: _width,
            child: PressScale(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _open(context, item),
                onLongPress: () => _menu(context, item),
                child: Semantics(
                  button: true,
                  label: 'Continue ${item.anime.title}, ${item.label}',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          EpisodeThumb(
                            anime: item.anime,
                            width: _width,
                            progress: item.fraction,
                          ),
                          if (item.played)
                            DecoratedBox(
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Icon(
                                  item.anime.manga
                                      ? Icons.menu_book_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        item.anime.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Swipeable wide banners for the top trending shows. Moves on every 6s for
/// one round, and stops for good as soon as you swipe it yourself.
class _BannerCarousel extends StatefulWidget {
  const _BannerCarousel({super.key, required this.items});

  final List<Anime> items;

  @override
  State<_BannerCarousel> createState() => _BannerCarouselState();
}

class _BannerCarouselState extends State<_BannerCarousel> {
  PageController _controller = PageController(viewportFraction: 0.9);
  Timer? _timer;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!_controller.hasClients || widget.items.isEmpty) return;
      final next = _page + 1;
      if (next >= widget.items.length) {
        _timer?.cancel(); // one round is enough
        return;
      }
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: AppTheme.ease,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // One banner per page on a phone, about 480 wide on larger screens.
    final width = MediaQuery.sizeOf(context).width;
    final fraction = width < 720 ? 0.9 : (480 / width).clamp(0.2, 0.9);
    if (fraction == _controller.viewportFraction) return;
    final old = _controller;
    _controller = PageController(
      initialPage: _page,
      viewportFraction: fraction,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// A finger on the banner means you're in control now.
  bool _onScroll(ScrollNotification n) {
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _timer?.cancel();
    }
    return false;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      // On wide screens the first banner lines up with the page's text.
      padding: EdgeInsets.only(top: 12, left: isWide(context) ? 14 : 0),
      child: Column(
        children: [
          SizedBox(
            height: 196,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: PageView.builder(
                controller: _controller,
                padEnds: !isWide(context),
                itemCount: widget.items.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, i) {
                  final a = widget.items[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => DetailScreen(anime: a),
                        ),
                      ),
                      child: ClipRRect(
                        // The opening's top panel lands on the first banner.
                        key: i == 0 ? Opening.bannerKey : null,
                        borderRadius: BorderRadius.circular(16),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            a.bannerUrl != null
                                ? NetImage(
                                    a.bannerUrl!,
                                    placeholder: Cover(anime: a, radius: 0),
                                  )
                                : Cover(anime: a, radius: 0),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.85),
                                  ],
                                  stops: const [0.35, 1],
                                ),
                              ),
                            ),
                            Positioned(
                              left: 16,
                              right: 16,
                              bottom: 16,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Trending #${i + 1}',
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(color: Colors.white70),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    a.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      if (a.score > 0) ...[
                                        const Icon(
                                          Icons.star_rounded,
                                          size: 14,
                                          color: Colors.white70,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          a.score.toStringAsFixed(1),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: Colors.white,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(
                                        child: Text(
                                          a.genres.take(3).join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(color: Colors.white70),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < widget.items.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: AppTheme.ease,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  width: i == _page ? 16 : 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: i == _page
                        ? scheme.onSurface
                        : scheme.onSurface.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The Kyomiru name, then the Anime/Manga switch with search and the
/// account button.
class _Header extends StatelessWidget {
  const _Header({required this.theme});

  final ThemeData theme;

  static const _logo = 34.0;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The K's stem sits a quarter in from its box; shift it so the stem
          // lines up with "Anime" below.
          Transform.translate(
            offset: const Offset(-_logo * 0.25, 0),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KyomiruLogo(size: _logo),
                // Test builds (Kyomiru Dev) say so, to tell them apart.
                if (kDebugMode) _DevTag(size: _logo),
              ],
            ),
          ),
          _row(context),
        ],
      ),
    );
  }

  Widget _row(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: KindTitle()),
        if (!AppSettings.manga.value)
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()),
            ),
            icon: const Icon(Icons.download_rounded),
            tooltip: 'Downloads',
          ),
        IconButton(
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const HistoryScreen())),
          icon: const Icon(Icons.history_rounded),
          tooltip: 'History',
        ),
        IconButton(
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const SearchScreen())),
          icon: const Icon(Icons.search_rounded),
          tooltip: 'Search',
        ),
        const AccountButton(),
      ],
    );
  }
}

/// "dev" in the name's own lettering, small and raised after "kyomiru"
/// like a power, in test builds. [size] is the logo's size.
class _DevTag extends StatelessWidget {
  const _DevTag({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    // Same color rule as KyomiruLogo: bone on dark, the text color on light.
    final color = Theme.of(context).brightness == Brightness.dark
        ? Brand.bone
        : Theme.of(context).colorScheme.onSurface;
    // The name is size * 0.55 tall and centered on the K; "dev" is half that,
    // its top a little above the name's top.
    final name = size * 0.55;
    return Padding(
      padding: EdgeInsets.only(left: size * 0.08, top: (size - name) / 2 - 3),
      child: Text('dev', style: Brand.wordmark(name * 0.5, color: color)),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 12),
      child: Text(
        text,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Wide card for a show with a new episode out: poster, episode, title.
class _NewEpisodeCard extends StatelessWidget {
  const _NewEpisodeCard({required this.anime});

  final Anime anime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => DetailScreen(anime: anime))),
        child: SizedBox(
          width: 280,
          child: Row(
            children: [
              SizedBox(width: 80, child: Cover(anime: anime, radius: 0)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'Episode ${anime.watched + 1} is out',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        anime.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
