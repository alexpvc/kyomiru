import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Kyomiru's look: the Blade K and the name. Chosen 2026-12-12.
///
/// The K is three sword-cut pieces on a 100 x 100 grid. Each piece has four
/// corners, which is what lets the opening stretch them into manga panels.
class Brand {
  Brand._();

  static const name = 'Kyomiru';

  /// Graphite, the background behind the logo (icon, opening).
  static const graphite = Color(0xFF17181B);

  /// Bone, the stem and upper arm.
  static const bone = Color(0xFFD9D4CA);

  /// Dusty crimson, the lower arm.
  static const crimson = Color(0xFFA8545B);

  /// The three pieces: stem, upper arm, lower arm. Corners go top-left,
  /// top-right, bottom-right, bottom-left, so they line up with the panels
  /// they turn into.
  static const pieces = <List<Offset>>[
    [Offset(31, 18), Offset(43, 18), Offset(37, 82), Offset(25, 82)],
    [Offset(72, 18), Offset(84, 18), Offset(57, 52), Offset(49, 49)],
    [Offset(49, 60), Offset(57, 57), Offset(80, 82), Offset(68, 82)],
  ];

  static const pieceColors = [bone, bone, crimson];

  /// The middle of the K on its grid.
  static const center = Offset(54.5, 50);

  /// "kyomiru" in Unbounded, the name's font.
  static TextStyle wordmark(double size, {Color color = bone}) =>
      GoogleFonts.unbounded(
        fontSize: size,
        fontWeight: FontWeight.w600,
        color: color,
        height: 1,
      );
}

/// The Blade K at [size], drawn as shapes so it stays sharp at any size.
class KyomiruMark extends StatelessWidget {
  const KyomiruMark({super.key, this.size = 40, this.ink = Brand.bone});

  final double size;

  /// Color of the stem and upper arm (bone on dark, darker on light pages).
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: Brand.name,
      child: CustomPaint(size: Size.square(size), painter: MarkPainter(ink)),
    );
  }
}

class MarkPainter extends CustomPainter {
  const MarkPainter([this.ink = Brand.bone]);

  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    for (var i = 0; i < 3; i++) {
      final path = Path()
        ..addPolygon([for (final p in Brand.pieces[i]) p * s], true);
      canvas.drawPath(path, Paint()..color = i == 2 ? Brand.crimson : ink);
    }
  }

  @override
  bool shouldRepaint(MarkPainter oldDelegate) => oldDelegate.ink != ink;
}

/// The K next to the name, for Settings › About.
class KyomiruLogo extends StatelessWidget {
  const KyomiruLogo({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    // The bone name doesn't read on a light page; use the page's text color.
    final color = Theme.of(context).brightness == Brightness.dark
        ? Brand.bone
        : Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KyomiruMark(size: size, ink: color),
        SizedBox(width: size * 0.25),
        ExcludeSemantics(
          child: Text(
            'kyomiru',
            style: Brand.wordmark(size * 0.55, color: color),
          ),
        ),
      ],
    );
  }
}
