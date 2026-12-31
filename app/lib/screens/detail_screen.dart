import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import '../app_settings.dart';
import '../data/anilist.dart';
import '../data/anilist_account.dart';
import '../data/downloads.dart';
import '../data/history.dart' show episodeName;
import '../data/library.dart';
import '../data/matching.dart';
import '../data/playback.dart';
import '../data/reading.dart';
import '../data/ready_at_launch.dart';
import '../data/source_links.dart';
import '../data/video_cache.dart';
import '../engine/engine.dart';
import '../data/anime.dart';
import '../data/episode_finder.dart';
import '../player/player.dart';
import '../reader/reader.dart';
import '../theme.dart';
import '../widgets/anime_card.dart';
import '../widgets/download_button.dart';
import '../widgets/episode_strip.dart';
import '../widgets/layout.dart';
import '../widgets/motion.dart';
import '../widgets/net_image.dart';
import '../widgets/source_picker.dart';
import '../widgets/swipe_row.dart';

enum EpisodeFilter {
  all('All'),
  unwatched('Unwatched'),
  downloaded('Downloaded');

  const EpisodeFilter(this.label);
  final String label;
}

/// An episode to play: by number, or by its link when it has none.
typedef PlayTarget = ({double? number, String? url});

class DetailScreen extends StatefulWidget {
  const DetailScreen({
    super.key,
    required this.anime,
    this.heroTag,
    this.link,
    this.play,
    this.request,
    @visibleForTesting this.finder,
  });

  final Anime anime;

  /// Matches the tapped card, so its cover animates into this page.
  final String? heroTag;

  /// Set when opened from a source's own catalogue.
  final SourceLink? link;

  /// Play this as soon as the episodes are here.
  final PlayTarget? play;

  /// The player waiting for [play], when it was opened before this page.
  final PlayRequest? request;

  /// Stands in for the real one in tests.
  final EpisodeFinder? finder;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  Anime get anime => widget.anime;
  bool get _manga => anime.manga;
  String? get heroTag => widget.heroTag;

  late final _finder =
      widget.finder ?? EpisodeFinder(widget.anime, link: widget.link);

  EpisodeFilter _filter = EpisodeFilter.all;

  String get _showKey => Library.keyOf(anime);

  List<Download> get _local => Downloads.instance.ofShow(_showKey);

  /// The source hasn't answered (yet), but there are episodes on this phone.
  bool get _offline => _finder.state != FinderState.ready && _local.isNotEmpty;

  /// The page has finished arriving.
  bool get _settled => _opened.elapsed > const Duration(seconds: 1);
  final _opened = Stopwatch()..start();

  /// Still to be played by itself.
  late PlayTarget? _target = widget.play;

  /// What the player over this page is playing, or waiting for.
  PlayRequest? _request;

  /// It plays only what's on this phone.
  bool _localOnly = false;

  /// How often the list was refreshed while this page is open.
  int _refreshes = 0;

  /// Waiting for a refresh to end.
  final _waiting = <Completer<void>>[];

  @override
  void initState() {
    super.initState();
    ReadyAtLaunch.instance.leaveIt();
    _finder
      ..beforeRefresh = _videoFirst
      ..addListener(_autoPlay)
      ..addListener(_prepare)
      ..addListener(_passOn)
      ..refresh.addListener(_onRefresh);
    final target = _target;
    if (target == null || _manga) {
      _autoPlay();
      return;
    }
    // The player comes up at once, over this page; the episode follows.
    _target = null;
    _playing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final waiting = widget.request;
      final request =
          (waiting ??
                PlayRequest(
                  anime,
                  label: target.number == null
                      ? ''
                      : episodeName('', target.number),
                  overShowPage: true,
                ))
            ..anime = anime
            ..onRetry = (() => _lookAgain(target));
      _attach(request);
      _find(target);
      // Left before this page was ready.
      if (request.closed) return _onRequest();
      if (waiting == null) unawaited(openPlayer(context, request));
    });
    _finder
      ..addListener(() => _find(target))
      ..refresh.addListener(() => _find(target));
  }

  void _attach(PlayRequest request) {
    _localOnly = false;
    _request = request
      ..watch = _secondTry
      ..refreshProblem = (() => _finder.refreshProblem)
      ..addListener(_onRequest);
  }

  /// A source that limits how often it's asked would let the video wait
  /// behind the list's refresh.
  Future<void>? _videoFirst() {
    final request = _request;
    if (request == null || request.list == null) return null;
    return request.answered.timeout(
      const Duration(seconds: 20),
      onTimeout: () {},
    );
  }

  void _onRefresh() {
    final refresh = _finder.refresh.value;
    if (refresh == ListRefresh.running) return;
    if (refresh == ListRefresh.idle) _refreshes++;
    // The new list first: it's in place already.
    _passOn();
    for (final w in _waiting) {
      w.complete();
    }
    _waiting.clear();
    _autoPlay();
    _prepare();
  }

  /// Gives the open player the newer list.
  void _passOn() {
    final request = _request;
    if (request == null || _localOnly) return;
    if (_finder.state != FinderState.ready || _finder.episodes.isEmpty) return;
    if (_finder.source?.key != request.list?.source.key) return;
    request.update(_finder.episodes);
  }

  /// See [WatchEpisode]. Also gives the same link again when the source was
  /// asked for its list only afterwards: some refuse an episode until then.
  SecondTry _secondTry(SourceEpisode e) {
    final before = _refreshes;
    return () async {
      if (mounted && _finder.refresh.value == ListRefresh.running) {
        final w = Completer<void>();
        _waiting.add(w);
        await w.future;
      }
      if (!mounted) return null;
      final list = _finder.episodes;
      var i = list.indexWhere((x) => x.url == e.url);
      if (i < 0 && e.number != null) {
        i = list.indexWhere((x) => x.number == e.number);
      }
      if (i < 0) return null;
      return list[i].url != e.url || _refreshes > before ? list[i] : null;
    };
  }

  /// The player was closed: from now on nothing starts by itself.
  void _onRequest() {
    if (!(_request?.closed ?? false)) return;
    _request!.removeListener(_onRequest);
    _request = null;
    _playing = false;
    if (!mounted) return;
    // Show the new positions on the rows.
    setState(() {});
    _prepare();
  }

  static int _indexOf(List<SourceEpisode> list, PlayTarget target) {
    final i = target.number == null
        ? -1
        : list.indexWhere((e) => e.number == target.number);
    return i >= 0 ? i : list.indexWhere((e) => e.url == target.url);
  }

  /// Tells the waiting player how the search for its episode goes.
  void _find(PlayTarget target) {
    final request = _request;
    if (request == null || !request.waiting) return;
    final ready = _finder.state == FinderState.ready;
    final at = ready ? _indexOf(_finder.episodes, target) : -1;
    if (at < 0) {
      final local = _local;
      final i = local.indexWhere(
        (d) => target.number == null
            ? d.episode.url == target.url
            : d.episode.number == target.number,
      );
      if (i >= 0) {
        _localOnly = true;
        return request.found(_localList(local, i));
      }
    }
    final source = _finder.source;
    final name = source?.name ?? 'The source';
    switch (_finder.state) {
      case FinderState.noSources:
        request.failed(_notYetText, canRetry: false);
      case FinderState.searching:
        request.waitingFor('Looking for it on your sources…');
      case FinderState.loading:
        request.waitingFor('Getting the episodes…');
      case FinderState.noMatch:
        request.failed(
          'Your sources don\'t seem to have this show. '
          'You can choose one yourself on its page.',
        );
      case FinderState.failed:
        final why = _finder.problem ?? 'It didn\'t answer';
        request.failed(_finder.link == null ? why : '$name: $why');
      case FinderState.ready:
        if (at < 0 || source == null) {
          final what = request.label.isEmpty ? 'That episode' : request.label;
          // The saved list may just be too old to have it.
          return switch (_finder.refresh.value) {
            ListRefresh.running => request.waitingFor(
              'Checking for new episodes…',
            ),
            ListRefresh.failed => request.failed(
              'Couldn\'t check $name for $what. '
              '${_finder.refreshProblem ?? 'It didn\'t answer'}',
            ),
            ListRefresh.idle => request.failed('$what isn\'t on $name'),
          };
        }
        request.found(
          PlayList(
            showKey: _showKey,
            source: source,
            episodes: _finder.episodes,
            index: at,
          ),
        );
    }
  }

  void _lookAgain(PlayTarget target) {
    final busy =
        _finder.state == FinderState.searching ||
        _finder.state == FinderState.loading ||
        _finder.refresh.value == ListRefresh.running;
    // The answer may have come after all.
    final here =
        _finder.state == FinderState.ready &&
        _indexOf(_finder.episodes, target) >= 0;
    if (busy || here) {
      _find(target);
    } else {
      unawaited(_finder.retry());
    }
  }

  /// Asks for the servers of the episodes you'll most likely play, once the
  /// page has been open for a moment, so they start sooner.
  void _prepare() {
    _prepareTimer?.cancel();
    if (_manga) return;
    if (_finder.state != FinderState.ready || _finder.episodes.isEmpty) return;
    _prepareTimer = Timer(const Duration(milliseconds: 300), () async {
      final source = _finder.source;
      final list = _finder.episodes;
      if (!mounted || source == null || list.isEmpty) return;
      final watched =
          Library.instance.entryFor(anime)?.watched ?? anime.watched;
      // One after the other, so the first is ready as soon as possible.
      for (final e in list.skip(_resumeIndex(watched)).take(3)) {
        // Playing needs the source for itself.
        if (!mounted || _playing || _finder.episodes != list) return;
        if (Downloads.instance.of(_showKey, e)?.done ?? false) continue;
        await VideoCache.instance.prepare(source, e);
      }
    });
  }

  Timer? _prepareTimer;
  bool _playing = false;

  /// Opens a chapter once it's here.
  void _autoPlay() {
    final target = _target;
    if (target == null) return;
    if (_finder.state != FinderState.ready) return;
    final list = _finder.episodes;
    final i = _indexOf(list, target);
    final refresh = _finder.refresh.value;
    // The saved list may just be too old to have it.
    if (i < 0 && refresh == ListRefresh.running) return;
    _target = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (i >= 0) {
        _play(context, i);
      } else {
        final name = _finder.source?.name ?? 'this source';
        ScaffoldMessenger.of(context).note(
          refresh == ListRefresh.failed
              ? 'Couldn\'t check $name for that ${anime.unit}'
              : 'That ${anime.unit} isn\'t on $name',
        );
      }
    });
    // A refresh that changed nothing doesn't draw by itself.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _prepareTimer?.cancel();
    _request?.removeListener(_onRequest);
    for (final w in _waiting) {
      w.complete();
    }
    _finder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild whenever the library changes (added, moved, episode marked) or
    // the source's episodes arrive.
    return ListenableBuilder(
      listenable: Listenable.merge([
        Library.instance,
        AniListAccount.instance,
        AniListAccount.instance.syncProgress,
        Downloads.instance.revision,
        _finder,
      ]),
      builder: (context, _) => _build(context),
    );
  }

  /// Sets how many episodes are watched, with a moment to take it back.
  /// AniList hears about it once that moment has passed.
  void _setWatched(BuildContext context, int value) {
    final lib = Library.instance;
    final account = AniListAccount.instance;
    final old = lib.entryFor(anime);
    final before = old == null ? null : LibraryEntry.fromJson(old.toJson());
    if (old == null) {
      lib.add(anime, LibraryStatus.watching);
      // Opened from your AniList list: start from your AniList progress.
      if (anime.watched > 0) lib.setWatched(anime, anime.watched);
    }
    final entry = lib.entryFor(anime)!;
    final from = entry.watched;
    lib.setWatched(anime, value);
    final messenger = ScaffoldMessenger.of(context);
    messenger.note(
      value > from
          ? _manga
                ? (value == 1 ? 'Chapter 1 read' : 'Read up to chapter $value')
                : (value == 1
                      ? 'Episode 1 watched'
                      : 'Watched up to episode $value')
          : '${_manga ? 'Chapter' : 'Episode'} ${value + 1} '
                'not ${_manga ? 'read' : 'watched'}',
      action: 'Undo',
      onAction: () {
        account.cancelPush(anime);
        if (before == null) {
          lib.remove(anime);
        } else {
          lib.restore(before);
        }
      },
    );
    account.pushProgress(
      entry.anime,
      entry.watched,
      delay: const Duration(seconds: 7),
      onError: (msg) => messenger.note(msg),
    );
  }

  /// Everything you can do with one episode.
  Future<void> _episodeMenu(
    BuildContext context, {
    required String title,
    required int? number,
    required int watched,
    required VoidCallback onPlay,
    required SourceEpisode? episode,
    required SourceInfo? source,
  }) async {
    final d = episode == null ? null : Downloads.instance.of(_showKey, episode);
    HapticFeedback.mediumImpact();
    final action = await showModalBottomSheet<VoidCallback>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) {
        Widget item(IconData icon, String text, VoidCallback run) => ListTile(
          leading: Icon(icon),
          title: Text(text),
          onTap: () => Navigator.pop(sheet, run),
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                ),
                if (_manga)
                  item(Icons.menu_book_rounded, 'Read', onPlay)
                else
                  item(Icons.play_arrow_rounded, 'Play', onPlay),
                if (number != null && number > watched)
                  item(
                    Icons.check_rounded,
                    number == watched + 1
                        ? 'Mark $_done'
                        : 'Mark $_done up to here',
                    () => _setWatched(context, number),
                  ),
                if (number != null && number <= watched)
                  item(
                    Icons.remove_done_rounded,
                    number == watched
                        ? 'Mark not $_done'
                        : 'Mark not $_done from here',
                    () => _setWatched(context, number - 1),
                  ),
                if (episode != null && source != null && d == null && !_manga)
                  item(
                    Icons.download_rounded,
                    'Download',
                    () => DownloadButton.start(context, anime, source, episode),
                  ),
                if (d != null)
                  item(
                    Icons.delete_outline_rounded,
                    d.done ? 'Delete download' : 'Cancel download',
                    () => d.done
                        ? confirmDelete(context, [d])
                        : Downloads.instance.remove([d]),
                  ),
              ],
            ),
          ),
        );
      },
    );
    action?.call();
  }

  /// Read or watched.
  String get _done => _manga ? 'read' : 'watched';

  void _hintRead() {
    if (AppSettings.swipeHintSeen) return;
    setState(() => AppSettings.swipeHintSeen = true);
  }

  Future<void> _openLibrarySheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => _LibrarySheet(anime: anime),
    );
  }

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    final entry = Library.instance.entryFor(anime);
    // Not in your library yet: show the progress it came with (your AniList
    // progress when opened from the "Watching on AniList" row).
    final watched = entry?.watched ?? anime.watched;
    final ready = _finder.state == FinderState.ready;
    final real = _finder.episodes;
    final offline = _offline;
    final local = offline ? _local : const <Download>[];
    final source = _finder.source;
    bool shows(SourceEpisode e) => switch (_filter) {
      EpisodeFilter.all => true,
      EpisodeFilter.unwatched => e.number == null || e.number! > watched,
      EpisodeFilter.downloaded =>
        Downloads.instance.of(_showKey, e)?.done ?? false,
    };
    // Places in the source's list (or the downloaded one) that pass the filter.
    final rows = [
      if (ready)
        for (final (i, e) in real.indexed)
          if (shows(e)) i,
      if (offline)
        for (final (i, _) in local.indexed) i,
    ];
    final listed = ready || offline;
    if (_manga && AppSettings.newestChapterFirst) {
      rows.setAll(0, rows.reversed.toList());
    }

    final wide = isWide(context);
    // Sideways, a phone is too short for the full banner.
    final heroHeight = MediaQuery.sizeOf(context).height < 480 ? 232.0 : 300.0;
    final insets = MediaQuery.paddingOf(context);

    final back = IconButton.filled(
      style: IconButton.styleFrom(
        backgroundColor: Colors.black.withValues(alpha: 0.45),
        foregroundColor: Colors.white,
      ),
      onPressed: () => Navigator.pop(context),
      tooltip: 'Back',
      icon: const Icon(Icons.arrow_back_rounded, size: 20),
    );

    // Blurred banner made from the cover, fading into the page.
    final hero = SizedBox(
      height: heroHeight + topInset,
      child: Stack(
        children: [
          Positioned.fill(
            // Real banner when AniList has one, otherwise a blurred cover.
            child: anime.bannerUrl != null
                ? NetImage(anime.bannerUrl!, placeholder: const SizedBox())
                : ClipRect(
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                      child: Cover(anime: anime, radius: 0, showLetter: false),
                    ),
                  ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scheme.surface.withValues(alpha: 0.2),
                    scheme.surface,
                  ],
                  stops: const [0.0, 0.95],
                ),
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 8,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  width: 120,
                  height: 176,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.4),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: heroTag == null
                      ? Cover(anime: anime)
                      : Hero(
                          tag: heroTag!,
                          child: Cover(anime: anime),
                        ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Reveal(
                    skip: _settled,
                    order: 0,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          anime.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DefaultTextStyle.merge(
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          child: Row(
                            children: [
                              if (anime.score > 0) ...[
                                Icon(
                                  Icons.star_rounded,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  anime.score.toStringAsFixed(1),
                                  style: TextStyle(color: scheme.onSurface),
                                ),
                                const Text('  ·  '),
                              ],
                              Flexible(
                                child: Text(
                                  _episodeLabel,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if ((entry != null || watched > 0) &&
                            anime.episodes > 0) ...[
                          const SizedBox(height: 12),
                          EpisodeStrip(
                            watched: watched,
                            episodes: anime.episodes,
                            height: 4,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '$watched of ${anime.episodes} $_done',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Reveal(
          skip: _settled,
          order: 1,
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: () => _resume(context, watched),
                  icon: Icon(
                    _manga ? Icons.menu_book_rounded : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    anime.withWatched(watched).allWatched
                        ? (anime.airing
                              ? 'Caught up'
                              : _manga
                              ? 'Read again'
                              : 'Watch again')
                        : watched > 0 || _startedNext(watched)
                        ? _manga
                              ? 'Resume chapter ${watched + 1}'
                              : 'Resume episode ${watched + 1}'
                        : _manga
                        ? 'Start reading'
                        : 'Start watching',
                  ),
                ),
              ),
              if (AniListAccount.instance.loggedIn && anime.id != null) ...[
                const SizedBox(width: 8),
                _SyncButton(id: anime.id!),
              ],
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => _openLibrarySheet(context),
                child: Tooltip(
                  message: entry == null
                      ? 'Add to library'
                      : 'In library: ${entry.status.labelFor(manga: _manga)}',
                  child: SwapIcon(
                    child: Icon(
                      entry == null
                          ? Icons.bookmark_add_outlined
                          : Icons.bookmark_rounded,
                      key: ValueKey(entry == null),
                      size: 22,
                      color: entry == null ? scheme.onSurface : scheme.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Reveal(
          skip: _settled,
          order: 2,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final g in anime.genres)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: scheme.onSurface.withValues(alpha: 0.12),
                    ),
                  ),
                  child: Text(
                    g,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (anime.id != null || anime.description.isNotEmpty) ...[
          const SizedBox(height: 16),
          Reveal(
            skip: _settled,
            order: 3,
            child: _Description(text: AniList.cleanText(anime.description)),
          ),
        ],
      ],
    );

    final episodesHeader = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Reveal(
          skip: _settled,
          order: 4,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _manga ? 'Chapters' : 'Episodes',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_manga && ready && real.length > 1)
                IconButton(
                  tooltip: AppSettings.newestChapterFirst
                      ? 'Newest first'
                      : 'Oldest first',
                  icon: const Icon(Icons.swap_vert_rounded),
                  onPressed: () => setState(
                    () => AppSettings.newestChapterFirst =
                        !AppSettings.newestChapterFirst,
                  ),
                ),
              if (!_manga && ready && source != null && real.isNotEmpty)
                IconButton(
                  tooltip: 'Download episodes',
                  icon: const Icon(Icons.download_for_offline_outlined),
                  onPressed: () => showDownloadMany(
                    context,
                    anime: anime,
                    showKey: _showKey,
                    source: source,
                    episodes: real,
                    watched: watched,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _SourceRow(finder: _finder),
        if (offline)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Showing the episodes on this phone',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        if (ready && real.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final f in EpisodeFilter.values)
                  if (!_manga || f != EpisodeFilter.downloaded)
                    ChoiceChip(
                      label: Text(
                        _manga && f == EpisodeFilter.unwatched
                            ? 'Unread'
                            : f.label,
                      ),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
              ],
            ),
          ),
        if (listed && rows.isNotEmpty && !AppSettings.swipeHintSeen)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _manga
                        ? 'Swipe right: read. Hold for more.'
                        : 'Swipe right: watched. Swipe left: download. '
                              'Hold for more.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(onPressed: _hintRead, child: const Text('Got it')),
              ],
            ),
          ),
        if (ready && real.isNotEmpty && rows.isEmpty)
          Text(
            _filter == EpisodeFilter.downloaded
                ? 'No episodes on this phone'
                : 'All ${anime.unit}s are $_done',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        if (anime.id != null && anime.episodes <= 0 && !ready && !_manga)
          Text(
            anime.airing
                ? 'The first episode hasn\'t aired yet'
                : 'AniList doesn\'t list episodes for this show yet',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
      ],
    );

    // Built lazily: a 1000-episode show only builds the rows on screen.
    final episodes = SliverList.builder(
      // The source's real episodes; AniList's numbers until then.
      itemCount: listed
          ? rows.length
          : _manga
          ? 0
          : (anime.episodes < 0 ? 0 : anime.episodes),
      itemBuilder: (context, row) {
        final i = listed ? rows[row] : row;
        final ep = ready
            ? real[i]
            : offline
            ? local[i].episode
            : null;
        final number = ep == null ? i + 1.0 : ep.number;
        final from = source ?? (offline ? local[i].source : null);
        final markable = canMark(number, anime.episodes)
            ? number!.toInt()
            : null;
        void play() => ready
            ? _play(context, i)
            : offline
            ? _playLocal(context, i)
            : _notYet(context);
        final tile = _manga
            ? _ChapterTile(
                number: number,
                name: ep?.name ?? '',
                group: ep?.group ?? '',
                stopped: ep == null ? null : Reading.of(_showKey, ep),
                readCount: watched,
                onTap: play,
                onLongPress: () => _episodeMenu(
                  context,
                  title: episodeName(ep?.name ?? '', number, manga: true),
                  number: markable,
                  watched: watched,
                  onPlay: play,
                  episode: ep,
                  source: from,
                ),
              )
            : _EpisodeTile(
                anime: anime,
                number: number,
                name: ep?.name ?? '',
                thumbnail: ep?.thumbnail,
                filler: ep?.filler ?? false,
                progress: ep == null
                    ? 0
                    : Playback.of(Library.keyOf(anime), ep)?.fraction ?? 0,
                watchedCount: watched,
                download: ep == null || from == null
                    ? null
                    : DownloadButton(
                        anime: anime,
                        showKey: _showKey,
                        source: from,
                        episode: ep,
                      ),
                onTap: play,
                onLongPress: () => _episodeMenu(
                  context,
                  title: episodeName(ep?.name ?? '', number),
                  number: markable,
                  watched: watched,
                  onPlay: play,
                  episode: ep,
                  source: from,
                ),
              );
        final d = ep == null ? null : Downloads.instance.of(_showKey, ep);
        final swipe = SwipeRow(
          // A reused row must not keep another episode's place.
          key: ValueKey(ep?.url ?? 'row $i'),
          right: markable == null
              ? null
              : markable > watched
              ? SwipeAction(
                  icon: Icons.check_rounded,
                  label: [
                    _manga ? 'Read' : 'Watched',
                    if (markable != watched + 1) 'up to here',
                  ].join(' '),
                  onSwipe: () {
                    _setWatched(context, markable);
                    _hintRead();
                  },
                )
              : SwipeAction(
                  icon: Icons.remove_done_rounded,
                  label: 'Not $_done',
                  onSwipe: () {
                    _setWatched(context, markable - 1);
                    _hintRead();
                  },
                ),
          left: ep == null || from == null || _manga
              ? null
              : d == null
              ? SwipeAction(
                  icon: Icons.download_rounded,
                  label: 'Download',
                  onSwipe: () {
                    DownloadButton.start(context, anime, from, ep);
                    _hintRead();
                  },
                )
              : SwipeAction(
                  icon: Icons.delete_outline_rounded,
                  label: d.done ? 'Delete download' : 'Cancel download',
                  onSwipe: () {
                    if (d.done) {
                      confirmDelete(context, [d]);
                    } else {
                      Downloads.instance.remove([d]);
                    }
                    _hintRead();
                  },
                ),
          child: tile,
        );
        // Only the first rows settle in; the rest are just there.
        return row < 6 ? Reveal(skip: _settled, order: 5, child: swipe) : swipe;
      },
    );

    if (wide) {
      // Two panes: the show on the left, its episodes on the right.
      final paneWidth = (MediaQuery.sizeOf(context).width * 0.38).clamp(
        300.0,
        420.0,
      );
      return Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: paneWidth + insets.left,
              child: Stack(
                children: [
                  SingleChildScrollView(
                    padding: EdgeInsets.only(bottom: 24 + insets.bottom),
                    child: Padding(
                      padding: EdgeInsets.only(left: insets.left),
                      child: Column(
                        children: [
                          hero,
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                            child: info,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8 + insets.left,
                    top: 8 + insets.top,
                    child: back,
                  ),
                ],
              ),
            ),
            Expanded(
              child: CustomScrollView(
                // Each layout keeps its own place in the list.
                key: const PageStorageKey('wide'),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      20 + insets.top,
                      20 + insets.right,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(child: episodesHeader),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      0,
                      20 + insets.right,
                      32 + insets.bottom,
                    ),
                    sliver: episodes,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: Padding(padding: const EdgeInsets.all(8), child: back),
      ),
      body: CustomScrollView(
        key: const PageStorageKey('narrow'),
        slivers: [
          SliverToBoxAdapter(child: hero),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            sliver: SliverToBoxAdapter(child: info),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 32, 20, 0),
            sliver: SliverToBoxAdapter(child: episodesHeader),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 32 + insets.bottom),
            sliver: episodes,
          ),
        ],
      ),
    );
  }

  /// You stopped partway into the next episode.
  bool _startedNext(int watched) {
    final next = _finder.episodes
        .where((e) => e.number == watched + 1)
        .firstOrNull;
    if (next == null) return false;
    return _manga
        ? Reading.of(_showKey, next) != null
        : Playback.of(_showKey, next) != null;
  }

  /// Shows that only exist on a source have no AniList episode count.
  String get _episodeLabel {
    if (anime.id != null) return anime.episodeLabel;
    final n = _finder.episodes.length;
    if (_finder.state != FinderState.ready) return 'From a source';
    return n == 1 ? '1 ${anime.unit}' : '$n ${anime.unit}s';
  }

  Future<void> _play(BuildContext context, int index) async {
    _target = null;
    final source = _finder.source;
    if (source == null) return _notYet(context);
    _playing = true;
    if (_manga) {
      await openReader(
        context,
        anime: anime,
        showKey: _showKey,
        source: source,
        episodes: _finder.episodes,
        index: index,
        watch: _secondTry,
      );
    } else {
      final request = PlayRequest.ready(
        anime,
        PlayList(
          showKey: _showKey,
          source: source,
          episodes: _finder.episodes,
          index: index,
        ),
        overShowPage: true,
      );
      _attach(request);
      // Closing it redraws this page (see [_onRequest]).
      return openPlayer(context, request);
    }
    _playing = false;
    if (!mounted) return;
    // Show the new positions on the rows.
    setState(() {});
    _prepare();
  }

  /// Plays from this phone, without the source.
  Future<void> _playLocal(BuildContext context, int index) async {
    _target = null;
    final list = _local;
    if (index >= list.length) return;
    await openPlayer(
      context,
      PlayRequest.ready(anime, _localList(list, index), overShowPage: true),
    );
    if (mounted) setState(() {});
  }

  /// This show's downloads, in the player.
  PlayList _localList(List<Download> list, int index) => PlayList(
    showKey: _showKey,
    source: list[index].source,
    episodes: [for (final d in list) d.episode],
    index: index,
  );

  /// Plays the first unwatched episode (the first one when all are watched).
  void _resume(BuildContext context, int watched) {
    if (_offline) {
      final i = _local.indexWhere((d) => (d.episode.number ?? 0) > watched);
      _playLocal(context, i < 0 ? 0 : i);
      return;
    }
    final list = _finder.episodes;
    if (_finder.state != FinderState.ready || list.isEmpty) {
      return _notYet(context);
    }
    _play(context, _resumeIndex(watched));
  }

  /// The first unwatched episode, or the first one.
  int _resumeIndex(int watched) {
    final list = _finder.episodes;
    var i = list.indexWhere((e) => e.number == watched + 1);
    if (i < 0) i = list.indexWhere((e) => (e.number ?? 0) > watched);
    return i < 0 ? 0 : i;
  }

  /// Why nothing can play right now.
  String get _notYetText => switch (_finder.state) {
    FinderState.noSources =>
      Engine.supported
          ? 'Install a source in Browse to ${_manga ? 'read' : 'watch'}'
          : _manga
          ? 'Chapters open on the phone'
          : 'Videos play on the phone',
    FinderState.searching ||
    FinderState.loading => 'Still loading ${anime.unit}s',
    _ => 'Choose a source for this ${_manga ? 'manga' : 'show'} first',
  };

  void _notYet(BuildContext context) {
    ScaffoldMessenger.of(context).note(_notYetText);
  }
}

/// Synopsis that shows four lines, with "More" to read the rest.
class _Description extends StatefulWidget {
  const _Description({required this.text});

  final String text;

  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.55,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 4,
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final long = painter.didExceedMaxLines;
        return GestureDetector(
          onTap: long ? () => setState(() => _open = !_open) : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: AppTheme.ease,
                alignment: Alignment.topCenter,
                child: Text(
                  widget.text,
                  maxLines: _open ? null : 4,
                  overflow: _open ? null : TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              if (long) ...[
                const SizedBox(height: 4),
                Text(
                  _open ? 'Less' : 'More',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Episode row: thumbnail box with the number, title, and watched state.
class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    required this.anime,
    required this.number,
    required this.watchedCount,
    required this.onTap,
    required this.onLongPress,
    this.name = '',
    this.thumbnail,
    this.filler = false,
    this.progress = 0,
    this.download,
  });

  final Anime anime;

  /// Null when the source doesn't number this episode.
  final double? number;

  /// The source's own name for it; empty for placeholder rows.
  final String name;
  final String? thumbnail;
  final bool filler;

  /// How far you got, 0 to 1 (0 when not started or finished).
  final double progress;

  /// Its download button; null for placeholder rows.
  final Widget? download;
  final int watchedCount;
  final VoidCallback onTap;

  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final n = number;
    final watched = n != null && n > 0 && n <= watchedCount;
    final isNext = n == watchedCount + 1;
    final label = n == null
        ? ''
        : (n == n.roundToDouble() ? '${n.toInt()}' : '$n');
    // "Episode 13" says nothing the number doesn't, and is wrong once a
    // continued season is counted from 1.
    final onlyNumber = RegExp(
      r'^(?:episode|ep)\.?\s*[\d.]+$',
      caseSensitive: false,
    ).hasMatch(name);
    final title = name.isEmpty || (onlyNumber && n != null)
        ? 'Episode $label'
        : name;
    final status = [
      if (watched) 'Watched' else if (isNext) 'Up next',
      if (filler) 'Filler',
    ].join(' · ');
    final cover = Cover(anime: anime, radius: 0, showLetter: false);
    final thumb = thumbnail;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isNext
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isNext
                ? scheme.onSurface.withValues(alpha: 0.12)
                : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Row(
            children: [
              SizedBox(
                width: 110,
                height: 64,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Opacity(
                        opacity: watched ? 0.4 : 1,
                        child: thumb != null && thumb.startsWith('http')
                            ? NetImage(thumb, placeholder: cover)
                            : cover,
                      ),
                    ),
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.35),
                      ),
                    ),
                    if (progress > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          backgroundColor: Colors.white24,
                        ),
                      ),
                    if (watched)
                      Positioned(
                        right: 6,
                        top: 6,
                        child: Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                      ),
                    Center(
                      child: Text(
                        label,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (status.isNotEmpty)
                      Text(
                        status,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: isNext
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              ?download,
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chapter row: its title, and who translated it or how far you are.
class _ChapterTile extends StatelessWidget {
  const _ChapterTile({
    required this.number,
    required this.name,
    required this.group,
    required this.stopped,
    required this.readCount,
    required this.onTap,
    required this.onLongPress,
  });

  final double? number;
  final String name;
  final String group;
  final StoppedPage? stopped;
  final int readCount;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final n = number;
    final read = n != null && n > 0 && n <= readCount;
    final isNext = n == readCount + 1;
    final s = stopped;
    final details = [
      if (read)
        'Read'
      else if (s != null)
        'Page ${s.page + 1} of ${s.pages}'
      else if (isNext)
        'Up next',
      if (group.isNotEmpty) group,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isNext
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isNext
                ? scheme.onSurface.withValues(alpha: 0.12)
                : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.isEmpty ? episodeName('', n, manga: true) : name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: read
                                ? scheme.onSurface.withValues(alpha: 0.5)
                                : null,
                          ),
                        ),
                        if (details.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            details,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: isNext
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (read) ...[
                    const SizedBox(width: 12),
                    Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Turns AniList sync on or off for this one show. On: filled with the
/// accent. Off: the page's own color, one step raised.
class _SyncButton extends StatelessWidget {
  const _SyncButton({required this.id});

  final int id;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final account = AniListAccount.instance;
    final on = account.syncFor(id);
    return Semantics(
      toggled: on,
      child: IconButton(
        tooltip: on ? 'AniList sync is on' : 'AniList sync is off',
        style: IconButton.styleFrom(
          fixedSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: on
                  ? Colors.transparent
                  : scheme.onSurface.withValues(alpha: 0.14),
            ),
          ),
          backgroundColor: on ? scheme.primary : scheme.surfaceContainerHigh,
          foregroundColor: on ? scheme.onPrimary : scheme.onSurfaceVariant,
        ),
        onPressed: () {
          account.setSyncFor(id, !on);
          ScaffoldMessenger.of(context).note(
            on
                ? 'This one no longer syncs to AniList'
                : 'What you finish here now syncs to AniList',
          );
        },
        icon: SwapIcon(
          child: Icon(
            on ? Icons.sync_rounded : Icons.sync_disabled_rounded,
            key: ValueKey(on),
            size: 22,
          ),
        ),
      ),
    );
  }
}

/// Where the episodes come from, with a way to change it.
class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.finder});

  final EpisodeFinder finder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = finder.source?.name ?? 'the source';
    final unit = finder.anime.unit;
    final busy =
        finder.state == FinderState.searching ||
        finder.state == FinderState.loading;
    final (String title, String? detail) = switch (finder.state) {
      FinderState.noSources when !Engine.supported => (
        '${finder.anime.manga ? 'Chapters' : 'Episodes'} from sources load '
            'on the phone',
        null,
      ),
      FinderState.noSources => (
        'No sources installed',
        'Install one in Browse to get its ${unit}s',
      ),
      FinderState.searching => ('Searching your sources…', null),
      FinderState.loading => ('Loading ${unit}s from $name…', null),
      FinderState.ready when finder.episodes.isEmpty => (
        '$name lists no ${unit}s',
        finder.link?.show.title,
      ),
      FinderState.ready => (name, finder.link?.show.title),
      FinderState.noMatch => (
        'Not found on your sources',
        'Tap Choose to look for it yourself',
      ),
      FinderState.failed => ('Couldn\'t load ${unit}s', finder.problem),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          if (busy)
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyMedium),
                if (detail != null)
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (finder.state == FinderState.failed)
            TextButton(onPressed: finder.retry, child: const Text('Retry')),
          if (finder.state != FinderState.noSources)
            TextButton(
              onPressed: () => showSourcePicker(context, finder),
              child: Text(finder.link == null ? 'Choose' : 'Change'),
            ),
        ],
      ),
    );
  }
}

/// Bottom sheet: pick which list the show is in, tick custom categories, or remove it.
class _LibrarySheet extends StatelessWidget {
  const _LibrarySheet({required this.anime});

  final Anime anime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Library.instance,
      builder: (context, _) {
        final lib = Library.instance;
        final entry = lib.entryFor(anime);
        final categories = AppSettings.categories;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    anime.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                for (final s in LibraryStatus.values)
                  ListTile(
                    leading: Icon(
                      entry?.status == s
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: entry?.status == s
                          ? theme.colorScheme.primary
                          : null,
                    ),
                    title: Text(s.labelFor(manga: anime.manga)),
                    onTap: () => lib.add(anime, s),
                  ),
                if (categories.isNotEmpty) ...[
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: Text(
                      'Your categories',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  for (final c in categories)
                    CheckboxListTile(
                      value: entry?.categories.contains(c) ?? false,
                      title: Text(c),
                      // Adding to a category also adds the show to the library (as Plan to watch).
                      onChanged: (_) {
                        if (lib.entryFor(anime) == null) {
                          lib.add(anime, LibraryStatus.planning);
                        }
                        lib.toggleCategory(anime, c);
                      },
                    ),
                ],
                if (entry != null) ...[
                  const Divider(),
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      'Remove from library',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    onTap: () {
                      final messenger = ScaffoldMessenger.of(context);
                      final removed = lib.remove(anime);
                      Navigator.pop(context);
                      if (removed == null) return;
                      // Progress and categories go with it, so offer a way back.
                      messenger.note(
                        'Removed ${anime.title}',
                        action: 'Undo',
                        onAction: () => lib.restore(removed),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
