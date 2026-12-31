import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../app_settings.dart';
import '../data/anime.dart';
import '../data/history.dart';
import '../data/progress.dart';
import '../data/reading.dart';
import '../engine/engine.dart';
import '../player/play_request.dart';
import '../player/window.dart';
import '../theme.dart';
import '../widgets/note.dart';
import 'page_store.dart';
import 'page_view.dart';
import 'strip_view.dart';

PageStore? _store;

/// Opens a chapter, at the page you stopped on.
Future<void> openReader(
  BuildContext context, {
  required Anime anime,
  required String showKey,
  required SourceInfo source,
  required List<SourceEpisode> episodes,
  required int index,
  WatchEpisode? watch,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var store = _store;
  if (store == null) {
    final temp = await getTemporaryDirectory();
    store = _store = PageStore(
      Directory('${temp.path}/pages'),
      Engine.pageBytes,
    );
  }
  unawaited(store.prune());
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => ReaderScreen(
        anime: anime,
        showKey: showKey,
        source: source,
        chapters: episodes,
        index: index,
        store: store!,
        findPages: twice(Engine.pages, watch),
      ),
    ),
  );
}

typedef FindPages = Future<List<SourcePageImage>> Function(
  SourceInfo source,
  SourceEpisode chapter,
);

/// Asks once more when a chapter gives nothing and the list it came from has
/// been refreshed since.
FindPages twice(FindPages find, WatchEpisode? watch) => watch == null
    ? find
    : (source, chapter) async {
        final second = watch(chapter);
        try {
          final pages = await find(source, chapter);
          if (pages.isNotEmpty) return pages;
        } catch (_) {
          final again = await second();
          if (again == null) rethrow;
          return find(source, again);
        }
        final again = await second();
        return again == null ? const [] : find(source, again);
      };

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.anime,
    required this.showKey,
    required this.source,
    required this.chapters,
    required this.index,
    required this.store,
    required this.findPages,
  });

  final Anime anime;
  final String showKey;
  final SourceInfo source;

  /// Oldest first.
  final List<SourceEpisode> chapters;
  final int index;
  final PageStore store;
  final FindPages findPages;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  late int _index = widget.index;
  List<SourcePageImage> _pages = const [];
  bool _loading = true;
  String? _problem;
  int _page = 0;

  /// The page a fresh view starts on.
  int _start = 0;

  /// Bumped to build the view again: another mode, a jump, a new chapter.
  int _view = 0;

  /// Bumped on every chapter, so answers for an older one are ignored.
  int _generation = 0;

  bool _controls = true;

  /// While you drag the page slider.
  double? _drag;

  /// Height over width of this chapter's first page, once it's here.
  double? _shape;

  /// Page lists asked for ahead of time, by chapter.
  final _ahead = <int, Future<List<SourcePageImage>>>{};

  /// Already told the library about this chapter.
  int? _marked;

  /// You've turned a page, so this is reading and not a quick look.
  bool _turned = false;

  SourceEpisode get _chapter => widget.chapters[_index];
  int? get _nextIndex => neighbourChapter(widget.chapters, _index, 1);
  int? get _prevIndex => neighbourChapter(widget.chapters, _index, -1);

  ReadingMode get _mode =>
      Reading.modeFor(widget.showKey, widget.anime, pageShape: _shape);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    PlayerWindow.keepScreenOn(true);
    _open(widget.index);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Other screens rebuild for this, which can't happen during dispose.
    scheduleMicrotask(() => _save(flush: true, mark: false));
    widget.store.cancelWaiting();
    PlayerWindow.keepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _save(flush: true);
  }

  // --------------------------------------------------------------- chapters

  Future<List<SourcePageImage>> _find(int index) {
    final waiting = _ahead.remove(index);
    if (waiting != null) return waiting;
    return widget
        .findPages(widget.source, widget.chapters[index])
        .timeout(const Duration(seconds: 40));
  }

  /// Opens a chapter. [fromEnd] starts on its last page (going back).
  Future<void> _open(int index, {bool fromEnd = false}) async {
    final generation = ++_generation;
    widget.store.cancelWaiting();
    setState(() {
      _index = index;
      _pages = const [];
      _loading = true;
      _problem = null;
      _page = 0;
      _turned = false;
      _drag = null;
    });
    try {
      final pages = await _find(index);
      if (!mounted || generation != _generation) return;
      if (pages.isEmpty) {
        throw RepoError('${widget.source.name} gave no pages');
      }
      final stopped = Reading.of(widget.showKey, _chapter)?.page ?? 0;
      setState(() {
        _pages = pages;
        _loading = false;
        _start = (fromEnd ? pages.length - 1 : stopped).clamp(
          0,
          pages.length - 1,
        );
        _page = _start;
        _view++;
      });
      _preload();
      unawaited(_measure(generation));
      if (pages.length == 1) _save();
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _problem = sourceProblem(e);
        _controls = true;
      });
    }
  }

  /// Looks at the page's shape, to tell a long strip from a normal page.
  Future<void> _measure(int generation) async {
    try {
      final file = await _file(_start, urgent: true);
      if (!mounted || generation != _generation) return;
      final before = _mode;
      _shape = file.shape;
      if (_mode != before) _jump(_page);
    } catch (_) {}
  }

  Future<PageFile> _file(int page, {bool urgent = false}) => widget.store.get(
    PageStore.keyOf(widget.source, _chapter, page),
    _pages[page],
    urgent: urgent,
  );

  /// Fetches what comes next while you read.
  void _preload() {
    for (var i = _page; i <= _page + 4 && i < _pages.length; i++) {
      _file(i).ignore();
    }
    final next = _nextIndex;
    if (next == null || _page < _pages.length - 4) return;
    final generation = _generation;
    final found = _ahead[next] ??= _find(next);
    found
        .then((pages) {
          if (!mounted || generation != _generation) return;
          for (var i = 0; i < 3 && i < pages.length; i++) {
            widget.store
                .get(
                  PageStore.keyOf(widget.source, widget.chapters[next], i),
                  pages[i],
                )
                .ignore();
          }
        })
        .catchError((Object _) {
          // Opening it asks again.
          unawaited(_ahead.remove(next));
        });
  }

  void _goTo(int? index, {bool fromEnd = false}) {
    if (index == null || _loading) return;
    _save(flush: true);
    unawaited(_open(index, fromEnd: fromEnd));
  }

  // --------------------------------------------------------------- progress

  void _onPage(int page) {
    if (page == _page || page < 0 || page >= _pages.length) return;
    setState(() => _page = page);
    _turned = true;
    _save();
    _preload();
  }

  void _save({bool flush = false, bool mark = true}) {
    if (_pages.isEmpty) return;
    if (!_turned && _pages.length > 1) return;
    Reading.save(widget.showKey, _chapter, _page, _pages.length);
    History.instance.recordPage(
      widget.anime,
      _chapter,
      _page,
      _pages.length,
      flush: flush,
    );
    if (mark && _page >= _pages.length - 1) _finished();
  }

  /// The last page: the chapter is read.
  void _finished() {
    if (_marked == _index) return;
    _marked = _index;
    final n = _chapter.number?.floor();
    final total = widget.anime.episodes;
    // A number outside the known range means a wrong match.
    if (n == null || n < 1 || (total > 0 && n > total)) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    watchedUpTo(widget.anime, n, onError: (m) => messenger?.note(m));
  }

  // ------------------------------------------------------------------- view

  void _jump(int page) {
    final to = page.clamp(0, _pages.length - 1);
    setState(() {
      _start = to;
      _view++;
    });
    _onPage(to);
  }

  void _toggle() => setState(() => _controls = !_controls);

  void _hide() {
    if (_controls) setState(() => _controls = false);
  }

  Color get _background => switch (AppSettings.readerBackground) {
    'white' => Colors.white,
    'gray' => const Color(0xFF2A2A2D),
    _ => Colors.black,
  };

  bool get _rtl => _mode == ReadingMode.rightToLeft;

  Future<void> _settings() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) {
          final chosen = Reading.chosenMode(widget.showKey);
          final theme = Theme.of(sheet);
          void choose(ReadingMode? mode) {
            Reading.chooseMode(widget.showKey, mode);
            update(() {});
            if (_pages.isNotEmpty) _jump(_page);
          }

          Widget option(String title, String? detail, ReadingMode? mode) =>
              ListTile(
                leading: Icon(
                  chosen == mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: chosen == mode ? theme.colorScheme.primary : null,
                ),
                title: Text(title),
                subtitle: detail == null ? null : Text(detail),
                onTap: () => choose(mode),
              );

          Widget heading(String text) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              text,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );

          final auto =
              ReadingMode.byName(AppSettings.readingMode) ??
              Reading.autoMode(widget.anime, pageShape: _shape);
          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading('Reading mode for this manga'),
                  option('Automatic', 'Now: ${auto.label}', null),
                  for (final m in ReadingMode.values)
                    option(m.label, m.detail, m),
                  heading('Background'),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final (value, label) in const [
                          ('black', 'Black'),
                          ('gray', 'Gray'),
                          ('white', 'White'),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: AppSettings.readerBackground == value,
                            onSelected: (_) {
                              AppSettings.readerBackground = value;
                              update(() {});
                              setState(() {});
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      // Always dark, like the player.
      data: AppTheme.build(
        Theme.of(context).colorScheme.primary,
        Brightness.dark,
      ),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: _background,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (_loading || _problem != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggle,
                  child: Center(
                    child: _loading ? _busy() : _problemView(context),
                  ),
                )
              else
                _pagesView(context),
              if (_pages.isNotEmpty) _counter(context),
              AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                curve: AppTheme.ease,
                child: IgnorePointer(
                  ignoring: !_controls,
                  child: _controlsView(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pagesView(BuildContext context) {
    final end = _EndCard(
      chapter: episodeName(_chapter.name, _chapter.number, manga: true),
      next: _nextIndex == null
          ? null
          : episodeName(
              widget.chapters[_nextIndex!].name,
              widget.chapters[_nextIndex!].number,
              manga: true,
            ),
      light: AppSettings.readerBackground == 'white',
      onNext: () => _goTo(_nextIndex),
      onBack: () => Navigator.pop(context),
    );
    if (_mode == ReadingMode.strip) {
      return StripView(
        key: ValueKey('strip $_view'),
        count: _pages.length,
        start: _start,
        file: (i) => _file(i, urgent: true),
        end: end,
        onPage: _onPage,
        onTap: _toggle,
        onMove: _hide,
        onPastEnd: () => _goTo(_nextIndex),
      );
    }
    return PagedView(
      key: ValueKey('paged $_view $_rtl'),
      count: _pages.length,
      start: _start,
      rightToLeft: _rtl,
      file: (i) => _file(i, urgent: true),
      end: end,
      onPage: _onPage,
      onTap: _toggle,
      onMove: _hide,
      onPastEnd: _nextIndex == null ? null : () => _goTo(_nextIndex),
      onBeforeStart: _prevIndex == null
          ? null
          : () => _goTo(_prevIndex, fromEnd: true),
    );
  }

  Color get _ink =>
      AppSettings.readerBackground == 'white' ? Colors.black54 : Colors.white70;

  Widget _busy() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const CircularProgressIndicator(),
      const SizedBox(height: 16),
      Text(
        episodeName(_chapter.name, _chapter.number, manga: true),
        style: TextStyle(color: _ink),
      ),
    ],
  );

  Widget _problemView(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _problem!,
          textAlign: TextAlign.center,
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _ink),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => _open(_index),
          child: const Text('Retry'),
        ),
      ],
    ),
  );

  /// Which page you're on, while the controls are hidden.
  Widget _counter(BuildContext context) => IgnorePointer(
    child: Align(
      alignment: Alignment.bottomCenter,
      child: AnimatedOpacity(
        opacity: _controls ? 0 : 1,
        duration: const Duration(milliseconds: 180),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                '${_page + 1} / ${_pages.length}',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _controlsView(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget bar(Widget child, {required bool top}) => Material(
      color: scheme.surfaceContainer.withValues(alpha: 0.96),
      child: SafeArea(top: top, bottom: !top, child: child),
    );
    final last = _pages.length - 1;
    final at = (_drag ?? _page.toDouble()).clamp(
      0.0,
      last < 0 ? 0.0 : last.toDouble(),
    );
    const numbers = TextStyle(
      fontSize: 13,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    // Right to left: the next chapter is on the left, and the slider runs
    // that way too.
    final previous = IconButton(
      tooltip: 'Previous chapter',
      onPressed: _prevIndex == null ? null : () => _goTo(_prevIndex),
      icon: const Icon(Icons.skip_previous_rounded),
    );
    final next = IconButton(
      tooltip: 'Next chapter',
      onPressed: _nextIndex == null ? null : () => _goTo(_nextIndex),
      icon: const Icon(Icons.skip_next_rounded),
    );

    return Column(
      children: [
        bar(
          top: true,
          SizedBox(
            height: 60,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _chapter.name.isEmpty
                            ? episodeName('', _chapter.number, manga: true)
                            : _chapter.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        widget.anime.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Reading settings',
                  onPressed: _settings,
                  icon: const Icon(Icons.tune_rounded),
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        bar(
          top: false,
          SizedBox(
            height: 60,
            child: Directionality(
              textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
              child: Row(
                children: [
                  _mirrored(previous),
                  Text('${at.round() + (last < 0 ? 0 : 1)}', style: numbers),
                  Expanded(
                    child: Slider(
                      value: at,
                      max: last < 1 ? 1 : last.toDouble(),
                      divisions: last < 1 ? null : last,
                      onChanged: last < 1
                          ? null
                          : (v) => setState(() => _drag = v),
                      onChangeEnd: (v) {
                        _drag = null;
                        _jump(v.round());
                      },
                    ),
                  ),
                  Text('${_pages.length}', style: numbers),
                  _mirrored(next),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The icons don't turn around with the text direction by themselves.
  Widget _mirrored(Widget icon) => Transform.flip(flipX: _rtl, child: icon);
}

/// After the last page.
class _EndCard extends StatelessWidget {
  const _EndCard({
    required this.chapter,
    required this.next,
    required this.light,
    required this.onNext,
    required this.onBack,
  });

  final String chapter;
  final String? next;
  final bool light;
  final VoidCallback onNext;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = light ? Colors.black87 : Colors.white;
    final n = next;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'End of $chapter',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: ink.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              n == null ? 'No newer chapter here yet' : 'Next: $n',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(color: ink),
            ),
            const SizedBox(height: 20),
            FilledButton(
              style: light
                  ? FilledButton.styleFrom(
                      backgroundColor: Colors.black87,
                      foregroundColor: Colors.white,
                    )
                  : null,
              onPressed: n == null ? onBack : onNext,
              child: Text(n == null ? 'Back to its page' : 'Read on'),
            ),
          ],
        ),
      ),
    );
  }
}
