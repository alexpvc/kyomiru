import 'package:material_ui/material_ui.dart';

import '../widgets/note.dart';
import '../data/playback.dart';
import '../engine/engine.dart';
import '../widgets/layout.dart';

/// What one source lets you set: preferred server, language, domain...
class SourceSettingsScreen extends StatefulWidget {
  const SourceSettingsScreen({
    super.key,
    required this.source,
    this.load = Engine.settings,
    this.save = Engine.saveSetting,
  });

  final SourceInfo source;

  /// Replaceable for tests.
  final Future<List<SourceSetting>> Function(SourceInfo) load;
  final Future<void> Function(SourceInfo, SourceSetting, Object) save;

  @override
  State<SourceSettingsScreen> createState() => _SourceSettingsScreenState();
}

class _SourceSettingsScreenState extends State<SourceSettingsScreen> {
  List<SourceSetting>? _settings;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _problem = null);
    try {
      final found = await widget
          .load(widget.source)
          .timeout(const Duration(seconds: 25));
      if (mounted) setState(() => _settings = found);
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  Future<void> _set(SourceSetting setting, Object value) async {
    final i = _settings!.indexWhere((s) => s.key == setting.key);
    setState(() => _settings![i] = setting.withValue(value));
    try {
      await widget.save(widget.source, setting, value);
      Playback.forgetServer(widget.source.key);
      if (!mounted) return;
      // Some settings change what others offer, so read them again.
      final fresh = await widget.load(widget.source);
      if (mounted) setState(() => _settings = fresh);
    } catch (e) {
      if (!mounted) return;
      setState(() => _settings![i] = setting);
      ScaffoldMessenger.of(context).note('Couldn\'t save ${setting.title}: $e');
    }
  }

  Future<void> _choose(SourceSetting s) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _OptionSheet(
        title: s.title,
        children: [
          for (final o in s.options)
            ListTile(
              title: Text(o.label),
              trailing: o.value == s.value
                  ? Icon(
                      Icons.check_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    )
                  : null,
              onTap: () => Navigator.pop(context, o.value),
            ),
        ],
      ),
    );
    if (picked != null && picked != s.value) await _set(s, picked);
  }

  Future<void> _chooseMany(SourceSetting s) async {
    final before = s.value as List<String>;
    var chosen = {...before};
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => _OptionSheet(
          title: s.title,
          children: [
            for (final o in s.options)
              CheckboxListTile(
                title: Text(o.label),
                value: chosen.contains(o.value),
                onChanged: (on) => set(
                  () => chosen = on!
                      ? {...chosen, o.value}
                      : ({...chosen}..remove(o.value)),
                ),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (chosen.length == before.length && chosen.containsAll(before)) return;
    // In the source's own order.
    await _set(s, [
      for (final o in s.options)
        if (chosen.contains(o.value)) o.value,
    ]);
  }

  Future<void> _type(SourceSetting s) async {
    final controller = TextEditingController(text: '${s.value}');
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.title),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: s.secret,
          decoration: InputDecoration(
            helperText: s.summary.isEmpty ? null : s.summary,
            helperMaxLines: 4,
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
            child: const Text('Save'),
          ),
        ],
      ),
    );
    // Not disposed here: the dialog still uses it while it animates closed.
    if (text != null && text != s.value) await _set(s, text);
  }

  Widget _tile(SourceSetting s) {
    final detail = s.detail;
    final subtitle = detail.isEmpty ? null : Text(detail);
    return switch (s.kind) {
      SettingKind.toggle => SwitchListTile(
        title: Text(s.title),
        subtitle: subtitle,
        value: s.value as bool,
        onChanged: (v) => _set(s, v),
      ),
      SettingKind.choice => ListTile(
        title: Text(s.title),
        subtitle: subtitle,
        onTap: () => _choose(s),
      ),
      SettingKind.multi => ListTile(
        title: Text(s.title),
        subtitle: subtitle,
        onTap: () => _chooseMany(s),
      ),
      SettingKind.text => ListTile(
        title: Text(s.title),
        subtitle: subtitle,
        onTap: () => _type(s),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final settings = _settings;

    Widget body;
    if (_problem != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Couldn\'t read the settings', style: muted),
              const SizedBox(height: 8),
              Text(
                _problem!,
                textAlign: TextAlign.center,
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
              TextButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    } else if (settings == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (settings.isEmpty) {
      body = Center(
        child: Text('${widget.source.name} has no settings', style: muted),
      );
    } else {
      body = ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [for (final s in settings) _tile(s)],
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(widget.source.name)),
      body: PageBody(maxWidth: 720, child: body),
    );
  }
}

class _OptionSheet extends StatelessWidget {
  const _OptionSheet({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}
