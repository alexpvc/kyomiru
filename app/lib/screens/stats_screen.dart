import 'package:material_ui/material_ui.dart';

import '../data/history.dart';
import '../data/library.dart';
import '../data/stats.dart';
import '../widgets/layout.dart';

/// How much you watched and read, from your library and history.
class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Stats')),
      body: PageBody(
        maxWidth: 720,
        child: ListenableBuilder(
          listenable: Listenable.merge([Library.instance, History.instance]),
          builder: (context, _) {
            final stats = Stats.instance;
            final s = stats.summary();
            final extra = s.estimated - s.watched;
            return ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                bottomClearance(context) + 16,
              ),
              children: [
                _Group(
                  title: 'Anime',
                  numbers: [
                    (_count(s.anime.titles), 'Shows'),
                    (_count(s.anime.done), 'Episodes'),
                    (hoursLabel(s.watched), 'Watched'),
                  ],
                  note: extra >= const Duration(minutes: 30)
                      ? 'About ${hoursLabel(s.estimated)} counting episodes '
                            'you marked as watched yourself.'
                      : null,
                ),
                const SizedBox(height: 16),
                _Group(
                  title: 'Manga',
                  numbers: [
                    (_count(s.manga.titles), 'Series'),
                    (_count(s.manga.done), 'Chapters'),
                    (_count(s.pages), 'Pages'),
                  ],
                ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    'Shows, episodes and chapters come from your library and '
                    'history. Time and pages are counted exactly since '
                    '${_date(stats.since)}; before that, only what was still '
                    'in your history is included.',
                    style: muted,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// "1,234"
String _count(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '$b';
}

String _date(DateTime d) {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// A card with a title and three numbers side by side.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.numbers, this.note});

  final String title;
  final List<(String, String)> numbers;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: muted,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (value, label) in numbers)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          value,
                          maxLines: 1,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 14),
            Text(
              note!,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ],
        ],
      ),
    );
  }
}
