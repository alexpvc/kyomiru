import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import '../engine/engine.dart';
import '../widgets/net_image.dart';

/// Settings section listing the extension repositories, with add and remove.
/// Any repo link works: Aniyomi or Mihon, Mangayomi, CloudStream, Sora or
/// Aidoku.
class ReposSection extends StatelessWidget {
  const ReposSection({super.key});

  Future<void> _add(BuildContext context) async {
    final added = await showDialog<RepoAdded>(
      context: context,
      builder: (_) => const _AddRepoDialog(),
    );
    if (added == null || !context.mounted) return;
    final r = added.repo;
    ScaffoldMessenger.of(context).note(
      added.alreadyAdded
          ? '${r.name} is already added'
          : 'Added ${r.name} · ${_count(added)}',
    );
  }

  Future<void> _remove(BuildContext context, RepoInfo repo) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Engine.removeRepo(repo);
    } catch (e) {
      messenger.note('Could not remove ${repo.name}: $e');
      return;
    }
    messenger.note(
      'Removed ${repo.name}',
      action: 'Undo',
      onAction: () async {
        try {
          await Engine.addRepo(repo.url);
        } catch (e) {
          messenger.note('Could not add ${repo.name} back: $e');
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ValueListenableBuilder<List<RepoInfo>>(
      valueListenable: Engine.repos,
      builder: (context, repos, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (repos.isEmpty)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('No repositories added'),
              subtitle: Text(
                Engine.supported
                    ? 'Paste an anime or manga repository link from Aniyomi, '
                          'Mihon, Mangayomi, CloudStream, Sora or Aidoku'
                    : 'Extensions only run on the phone',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          for (final repo in repos)
            ListTile(
              leading: _RepoIcon(repo: repo),
              title: Text(
                repo.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                // Don't repeat the address when it's already the name.
                [
                  if (repo.manga) 'Manga' else 'Anime',
                  repo.kind,
                  if (repo.name != shortRepoName(repo.url))
                    shortRepoName(repo.url),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              trailing: IconButton(
                tooltip: 'Remove ${repo.name}',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _remove(context, repo),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: Engine.supported ? () => _add(context) : null,
              icon: const Icon(Icons.add),
              label: const Text('Add repository'),
            ),
          ),
          if (Engine.supported && Engine.problem != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                Engine.problem!,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

String _count(RepoAdded r) {
  String part(int n, String kind) =>
      n == 1 ? '1 $kind source' : '$n $kind sources';
  return [
    if (r.sourceCount > 0 || r.mangaCount == 0) part(r.sourceCount, 'anime'),
    if (r.mangaCount > 0) part(r.mangaCount, 'manga'),
  ].join(', ');
}

/// The repo's own icon when it has one, otherwise a neutral glyph.
class _RepoIcon extends StatelessWidget {
  const _RepoIcon({required this.repo});

  final RepoInfo repo;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.extension_outlined,
      color: Theme.of(context).colorScheme.outline,
    );
    final url = repo.iconUrl;
    if (url == null || !url.startsWith('http')) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 28,
        height: 28,
        child: NetImage(url, placeholder: fallback),
      ),
    );
  }
}

/// Paste a link, then wait while the app reads it. Errors stay in the dialog
/// so the link can be fixed without retyping it.
class _AddRepoDialog extends StatefulWidget {
  const _AddRepoDialog();

  @override
  State<_AddRepoDialog> createState() => _AddRepoDialogState();
}

class _AddRepoDialogState extends State<_AddRepoDialog> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final added = await Engine.addRepo(_controller.text);
      if (mounted) Navigator.pop(context, added);
    } on RepoError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not add the repository: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // While reading a repo, Back or a tap outside doesn't close the dialog,
    // so the result (or the error) is never lost.
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Add repository'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              enabled: !_busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Repository link',
                hintText: 'https://…/index.min.json',
                errorText: _error,
                errorMaxLines: 4,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            Text(
              _busy
                  ? 'Reading the repository…'
                  : 'Anime and manga: works with Aniyomi, Mihon, Mangayomi, '
                        'CloudStream, Sora and Aidoku links',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(minHeight: 3),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }
}
