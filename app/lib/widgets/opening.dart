import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../brand.dart';

/// The opening on a fresh start (see docs/opening-p2.md, now with the K):
/// three slashes cut the K, the name fades in, the K breathes while Home
/// loads, then the pieces stretch into a manga page and settle into Home's
/// banner and first two cards.
class Opening {
  Opening._();

  /// True once the opening has been shown in this run of the app.
  static bool played = false;

  /// True once the opening is gone (Home stops sending it pictures).
  static bool finished = false;

  /// When the opening is gone, or was never shown.
  static Future<void> get gone => _gone.future;
  static final _gone = Completer<void>();

  static void finish() {
    finished = true;
    if (!_gone.isCompleted) _gone.complete();
  }

  /// Set by Home when its first row has loaded (or failed).
  static final ready = ValueNotifier<bool>(false);

  /// Home's banner and its first two "Continue" cards, so the panels can
  /// land exactly on them.
  static final bannerKey = GlobalKey();
  static final cardKeys = [GlobalKey(), GlobalKey()];

  /// The pictures Home will show where each piece lands (stem: first
  /// Continue card, upper arm: the banner, lower arm: second card). Home
  /// fills these in; the panels show them while they're a manga page.
  static final art = ValueNotifier<List<String?>>(const [null, null, null]);

  /// Sets one picture, only while the opening can still use it.
  static void setArt(int piece, String? url) {
    if (url == null || art.value[piece] == url) return;
    art.value = [...art.value]..[piece] = url;
  }
}

class OpeningOverlay extends StatefulWidget {
  const OpeningOverlay({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<OpeningOverlay> createState() => _OpeningOverlayState();
}

class _OpeningOverlayState extends State<OpeningOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _t = 0;

  /// When the K stopped waiting and the page started to form.
  double? _holdEnd;

  /// When a tap asked to skip.
  double? _skipAt;

  List<Rect?> _targets = const [null, null, null];
  bool _done = false;

  /// Decoded pictures per piece, and which addresses are loading or done
  /// (a failed one counts as done so it never holds the opening up).
  final _images = <ui.Image?>[null, null, null];
  final _settled = <String>{};
  final _streams = <ImageStream, ImageStreamListener>{};

  /// The intro always plays this long; after it the K waits for Home, but
  /// never past [_maxHold].
  static const _intro = 0.9;
  static const _maxHold = 2.2;
  static const _outro = 2.0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    Opening.art.addListener(_loadArt);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadArt());
  }

  final _asked = <String>{};

  void _loadArt() {
    if (!mounted) return;
    final width =
        (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context))
            .round();
    final urls = Opening.art.value;
    for (var i = 0; i < 3; i++) {
      final url = urls[i];
      if (url == null || !_asked.add('$i$url')) continue;
      final stream = CachedNetworkImageProvider(
        url,
        maxWidth: width,
      ).resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (Opening.art.value[i] == url) _images[i] = info.image;
          _settled.add(url);
          stream.removeListener(listener);
        },
        onError: (_, _) {
          _settled.add(url);
          stream.removeListener(listener);
        },
      );
      _streams[stream] = listener;
      stream.addListener(listener);
    }
  }

  /// Every picture Home asked for has loaded (or failed).
  bool get _artReady =>
      Opening.art.value.every((u) => u == null || _settled.contains(u));

  @override
  void dispose() {
    _ticker.dispose();
    Opening.art.removeListener(_loadArt);
    _streams.forEach((s, l) => s.removeListener(l));
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final t = elapsed.inMicroseconds / 1e6;
    if (_holdEnd == null &&
        t >= _intro &&
        ((Opening.ready.value && _artReady) || t >= _maxHold)) {
      _holdEnd = t;
      _targets = _measure();
    }
    final finished =
        (_holdEnd != null && t - _holdEnd! >= _outro) ||
        (_skipAt != null && t - _skipAt! >= 0.2);
    if (finished) {
      _finish();
      return;
    }
    setState(() => _t = t);
  }

  void _finish() {
    if (_done) return;
    _done = true;
    Opening.finish();
    _ticker.stop();
    widget.onDone();
  }

  /// Where Home's banner and first two cards are on screen right now, in
  /// the order of the K's pieces (stem, upper arm, lower arm).
  List<Rect?> _measure() {
    Rect? rectOf(GlobalKey key) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) return null;
      return box.localToGlobal(Offset.zero) & box.size;
    }

    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final bannerRect = rectOf(Opening.bannerKey);
    Rect? card(int i) {
      final r = rectOf(Opening.cardKeys[i]);
      return r == null
          ? null
          : Rect.fromLTWH(r.left, r.top, r.width, r.width * 9 / 16);
    }

    Rect? onScreen(Rect? r) => r != null && screen.overlaps(r) ? r : null;
    return [onScreen(card(0)), onScreen(bannerRect), onScreen(card(1))];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _skipAt ??= _t,
        child: Semantics(
          label: 'Kyomiru is opening. Tap to skip.',
          child: CustomPaint(
            size: Size.infinite,
            painter: _OpeningPainter(
              t: _t,
              o: _holdEnd == null ? null : _t - _holdEnd!,
              skip: _skipAt == null ? 0 : ((_t - _skipAt!) / 0.2).clamp(0, 1),
              targets: _targets,
              images: _images,
              panel: scheme.surfaceContainerHigh,
            ),
          ),
        ),
      ),
    );
  }
}

class _OpeningPainter extends CustomPainter {
  _OpeningPainter({
    required this.t,
    required this.o,
    required this.skip,
    required this.targets,
    required this.images,
    required this.panel,
  });

  /// Seconds since the start.
  final double t;

  /// Seconds since the page started to form; null while still waiting.
  final double? o;

  /// 0..1 fade when skipping.
  final double skip;

  final List<Rect?> targets;
  final List<ui.Image?> images;
  final Color panel;

  /// The manga page on a 200 x 422 screen, per piece (stem, upper, lower).
  static const _page = [
    [Offset(6, 194), Offset(112, 174), Offset(96, 416), Offset(6, 416)],
    [Offset(6, 6), Offset(194, 6), Offset(194, 150), Offset(6, 186)],
    [Offset(120, 172), Offset(194, 158), Offset(194, 416), Offset(104, 416)],
  ];

  /// Where each piece flies in from during the cut (grid units).
  static const _from = [Offset(2, -18), Offset(16, -16), Offset(16, 16)];

  static double _c(double v) => v.clamp(0.0, 1.0);
  static double _easeOut(double t) => 1 - math.pow(1 - t, 5).toDouble();
  static double _easeInOut(double t) => t < 0.5
      ? 16 * math.pow(t, 5).toDouble()
      : 1 - math.pow(-2 * t + 2, 5).toDouble() / 2;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final all = 1 - skip;
    final out = o ?? -1;

    // Graphite behind everything, fading away to show Home underneath.
    final bg = 1 - _c((out - 1.05) / 0.4);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Brand.graphite.withValues(alpha: bg * all),
    );

    final logo = math.min(w, h) * 0.42;
    final mid = Offset(w / 2, h * 0.45);
    final unit = logo / 100;
    Offset onLogo(Offset p) => mid + (p - Brand.center) * unit;

    // The thin cut line across the K at the very start.
    final cut = t < 0.5 ? math.sin(_c(t / 0.5) * math.pi) * 0.8 : 0.0;
    if (cut > 0) {
      canvas.drawLine(
        onLogo(const Offset(94, 8)),
        onLogo(const Offset(10, 92)),
        Paint()
          ..color = Brand.crimson.withValues(alpha: cut * all)
          ..strokeWidth = 1.4,
      );
    }

    for (var i = 0; i < 3; i++) {
      final appear = _easeOut(_c((t - 0.05 - 0.15 * i) / 0.3));
      final toPage = _easeInOut(_c((out - 0.05 - 0.08 * i) / 0.7));
      final toHome = _easeInOut(_c((out - 0.95 - 0.06 * i) / 0.6));
      final target = targets[i];

      var corners = [
        for (var j = 0; j < 4; j++)
          Offset.lerp(
            onLogo(Brand.pieces[i][j]),
            Offset(_page[i][j].dx * w / 200, _page[i][j].dy * h / 422),
            toPage,
          )!,
      ];
      if (target != null) {
        final home = [
          target.topLeft,
          target.topRight,
          target.bottomRight,
          target.bottomLeft,
        ];
        corners = [
          for (var j = 0; j < 4; j++) Offset.lerp(corners[j], home[j], toHome)!,
        ];
      }
      final shift = _from[i] * unit * (1 - appear);
      corners = [for (final p in corners) p + shift];

      // Breathing while waiting for Home.
      final breathe = o == null && t > 0.7
          ? 0.78 + 0.22 * math.cos((t - 0.7) * 5 - i * 1.1)
          : 1.0;
      // Pieces with nowhere to land fade with the background.
      final leave = target == null
          ? _c((out - 0.95) / 0.4)
          : _c((out - 1.75) / 0.2);
      final alpha = appear * breathe * (1 - leave) * all;
      if (alpha <= 0) continue;

      final art = _c((out - 0.45 - 0.09 * i) / 0.5);
      final fill = Color.lerp(i == 2 ? Brand.crimson : Brand.bone, panel, art)!;
      // Once landed, take the card's rounded corners so it matches exactly.
      final path = target != null && toHome >= 1
          ? (Path()..addRRect(
              RRect.fromRectAndRadius(target, Radius.circular(i == 1 ? 16 : 8)),
            ))
          : (Path()..addPolygon(corners, true));
      canvas.drawPath(path, Paint()..color = fill.withValues(alpha: alpha));

      // The real picture fades into the panel, filling it like a cover.
      final image = images[i];
      if (image != null && art > 0) {
        canvas.save();
        canvas.clipPath(path);
        paintImage(
          canvas: canvas,
          rect: path.getBounds(),
          image: image,
          fit: BoxFit.cover,
          opacity: art * alpha,
          filterQuality: FilterQuality.medium,
        );
        canvas.restore();
      }

      // Panel borders while it's a manga page.
      final lines = toPage * (1 - _c((out - 0.95) / 0.3));
      if (lines > 0) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round
            ..color = Brand.bone.withValues(alpha: lines * alpha),
        );
      }
    }

    // The name under the K.
    final name = _c((t - 0.5) / 0.4) * (1 - _c(out / 0.2)) * all;
    if (name > 0) {
      final text = TextPainter(
        text: TextSpan(
          text: 'kyomiru',
          style: Brand.wordmark(
            logo * 0.17,
            color: Brand.bone.withValues(alpha: name),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(w / 2 - text.width / 2, mid.dy + logo * 0.62));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_OpeningPainter old) =>
      old.t != t || old.o != o || old.skip != skip || old.images != images;
}
