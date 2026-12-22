import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'page_view.dart';

/// All pages under each other, for webtoons. Pinch or double-tap to zoom;
/// pull past the end for the next chapter.
class StripView extends StatefulWidget {
  const StripView({
    super.key,
    required this.count,
    required this.start,
    required this.file,
    required this.end,
    required this.onPage,
    required this.onTap,
    required this.onMove,
    required this.onPastEnd,
  });

  final int count;

  /// The page at the top to begin with.
  final int start;
  final GetPage file;
  final Widget end;
  final void Function(int page) onPage;
  final VoidCallback onTap;
  final VoidCallback onMove;
  final VoidCallback onPastEnd;

  @override
  State<StripView> createState() => _StripViewState();
}

class _StripViewState extends State<StripView>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();

  /// Pages before the first one grow upwards from here, so loading them
  /// never moves what you're looking at.
  final _centre = GlobalKey();
  late final _keys = [for (var i = 0; i < widget.count; i++) GlobalKey()];

  /// Height over width of the pages loaded so far, so a page that comes
  /// back on screen has its real size straight away.
  final _shapes = <int, double>{};
  static const _guess = 1.4;

  double _scale = 1;
  double _x = 0;
  int _fingers = 0;

  double _scaleAtStart = 1;
  double _pulled = 0;
  bool _leaving = false;
  bool _looking = false;
  Size _size = Size.zero;

  /// Double tap glides into and out of zoom instead of jumping.
  late final _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(_glideStep);
  Animation<double>? _glideScale;
  Offset _glideAt = Offset.zero;

  late final _taps = TapReader(
    onSingle: () => widget.onTap(),
    onDouble: _doubleTap,
  );

  @override
  void dispose() {
    _taps.dispose();
    _glide.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------- zoom

  /// Zooms around a spot on the screen, which stays where it is.
  void _zoomTo(double scale, Offset at) {
    final s = scale.clamp(1.0, 3.0);
    final before = _scale;
    if (s == before) return;
    final contentX = (at.dx - _x) / before;
    final p = _scroll.position;
    // Zoomed in, the screen and the end card take up less of the strip, so
    // the end moves. The new end is worked out here: holding on to the old
    // one would make the tapped spot drift.
    final shorter = p.viewportDimension - _size.height / s;
    final end = p.maxScrollExtent + shorter * (1 - _endShare);
    final offset = (p.pixels + at.dy / before - at.dy / s).clamp(
      p.minScrollExtent,
      math.max<double>(p.minScrollExtent, end),
    );
    setState(() {
      _scale = s;
      _x = _limitX(at.dx - contentX * s, s);
    });
    _scroll.jumpTo(offset);
  }

  double _limitX(double x, double s) => x.clamp(_size.width * (1 - s), 0.0);

  void _doubleTap(Offset at) {
    _glideAt = at;
    _glideScale = Tween<double>(
      begin: _scale,
      end: _scale > 1.01 ? 1 : 2,
    ).animate(CurvedAnimation(parent: _glide, curve: AppTheme.ease));
    _glide.forward(from: 0);
  }

  void _glideStep() {
    final to = _glideScale;
    if (to == null || !mounted || !_scroll.hasClients) return;
    _zoomTo(to.value, _glideAt);
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount > 1) {
      _zoomTo(_scaleAtStart * d.scale, d.localFocalPoint);
    }
    if (_scale <= 1.01) return;
    setState(() => _x = _limitX(_x + d.focalPointDelta.dx, _scale));
    final p = _scroll.position;
    _scroll.jumpTo(
      (p.pixels - d.focalPointDelta.dy / _scale).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      ),
    );
  }

  // ------------------------------------------------------------------ pages

  /// The page across the middle of the screen; the last one once you reach
  /// the end.
  void _look() {
    if (!mounted || !_scroll.hasClients) return;
    final p = _scroll.position;
    // The end card fills most of a screen, so seeing half of it means the
    // last page is read.
    if (p.extentAfter < _endHeight * 0.6) {
      return widget.onPage(widget.count - 1);
    }
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final middle = box.localToGlobal(Offset(0, box.size.height / 2)).dy;
    for (final (i, k) in _keys.indexed) {
      final b = k.currentContext?.findRenderObject() as RenderBox?;
      if (b == null || !b.hasSize || !b.attached) continue;
      final top = b.localToGlobal(Offset.zero).dy;
      final bottom = b.localToGlobal(Offset(0, b.size.height)).dy;
      if (top <= middle && middle < bottom) return widget.onPage(i);
    }
  }

  /// How much of the screen the end card fills.
  static const _endShare = 0.7;
  double get _endHeight => _size.height / _scale * _endShare;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification) {
      _pulled = 0;
      if (n.dragDetails != null) widget.onMove();
    }
    if (n is ScrollUpdateNotification && !_looking) {
      // Once the new places are known.
      _looking = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _looking = false;
        _look();
      });
    }
    if (n is OverscrollNotification && n.dragDetails != null) {
      _pulled += n.overscroll;
    }
    if (n is ScrollEndNotification) {
      final pulled = _pulled;
      _pulled = 0;
      if (pulled > 90 && !_leaving) {
        _leaving = true;
        widget.onPastEnd();
      }
    }
    return false;
  }

  /// A page that loads after you've scrolled past it grows from its
  /// placeholder to its real height. Below the screen that changes nothing
  /// you see, but above it it would push the strip down, which made fast
  /// scrolling shake. So the scroll position moves along by the same amount.
  /// Pages before the first one grow upwards already.
  void _grew(int i, double shape) {
    final before = _shapes[i] ?? _guess;
    _shapes[i] = shape;
    if (i < widget.start || shape == before || !_scroll.hasClients) return;
    final page = _keys[i].currentContext?.findRenderObject() as RenderBox?;
    final strip = context.findRenderObject() as RenderBox?;
    if (page == null || !page.hasSize || !page.attached) return;
    if (strip == null || !strip.hasSize) return;
    final top = page.localToGlobal(Offset.zero).dy;
    if (top >= strip.localToGlobal(Offset.zero).dy) return;
    _scroll.position.correctBy(page.size.width * shape - page.size.height);
  }

  Widget _page(int i) => PagePicture(
    key: _keys[i],
    page: i,
    file: widget.file,
    sharpness: 1.5,
    placeholderShape: _shapes[i] ?? _guess,
    onShape: (shape) => _grew(i, shape),
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        _size = box.biggest;
        // On a wide screen a strip this wide would be huge.
        final width = _size.width > 720 ? 720.0 : _size.width;
        return Listener(
          onPointerDown: (_) => setState(() => _fingers++),
          onPointerUp: (_) => setState(() => _fingers--),
          onPointerCancel: (_) => setState(() => _fingers--),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _taps.tap(d.localPosition),
            onScaleStart: (_) {
              _glide.stop();
              _scaleAtStart = _scale;
              widget.onMove();
            },
            onScaleUpdate: _onScaleUpdate,
            child: ClipRect(
              child: Transform(
                transform: Matrix4.identity()
                  ..translateByDouble(_x, 0, 0, 1)
                  ..scaleByDouble(_scale, _scale, 1, 1),
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minHeight: 0,
                  // Zoomed in, less of the strip fits on the screen.
                  maxHeight: _size.height / _scale,
                  minWidth: _size.width,
                  maxWidth: _size.width,
                  child: SizedBox(
                    height: _size.height / _scale,
                    child: Center(
                      child: SizedBox(
                        width: width,
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _onScroll,
                          child: CustomScrollView(
                            controller: _scroll,
                            center: _centre,
                            physics: _fingers > 1
                                ? const NeverScrollableScrollPhysics()
                                : const ClampingScrollPhysics(),
                            slivers: [
                              SliverList.builder(
                                itemCount: widget.start,
                                itemBuilder: (_, i) =>
                                    _page(widget.start - 1 - i),
                              ),
                              SliverList.builder(
                                key: _centre,
                                itemCount: widget.count - widget.start,
                                itemBuilder: (_, i) => _page(widget.start + i),
                              ),
                              SliverToBoxAdapter(
                                child: SizedBox(
                                  height: _endHeight,
                                  child: widget.end,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
