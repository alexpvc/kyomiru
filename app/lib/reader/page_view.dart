import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/repo_info.dart';
import '../theme.dart';
import 'page_store.dart';

typedef GetPage = Future<PageFile> Function(int page);

/// One page: a spinner while it loads, Retry when it fails, then the picture
/// at the full width it's given.
class PagePicture extends StatefulWidget {
  const PagePicture({
    super.key,
    required this.page,
    required this.file,
    this.placeholderShape = 1.4,
    this.sharpness = 2,
    this.onShape,
  });

  final int page;
  final GetPage file;

  /// Height over width until the real one is known; null fills the space.
  final double? placeholderShape;

  /// How far you can zoom before it gets soft.
  final double sharpness;

  /// Told the page's real height over width once it has loaded, just
  /// before it takes that size.
  final void Function(double shape)? onShape;

  @override
  State<PagePicture> createState() => _PagePictureState();
}

class _PagePictureState extends State<PagePicture> {
  PageFile? _file;
  Object? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final f = await widget.file(widget.page);
      if (!mounted) return;
      widget.onShape?.call(f.shape);
      setState(() => _file = f);
    } catch (e) {
      if (mounted) setState(() => _problem = e);
    }
  }

  void _retry() {
    setState(() => _problem = null);
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file == null) {
      final problem = _problem;
      final waiting = Center(
        child: problem == null
            ? const SizedBox.square(
                dimension: 28,
                child: CircularProgressIndicator(strokeWidth: 3),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      'Page ${widget.page + 1}: ${sourceProblem(problem)}',
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF8E8E93)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: _retry,
                    child: const Text('Retry'),
                  ),
                ],
              ),
      );
      final shape = widget.placeholderShape;
      return shape == null
          ? waiting
          : AspectRatio(aspectRatio: 1 / shape, child: waiting);
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return AspectRatio(
      aspectRatio: 1 / file.shape,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          // Pieces start on whole pixels, or a thin line shows between them.
          double snap(double v) => (v * dpr).roundToDouble() / dpr;
          final full = file.pieces.first.width;
          var above = 0;
          final parts = <Widget>[];
          for (final p in file.pieces) {
            final top = snap(above * w / full);
            above += p.height;
            final bottom = snap(above * w / full);
            // Decoded no larger than needed: long strips are heavy.
            final wanted = (w * dpr * widget.sharpness).ceil();
            parts.add(
              Positioned(
                left: 0,
                right: 0,
                top: top,
                height: bottom - top,
                child: Image.file(
                  p.file,
                  fit: BoxFit.fill,
                  cacheWidth: wanted < p.width ? math.max(wanted, 1) : null,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => const Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: Color(0xFF8E8E93),
                    ),
                  ),
                ),
              ),
            );
          }
          return Stack(children: parts);
        },
      ),
    );
  }
}

/// Tells single taps from double taps without making side taps wait.
class TapReader {
  TapReader({required this.onSingle, required this.onDouble});

  final VoidCallback onSingle;
  final void Function(Offset at) onDouble;

  Timer? _timer;
  Offset? _first;

  void tap(Offset at) {
    final first = _first;
    if (first != null && (_timer?.isActive ?? false)) {
      _timer!.cancel();
      _first = null;
      if ((first - at).distance < 100) return onDouble(at);
    }
    _first = at;
    _timer = Timer(const Duration(milliseconds: 260), () {
      _first = null;
      onSingle();
    });
  }

  void dispose() => _timer?.cancel();
}

/// Page by page, sideways. Tap the sides to turn, the middle for the
/// controls; pinch or double-tap to zoom.
class PagedView extends StatefulWidget {
  const PagedView({
    super.key,
    required this.count,
    required this.start,
    required this.rightToLeft,
    required this.file,
    required this.end,
    required this.onPage,
    required this.onTap,
    required this.onMove,
    required this.onPastEnd,
    required this.onBeforeStart,
  });

  final int count;
  final int start;
  final bool rightToLeft;
  final GetPage file;

  /// Shown after the last page.
  final Widget end;
  final void Function(int page) onPage;
  final VoidCallback onTap;

  /// You turned a page.
  final VoidCallback onMove;

  /// You turned past the end card; null when there's nothing after it.
  final VoidCallback? onPastEnd;

  /// You turned back from the first page.
  final VoidCallback? onBeforeStart;

  @override
  State<PagedView> createState() => _PagedViewState();
}

class _PagedViewState extends State<PagedView> {
  late final _pages = PageController(initialPage: widget.start);
  late int _at = widget.start;

  /// Fingers on the screen: with two, the page zooms and doesn't turn.
  int _fingers = 0;
  bool _zoomed = false;

  /// Pulled past the first or last page with one swipe.
  double _pulled = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _turn(int step) {
    final to = _at + step;
    if (to > widget.count) return widget.onPastEnd?.call();
    if (to < 0) return widget.onBeforeStart?.call();
    widget.onMove();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) return _pages.jumpToPage(to);
    _pages.animateToPage(
      to,
      duration: const Duration(milliseconds: 220),
      curve: AppTheme.ease,
    );
  }

  /// A tap on one side: which way it turns depends on the reading direction.
  void _side({required bool left}) =>
      _turn(left == widget.rightToLeft ? 1 : -1);

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification) {
      _pulled = 0;
      if (n.dragDetails != null) widget.onMove();
    }
    if (n is OverscrollNotification && n.dragDetails != null) {
      _pulled += n.overscroll;
    }
    if (n is ScrollEndNotification) {
      final pulled = _pulled;
      _pulled = 0;
      if (pulled > 60) widget.onPastEnd?.call();
      if (pulled < -60) widget.onBeforeStart?.call();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => setState(() => _fingers++),
      onPointerUp: (_) => setState(() => _fingers--),
      onPointerCancel: (_) => setState(() => _fingers--),
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: PageView.builder(
          controller: _pages,
          reverse: widget.rightToLeft,
          physics: _zoomed || _fingers > 1
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(parent: ClampingScrollPhysics()),
          itemCount: widget.count + 1,
          onPageChanged: (i) {
            setState(() {
              _at = i;
              _zoomed = false;
            });
            if (i < widget.count) widget.onPage(i);
          },
          itemBuilder: (context, i) => i == widget.count
              ? _Tappable(
                  onLeft: () => _side(left: true),
                  onRight: () => _side(left: false),
                  onMiddle: widget.onTap,
                  child: widget.end,
                )
              : _ZoomPage(
                  key: ValueKey(i),
                  onZoomed: (z) {
                    if (z != _zoomed && i == _at) setState(() => _zoomed = z);
                  },
                  onLeft: () => _side(left: true),
                  onRight: () => _side(left: false),
                  onMiddle: widget.onTap,
                  child: PagePicture(
                    page: i,
                    file: widget.file,
                    placeholderShape: null,
                  ),
                ),
        ),
      ),
    );
  }
}

class _Tappable extends StatelessWidget {
  const _Tappable({
    required this.onLeft,
    required this.onRight,
    required this.onMiddle,
    required this.child,
  });

  final VoidCallback onLeft;
  final VoidCallback onRight;
  final VoidCallback onMiddle;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) {
        final x = d.localPosition.dx / box.maxWidth;
        if (x < 0.28) return onLeft();
        if (x > 0.72) return onRight();
        onMiddle();
      },
      child: child,
    ),
  );
}

/// A page you can zoom into.
class _ZoomPage extends StatefulWidget {
  const _ZoomPage({
    super.key,
    required this.child,
    required this.onZoomed,
    required this.onLeft,
    required this.onRight,
    required this.onMiddle,
  });

  final Widget child;
  final void Function(bool) onZoomed;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  final VoidCallback onMiddle;

  @override
  State<_ZoomPage> createState() => _ZoomPageState();
}

class _ZoomPageState extends State<_ZoomPage>
    with SingleTickerProviderStateMixin {
  final _view = TransformationController();
  late final _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _matrix;
  late final _taps = TapReader(
    onSingle: () => widget.onMiddle(),
    onDouble: _doubleTap,
  );

  static const _doubleTapScale = 2.5;

  bool get _zoomed => _view.value.getMaxScaleOnAxis() > 1.01;

  @override
  void initState() {
    super.initState();
    _view.addListener(() => widget.onZoomed(_zoomed));
    _move.addListener(() {
      final m = _matrix;
      if (m != null) _view.value = m.value;
    });
  }

  @override
  void dispose() {
    _taps.dispose();
    _move.dispose();
    _view.dispose();
    super.dispose();
  }

  void _doubleTap(Offset at) {
    const s = _doubleTapScale;
    final to = _zoomed
        ? Matrix4.identity()
        // Keeps the spot under the finger where it is.
        : (Matrix4.identity()
            ..translateByDouble(-at.dx * (s - 1), -at.dy * (s - 1), 0, 1)
            ..scaleByDouble(s, s, 1, 1));
    _matrix = Matrix4Tween(
      begin: _view.value,
      end: to,
    ).animate(CurvedAnimation(parent: _move, curve: AppTheme.ease));
    _move.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) {
        final x = d.localPosition.dx / box.maxWidth;
        if (!_zoomed && x < 0.28) return widget.onLeft();
        if (!_zoomed && x > 0.72) return widget.onRight();
        _taps.tap(d.localPosition);
      },
      child: InteractiveViewer(
        transformationController: _view,
        minScale: 1,
        maxScale: 5,
        // One finger turns the page until you zoom in.
        panEnabled: _zoomedNow,
        onInteractionEnd: (_) => setState(() {}),
        onInteractionUpdate: (_) {
          if (_zoomedNow != _zoomed) setState(() {});
        },
        child: Center(child: widget.child),
      ),
    ),
  );

  bool get _zoomedNow => _zoomed;
}
