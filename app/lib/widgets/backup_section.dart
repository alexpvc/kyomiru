import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/backup.dart';
import '../engine/engine.dart';

/// Settings › Backup: save everything to a file, or bring it back.
class BackupSection extends StatelessWidget {
  const BackupSection({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.save_alt_rounded),
          title: const Text('Make a backup'),
          subtitle: const Text(
            'Library, history, progress, repos, extensions and settings, '
            'in one file you keep',
          ),
          onTap: () => _make(context),
        ),
        ListTile(
          leading: const Icon(Icons.settings_backup_restore_rounded),
          title: const Text('Restore a backup'),
          subtitle: const Text('Brings everything back from a backup file'),
          onTap: () => _restore(context),
        ),
      ],
    );
  }
}

void _say(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

String _problem(Object e) => e is MissingPluginException
    ? 'Backups work on the phone'
    : e is PlatformException
    ? (e.message ?? e.code)
    : '$e';

Future<void> _make(BuildContext context) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final text = Backup.make(
      prefs: Backup.collect(prefs),
      repos: [for (final r in Engine.repos.value) r.url],
      sources: [
        for (final s in Engine.sources.value.installed)
          BackupSource(s.key, s.name),
      ],
    );
    final saved = await Backup.saveFile(Backup.fileName(DateTime.now()), text);
    if (!context.mounted || saved == null) return;
    _say(context, saved ? 'Backup saved' : 'Could not save the backup');
  } catch (e) {
    if (context.mounted) _say(context, _problem(e));
  }
}

String _date(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${months[d.month - 1]} ${d.year}, ${d.hour}:$m';
}

Future<void> _restore(BuildContext context) async {
  final BackupContent backup;
  try {
    final text = await Backup.openFile();
    if (text == null) return;
    backup = Backup.read(text);
  } catch (e) {
    if (context.mounted) _say(context, _problem(e));
    return;
  }
  if (!context.mounted) return;

  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Restore this backup?'),
      content: Text(
        [
          if (backup.made != null) 'Made ${_date(backup.made!)}',
          backup.summary,
          '',
          'This replaces the library, history, progress and settings on '
              'this phone. Repos and extensions from the backup are added; '
              'nothing is removed. The app restarts when it\'s done.',
        ].join('\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Restore'),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;

  final status = ValueNotifier('Starting');
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: status,
                builder: (context, text, _) => Text(text),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  final missed = await _restoreExtensions(backup, status);
  status.value = 'Restoring your library';
  try {
    await Backup.apply(await SharedPreferences.getInstance(), backup);
  } catch (e) {
    navigator.pop();
    if (context.mounted) _say(context, 'Could not restore: ${_problem(e)}');
    return;
  }
  navigator.pop();
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Restored'),
        content: Text(
          [
            if (missed.isNotEmpty)
              'These could not be added: ${missed.join(', ')}. You can add '
                  'them later from Browse.\n',
            'The app will now restart.',
          ].join('\n'),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Restart'),
          ),
        ],
      ),
    ),
  );
  await Backup.restartApp();
}

/// Adds the backup's repos and installs its extensions, skipping what's
/// already here. Returns the names of what failed.
Future<List<String>> _restoreExtensions(
  BackupContent backup,
  ValueNotifier<String> status,
) async {
  final missed = <String>[];
  final have = {for (final r in Engine.repos.value) r.url};
  final repos = [
    for (final r in backup.repos)
      if (!have.contains(r)) r,
  ];
  for (final (i, url) in repos.indexed) {
    status.value = 'Adding repos (${i + 1} of ${repos.length})';
    try {
      await Engine.addRepo(url);
    } catch (_) {
      missed.add(repoDisplayName(null, url));
    }
  }
  if (backup.sources.isEmpty) return missed;

  status.value = 'Reading extensions';
  await Engine.refreshSources();
  final installed = {for (final s in Engine.sources.value.installed) s.key};
  final todo = [
    for (final s in backup.sources)
      if (!installed.contains(s.key)) s,
  ];
  for (final (i, s) in todo.indexed) {
    status.value = 'Installing ${s.name} (${i + 1} of ${todo.length})';
    final info = Engine.sources.value.available
        .where((a) => a.key == s.key)
        .firstOrNull;
    try {
      if (info == null) throw const RepoError('gone');
      await Engine.install(info);
    } catch (_) {
      missed.add(s.name);
    }
  }
  return missed;
}
