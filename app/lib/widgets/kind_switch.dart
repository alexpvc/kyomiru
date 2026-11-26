import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';

/// Home's title: the one you're in, and the other one to switch to.
class KindTitle extends StatelessWidget {
  const KindTitle({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: AppSettings.manga,
      builder: (context, manga, _) {
        Widget word(String text, bool value) {
          final on = manga == value;
          return Semantics(
            button: true,
            selected: on,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => AppSettings.manga.value = value,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: theme.textTheme.titleLarge!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: on
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurface.withValues(alpha: 0.4),
                  ),
                  child: Text(text),
                ),
              ),
            ),
          );
        }

        // Shrinks on narrow phones and with large text, never wraps.
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              word('Anime', false),
              const SizedBox(width: 14),
              word('Manga', true),
            ],
          ),
        );
      },
    );
  }
}

/// Small button elsewhere: says what's shown, tap for the other.
class KindButton extends StatelessWidget {
  const KindButton({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<bool>(
      valueListenable: AppSettings.manga,
      builder: (context, manga, _) => Padding(
        padding: const EdgeInsets.only(right: 4),
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(64, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            foregroundColor: scheme.onSurface,
            visualDensity: VisualDensity.compact,
          ),
          onPressed: () => AppSettings.manga.value = !manga,
          icon: Icon(
            Icons.swap_horiz_rounded,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          label: Text(
            manga ? 'Manga' : 'Anime',
            semanticsLabel:
                'Showing ${manga ? 'manga' : 'anime'}, '
                'switch to ${manga ? 'anime' : 'manga'}',
          ),
        ),
      ),
    );
  }
}
