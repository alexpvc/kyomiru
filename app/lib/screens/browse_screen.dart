import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../data/source_health.dart';
import '../widgets/note.dart';
import '../engine/engine.dart';
import '../widgets/kind_switch.dart';
import '../widgets/layout.dart';
import '../widgets/net_image.dart';
import 'search_screen.dart';
import 'source_screen.dart';
import 'source_settings_screen.dart';

/// Sources from your repos: installed ones (tap to browse them) and ones
/// you can install, with updates when a repo publishes a newer version.
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key, required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  /// Language filter for the Available list; null shows every language.
  /// Remembered per kind.
  String? _lang = AppSettings.browseLanguage(manga: AppSettings.manga.value);

  final _text = TextEditingController();

  /// "Updating 2 of 5" while Update all runs.
  String? _updating;

  @override
  void initState() {
    super.initState();
    AppSettings.manga.addListener(_onKind);
  }

  void _onKind() {
    _text.clear();
    _lang = AppSettings.browseLanguage(manga: AppSettings.manga.value);
  }

  void _setLang(String? lang) {
    setState(() => _lang = lang);
    AppSettings.setBrowseLanguage(lang, manga: AppSettings.manga.value);
  }

  /// Updates every source that has a newer version, one after another.
  Future<void> _updateAll(List<SourceInfo> list) async {
    final failed = <String>[];
    for (final (i, s) in list.indexed) {
      if (!mounted) return;
      setState(() => _updating = 'Updating ${i + 1} of ${list.length}');
      try {
        await Engine.update(s);
      } catch (_) {
        failed.add(s.name);
      }
    }
    if (!mounted) return;
    setState(() => _updating = null);
    ScaffoldMessenger.of(context).note(
      failed.isEmpty
          ? 'Updated ${list.length} ${list.length == 1 ? 'source' : 'sources'}'
          : 'Could not update ${failed.join(', ')}',
    );
  }

  @override
  void dispose() {
    AppSettings.manga.removeListener(_onKind);
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Browse'),
        actions: [
          const KindButton(),
          if (Engine.supported)
            IconButton(
              tooltip: 'Search all sources',
              icon: const Icon(Icons.search_rounded),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SearchScreen(onSources: true),
                ),
              ),
            ),
          if (Engine.supported)
            IconButton(
              tooltip: 'Check repos again',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: Engine.refreshSources,
            ),
        ],
      ),
      body: !Engine.supported
          ? const _Empty(
              icon: Icons.extension_outlined,
              title: 'Sources run on the phone',
              text: 'Open the app on your phone to install and browse sources',
            )
          : ListenableBuilder(
              listenable: Listenable.merge([
                Engine.sources,
                Engine.repos,
                AppSettings.adultSources,
                AppSettings.manga,
                SourceHealth.instance,
                _text,
              ]),
              builder: (context, _) => _body(context),
            ),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final state = Engine.sources.value;
    final manga = AppSettings.manga.value;
    final noRepos = !Engine.repos.value.any((r) => r.manga == manga);
    final have = state.installedFor(manga: manga);

    if (noRepos && have.isEmpty) {
      return _Empty(
        icon: Icons.extension_outlined,
        title: manga ? 'No manga repositories yet' : 'No repositories yet',
        text: manga
            ? 'Add a manga repository link in Settings to see its sources here'
            : 'Add a repository link in Settings to see its sources here',
        action: FilledButton.tonalIcon(
          onPressed: widget.onOpenSettings,
          icon: const Icon(Icons.add),
          label: const Text('Add repository'),
        ),
      );
    }

    final adult = AppSettings.adultSources.value;
    final installed = state.visible(adult: adult, manga: manga);
    final updatable = [
      for (final s in installed)
        if (s.updateTo != null) s,
    ];
    final offered = [
      for (final s in state.available)
        if (s.manga == manga) s,
    ];
    final allowed = [
      for (final s in offered)
        if (adult || !s.nsfw) s,
    ];
    final hidden =
        offered.length - allowed.length + have.length - installed.length;
    final text = _text.text.trim();
    final searching = text.isNotEmpty;
    final langs = {for (final s in allowed) s.lang}.toList()..sort();
    final lang = langs.contains(_lang) ? _lang : null;
    final matches = sourcesMatching(allowed, text);
    final available = [
      for (final s in matches)
        if (lang == null || s.lang == lang) s,
    ];
    // Found, but the language filter hides them.
    final elsewhere = searching ? matches.length - available.length : 0;

    return RefreshIndicator(
      onRefresh: Engine.refreshSources,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.only(bottom: bottomClearance(context)),
        children: [
          if (state.loading) const LinearProgressIndicator(minHeight: 2),
          for (final p in state.problems)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                p,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          _Header(
            'Installed',
            action: _updating != null
                ? Text(
                    _updating!,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  )
                : updatable.length > 1
                ? TextButton(
                    onPressed: () => _updateAll(updatable),
                    child: Text('Update all (${updatable.length})'),
                  )
                : null,
          ),
          if (installed.isEmpty)
            _Hint(
              state.loading
                  ? 'Checking…'
                  : 'Nothing installed yet. Pick a source below.',
            ),
          for (final s in installed)
            _SourceTile(
              key: ValueKey(s.key),
              source: s,
              problem: SourceHealth.instance.problemOf(s.key),
            ),
          const _Header('Available'),
          if (allowed.isNotEmpty || searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SearchBar(
                controller: _text,
                constraints: const BoxConstraints(minHeight: 48, maxHeight: 48),
                hintText: 'Find an extension',
                leading: const Icon(Icons.search_rounded),
                textInputAction: TextInputAction.search,
                // Room for results above the keyboard.
                scrollPadding: const EdgeInsets.only(top: 20, bottom: 280),
                trailing: [
                  if (searching)
                    IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: _text.clear,
                    ),
                ],
              ),
            ),
          if (langs.length > 1)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final l in [null, ...langs])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(l == null ? 'All' : languageName(l)),
                        selected: l == lang,
                        onSelected: (_) => _setLang(l),
                      ),
                    ),
                ],
              ),
            ),
          if (available.isEmpty)
            _Hint(
              state.loading
                  ? 'Reading your repositories…'
                  : searching
                  ? elsewhere > 0
                        ? 'Nothing called "$text" in ${languageName(lang!)}'
                        : 'Nothing called "$text" in your repositories'
                  : 'Every source from your repositories is installed',
            ),
          for (final s in available)
            _SourceTile(key: ValueKey(s.key), source: s),
          if (elsewhere > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                onPressed: () => _setLang(null),
                child: Text('Show $elsewhere more in other languages'),
              ),
            ),
          if (hidden > 0 && !searching)
            _Hint('$hidden sources marked 18+ are hidden in Settings'),
        ],
      ),
    );
  }
}

/// One source: icon, name, details, and its install / update / remove control.
class _SourceTile extends StatefulWidget {
  const _SourceTile({super.key, required this.source, this.problem});

  final SourceInfo source;

  /// Its site stopped answering lately: why.
  final String? problem;

  @override
  State<_SourceTile> createState() => _SourceTileState();
}

class _SourceTileState extends State<_SourceTile> {
  /// Install or update progress (0 to 1) while it runs.
  double? _progress;

  Future<void> _run(
    Future<void> Function(void Function(double) onProgress) task,
    String failed,
  ) async {
    setState(() => _progress = 0);
    try {
      await task((p) {
        if (mounted) setState(() => _progress = p);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).note('$failed: $e');
      }
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _uninstall() async {
    final s = widget.source;
    try {
      await Engine.uninstall(s);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).note('Could not remove ${s.name}: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = widget.source;
    final busy = _progress != null;

    final details = [
      s.kind,
      languageName(s.lang),
      if (s.updateTo != null)
        'v${s.version} → v${s.updateTo}'
      else
        'v${s.version}',
    ].join(' · ');

    Widget trailing;
    if (busy) {
      trailing = SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          // Indeterminate until real progress arrives.
          value: (_progress ?? 0) > 0 ? _progress : null,
        ),
      );
    } else if (!s.installed) {
      trailing = OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 36)),
        onPressed: () => _run(
          (p) => Engine.install(s, onProgress: p),
          'Could not install ${s.name}',
        ),
        child: const Text('Install'),
      );
    } else {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (s.updateTo != null)
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 32),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: Theme.of(context).textTheme.labelLarge,
              ),
              onPressed: () => _run(
                (p) => Engine.update(s, onProgress: p),
                'Could not update ${s.name}',
              ),
              child: const Text('Update'),
            ),
          PopupMenuButton<String>(
            tooltip: 'More for ${s.name}',
            onSelected: (v) => v == 'remove'
                ? _uninstall()
                : Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SourceSettingsScreen(source: s),
                    ),
                  ),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'settings', child: Text('Settings')),
              PopupMenuItem(value: 'remove', child: Text('Uninstall')),
            ],
          ),
        ],
      );
    }

    final problem = widget.problem;
    return ListTile(
      leading: Opacity(
        opacity: problem != null ? 0.45 : 1,
        child: _SourceIcon(url: s.iconUrl),
      ),
      title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        problem != null ? 'Not working lately: $problem' : details,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: problem != null
              ? scheme.error
              : s.updateTo != null
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
      trailing: trailing,
      onTap: s.installed && !busy
          ? () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => SourceScreen(source: s)))
          : null,
    );
  }
}

class _SourceIcon extends StatelessWidget {
  const _SourceIcon({this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.extension_outlined,
      color: Theme.of(context).colorScheme.outline,
    );
    final u = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 36,
        height: 36,
        child: u == null || !u.startsWith('http')
            ? fallback
            : NetImage(u, placeholder: fallback),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text, {this.action});

  final String text;

  /// Shown at the right end, e.g. Update all.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, action != null ? 12 : 24, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(32, 64, 32, bottomClearance(context)),
      child: Column(
        children: [
          Icon(icon, size: 48, color: theme.colorScheme.outline),
          const SizedBox(height: 16),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    );
  }
}
