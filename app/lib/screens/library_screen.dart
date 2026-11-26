import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import '../app_settings.dart';
import '../data/downloads.dart';
import '../data/library.dart';
import '../widgets/kind_switch.dart';
import '../widgets/layout.dart';
import '../widgets/anime_card.dart';
import 'downloads_screen.dart';

/// Fixed tabs that match AniList's lists, plus categories you create yourself.
/// Everything here comes from your saved library.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<String> get _custom => AppSettings.categories;

  Future<String?> _askName({String title = 'New category'}) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Name',
            hintText: 'e.g. Rewatch',
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    // Not disposed here: the dialog still uses it while it animates closed.
    return name;
  }

  Future<void> _addCategory() async {
    final trimmed = (await _askName())?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    // Names must differ from each other and from the fixed lists, ignoring
    // capitals, or two tabs would look the same.
    final taken = [
      for (final s in LibraryStatus.values) ...[
        s.label,
        s.labelFor(manga: true),
      ],
      ..._custom,
    ].any((n) => n.toLowerCase() == trimmed.toLowerCase());
    if (taken) {
      ScaffoldMessenger.of(context)
          .note('There is already a tab called "$trimmed"');
      return;
    }
    setState(() => AppSettings.categories = [..._custom, trimmed]);
  }

  Future<void> _deleteCategory(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text(
          'The shows stay in your library; only this category is removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    Library.instance.forgetCategory(name);
    setState(() => AppSettings.categories = [..._custom]..remove(name));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        Library.instance,
        Downloads.instance.revision,
        AppSettings.manga,
      ]),
      builder: (context, _) {
        final manga = AppSettings.manga.value;
        final mine = Library.instance.kind(manga: manga);
        // Chapters can't be downloaded (yet).
        final onlyDownloaded = AppSettings.onlyDownloaded && !manga;
        final filtered = onlyDownloaded || AppSettings.onlyUnwatched;
        final onPhone = Downloads.instance.showsOnPhone;
        List<LibraryEntry> kept(List<LibraryEntry> all) => sortEntries([
          for (final e in all)
            if ((!onlyDownloaded || onPhone.contains(Library.keyOf(e.anime))) &&
                (!AppSettings.onlyUnwatched ||
                    !e.anime.withWatched(e.watched).allWatched))
              e,
        ], AppSettings.librarySort);
        final tabs = <(String, List<LibraryEntry>, bool)>[
          for (final s in LibraryStatus.values)
            (
              s.labelFor(manga: manga),
              kept([
                for (final e in mine)
                  if (e.status == s) e,
              ]),
              false,
            ),
          for (final c in _custom)
            (
              c,
              kept([
                for (final e in mine)
                  if (e.categories.contains(c)) e,
              ]),
              true,
            ),
        ];

        return DefaultTabController(
          // A new key when the tab count changes, so the controller resets cleanly.
          key: ValueKey(tabs.length),
          length: tabs.length,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Library'),
              actions: [
                const KindButton(),
                if (!manga)
                  IconButton(
                    tooltip: 'Downloads',
                    icon: const Icon(Icons.download_rounded),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DownloadsScreen(),
                      ),
                    ),
                  ),
                PopupMenuButton<String>(
                  tooltip: 'Sort',
                  icon: const Icon(Icons.swap_vert_rounded),
                  onSelected: (v) =>
                      setState(() => AppSettings.librarySort = v),
                  itemBuilder: (_) => [
                    for (final (id, label) in librarySorts(manga: manga))
                      CheckedPopupMenuItem(
                        value: id,
                        checked: AppSettings.librarySort == id,
                        child: Text(label),
                      ),
                  ],
                ),
                PopupMenuButton<String>(
                  tooltip: 'Filter',
                  icon: Icon(
                    Icons.filter_list_rounded,
                    color: filtered
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  onSelected: (v) => setState(() {
                    if (v == 'downloaded') {
                      AppSettings.onlyDownloaded = !AppSettings.onlyDownloaded;
                    } else {
                      AppSettings.onlyUnwatched = !AppSettings.onlyUnwatched;
                    }
                  }),
                  itemBuilder: (_) => [
                    if (!manga)
                      CheckedPopupMenuItem(
                        value: 'downloaded',
                        checked: AppSettings.onlyDownloaded,
                        child: const Text('Downloaded'),
                      ),
                    CheckedPopupMenuItem(
                      value: 'unwatched',
                      checked: AppSettings.onlyUnwatched,
                      child: Text(
                        manga
                            ? 'Has unread chapters'
                            : 'Has unwatched episodes',
                      ),
                    ),
                  ],
                ),
                IconButton(
                  tooltip: 'New category',
                  icon: const Icon(Icons.create_new_folder_outlined),
                  onPressed: _addCategory,
                ),
              ],
              bottom: TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  for (final t in tabs)
                    // Long-press a custom category tab to delete it.
                    GestureDetector(
                      onLongPress: t.$3 ? () => _deleteCategory(t.$1) : null,
                      child: Tab(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(t.$1),
                            const SizedBox(width: 6),
                            Text(
                              '${t.$2.length}',
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                fontWeight: FontWeight.w400,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                for (final t in tabs)
                  _Grid(
                    entries: t.$2,
                    isCustom: t.$3,
                    tab: t.$1,
                    filtered: filtered,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The library's sort choices: id and label.
List<(String, String)> librarySorts({required bool manga}) => [
  ('recent', 'Recently changed'),
  ('title', 'Title'),
  ('score', 'Score'),
  ('left', manga ? 'Fewest chapters left' : 'Fewest episodes left'),
];

/// [entries] (newest change first) in the chosen order.
List<LibraryEntry> sortEntries(List<LibraryEntry> entries, String sort) {
  // Unknown counts go last.
  int left(LibraryEntry e) =>
      e.anime.episodes > 0 ? e.anime.episodes - e.watched : 1 << 30;
  final int Function(LibraryEntry, LibraryEntry)? by = switch (sort) {
    'title' => (a, b) => a.anime.title.toLowerCase().compareTo(
      b.anime.title.toLowerCase(),
    ),
    'score' => (a, b) => b.anime.score.compareTo(a.anime.score),
    'left' => (a, b) => left(a).compareTo(left(b)),
    _ => null,
  };
  if (by == null) return entries;
  // Ties keep the newest change first.
  final list = [...entries.indexed]
    ..sort((a, b) {
      final c = by(a.$2, b.$2);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  return [for (final (_, e) in list) e];
}

class _Grid extends StatelessWidget {
  const _Grid({
    required this.entries,
    required this.isCustom,
    required this.tab,
    required this.filtered,
  });

  final List<LibraryEntry> entries;
  final bool isCustom;

  /// A filter is on, so an empty tab may not really be empty.
  final bool filtered;

  /// The tab's name, so the same show in two tabs gets distinct hero tags.
  final String tab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.bookmark_add_outlined,
                size: 40,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                filtered
                    ? 'Nothing matches the filter'
                    : isCustom
                    ? 'Nothing here yet\nOpen a show and tap the bookmark to add it to this category. Long-press this tab to delete the category.'
                    : 'Nothing here yet\nOpen anything and tap the bookmark button to add it',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomClearance(context)),
      gridDelegate: coverGridDelegate,
      itemCount: entries.length,
      itemBuilder: (_, i) => AnimeCard(
        anime: entries[i].anime.withWatched(entries[i].watched),
        heroPrefix: 'library-$tab',
        showProgress: true,
      ),
    );
  }
}
