import 'package:material_ui/material_ui.dart';

import '../data/downloads.dart';
import '../engine/downloader.dart';
import '../engine/engine.dart';
import 'note.dart';

/// Where downloads are kept, with a way to change it.
class DownloadLocation extends StatefulWidget {
  const DownloadLocation({super.key});

  @override
  State<DownloadLocation> createState() => _DownloadLocationState();
}

class _DownloadLocationState extends State<DownloadLocation> {
  Downloads get _all => Downloads.instance;

  /// "/storage/emulated/0/Movies" says little; "Phone storage/Movies" does.
  static String _readable(String path) => path
      .replaceFirst('/storage/emulated/0', 'Phone storage')
      .replaceFirst(RegExp(r'^/storage/[0-9A-F]{4}-[0-9A-F]{4}'), 'SD card');

  Future<void> _change() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final primary = Theme.of(context).colorScheme.primary;
        Widget tick(bool on) => on
            ? Icon(Icons.check_rounded, color: primary)
            : const SizedBox.shrink();
        final own = _all.location == null;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.smartphone_rounded),
                title: const Text('App folder'),
                subtitle: const Text('Deleted when you uninstall the app'),
                trailing: tick(own),
                onTap: () => Navigator.pop(context, 'own'),
              ),
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('Choose a folder'),
                subtitle: Text(
                  own ? 'Phone storage or SD card' : _readable(_all.location!),
                ),
                trailing: tick(!own),
                onTap: () => Navigator.pop(context, 'pick'),
              ),
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    if (choice == 'own') {
      if (_all.location != null) await _apply(null);
      return;
    }
    if (!await _allowed() || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final path = await PhoneDownloader.pickFolder();
      if (path != null && path != _all.location && mounted) await _apply(path);
    } catch (e) {
      messenger.note('$e');
    }
  }

  /// Android asks for one permission before an app may use any folder.
  Future<bool> _allowed() async {
    if (await PhoneDownloader.allowFolders(ask: false)) return true;
    if (!mounted) return false;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Allow access to files'),
        content: const Text(
          'To use a folder of your choice, Android needs you to turn on "All '
          'files access" for this app. It lets the app see every file on '
          'the phone; the app only uses the folder you pick. You can turn it '
          'off again at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    if (go != true) return false;
    final ok = await PhoneDownloader.allowFolders(ask: true);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .note('Access is off, so downloads stay where they were');
    }
    return ok;
  }

  Future<void> _apply(String? folder) async {
    final messenger = ScaffoldMessenger.of(context);
    final have = _all.items.where((d) => d.folder != null).toList();
    var move = false;
    if (have.isNotEmpty) {
      final size = sizeLabel(have.fold(0, (sum, d) => sum + d.bytes));
      final n = have.length == 1 ? '1 download' : '${have.length} downloads';
      final answer = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Move your downloads too?'),
          content: Text(
            '$n ($size) can be moved to the new folder. Left where they are, '
            'they still play.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Leave'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Move'),
            ),
          ],
        ),
      );
      if (answer == null) return;
      move = answer;
    }
    try {
      await _all.setLocation(folder, move: move);
      messenger.note(move ? 'Downloads moved' : 'New downloads are kept there');
    } on RepoError catch (e) {
      messenger.note(e.message);
    } catch (e) {
      messenger.note(
        'Some downloads couldn\'t be moved and stay where they are',
      );
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int?>(
      valueListenable: _all.moving,
      builder: (context, left, _) {
        final busy = left != null;
        final location = _all.location;
        return ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('Download location'),
          subtitle: Text(
            busy
                ? (left > 0 ? 'Moving, $left left…' : 'Changing…')
                : location == null
                ? 'App folder'
                : '${_readable(location)}/Anime App',
          ),
          trailing: busy
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : null,
          enabled: Engine.supported && !busy,
          onTap: _change,
        );
      },
    );
  }
}
