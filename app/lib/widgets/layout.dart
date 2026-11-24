import 'package:material_ui/material_ui.dart';

/// Tablets, and phones held sideways: a side rail replaces the bottom bar.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 720;

/// Space at the bottom of a tab, so the floating bar never hides content.
/// Wide screens have no floating bar.
double bottomClearance(BuildContext context) =>
    isWide(context) ? 24 + MediaQuery.paddingOf(context).bottom : 104.0;

/// For a pushed page: keeps content out from under the system bar, which
/// sits at the side when the phone is held sideways. Optionally also keeps
/// lists from stretching across a whole tablet.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.child, this.maxWidth});

  final Widget child;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final w = maxWidth;
    return SafeArea(
      top: false,
      bottom: false,
      child: w == null
          ? child
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: w),
                child: child,
              ),
            ),
    );
  }
}
