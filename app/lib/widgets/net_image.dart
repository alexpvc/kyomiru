import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'motion.dart';

/// An image from the internet that is saved on the phone after the first
/// load, so covers and banners appear instantly next time and use no data.
///
/// Shows [placeholder] while loading (and if it fails), then fades the image
/// in. The image is decoded at the size it's drawn, not its full resolution,
/// which keeps long cover grids light on memory.
class NetImage extends StatelessWidget {
  const NetImage(
    this.url, {
    super.key,
    required this.placeholder,
    this.fit = BoxFit.cover,
  });

  final String url;
  final Widget placeholder;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final still = reduceMotion(context);
    return LayoutBuilder(
      builder: (context, box) {
        // Decode at the drawn width, rounded up to steps of 64 px so small
        // layout changes reuse the same decoded image.
        final w = box.maxWidth.isFinite ? box.maxWidth * dpr : null;
        final decodeWidth = w == null ? null : ((w / 64).ceil() * 64);
        return CachedNetworkImage(
          imageUrl: url,
          fit: fit,
          width: double.infinity,
          height: double.infinity,
          memCacheWidth: decodeWidth,
          fadeInDuration: Duration(milliseconds: still ? 0 : 280),
          fadeOutDuration: Duration.zero,
          fadeInCurve: AppTheme.ease,
          placeholder: (_, _) => placeholder,
          errorWidget: (_, _, _) => placeholder,
        );
      },
    );
  }
}
