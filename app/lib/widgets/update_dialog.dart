import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../data/update_alerts.dart';
import '../data/updates.dart';

/// The "New version available" pop-up, and the ways it opens: by itself at
/// launch, from Settings › About › Check for updates, and from the "Kyomiru
/// is out" alert (see AlertOpener).
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.release, this.sample = false});

  final Release release;

  /// A made-up release: the download is pretended and nothing installs.
  final bool sample;

  static Future<void> show(
    BuildContext context,
    Release release, {
    bool sample = false,
  }) async {
    if (isOpen) return; // one is enough, and it may be downloading
    _shown = true;
    unawaited(UpdateAlerts.seen(release.version, sample: sample));
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateDialog(release: release, sample: sample),
    );
  }

  /// The pop-up is on screen now.
  static bool get isOpen => _UpdateDialogState._open > 0;

  /// It was on screen since the app started: launch needn't show it again.
  static bool _shown = false;

  /// At launch: quietly asks GitHub at most every 12 hours and shows the
  /// pop-up only if there's something new. Test builds don't ask.
  static Future<void> checkAtLaunch(BuildContext context) async {
    if (kDebugMode || !Platform.isAndroid) return;
    if (!await Updates.due()) return;
    final result = await Updates.check();
    if (result is UpdateAvailable && !_shown && context.mounted) {
      await show(context, result.release);
    }
  }

  /// From Settings: always asks, and says what it found.
  static Future<void> checkNow(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(content: Text('Checking for updates…')),
    );
    final result = await Updates.check();
    messenger.hideCurrentSnackBar();
    if (!context.mounted) return;
    switch (result) {
      case UpdateAvailable(:final release):
        await show(context, release);
      case UpToDate():
        messenger.showSnackBar(
          const SnackBar(content: Text("You're up to date")),
        );
      case UpdateFailed():
        messenger.showSnackBar(
          const SnackBar(
            content: Text("Couldn't check for updates. Try again later."),
          ),
        );
    }
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

enum _Step { idle, downloading, installing }

class _UpdateDialogState extends State<UpdateDialog> {
  static int _open = 0;

  _Step _step = _Step.idle;
  double _progress = 0;
  String? _error;
  File? _apk;
  http.Client? _client;
  Timer? _fake;

  ReleaseAsset? get _asset => widget.release.apkFor(Updates.abi);

  @override
  void initState() {
    super.initState();
    _open++;
  }

  @override
  void dispose() {
    _open--;
    // Closing the pop-up stops a download that's still going.
    _client?.close();
    _fake?.cancel();
    super.dispose();
  }

  Future<void> _update() async {
    final asset = _asset;
    setState(() => _error = null);
    if (widget.sample) return _pretend();
    if (asset == null) {
      setState(() => _error = 'No download for this phone in this release');
      return;
    }
    if (kDebugMode) {
      // A test build has its own app name; installing would replace the
      // real Kyomiru instead.
      setState(() => _error = "Test builds don't install updates");
      return;
    }
    var apk = _apk;
    if (apk == null || !await apk.exists()) {
      setState(() {
        _step = _Step.downloading;
        _progress = 0;
      });
      _client = http.Client();
      try {
        apk = await Updates.download(
          asset,
          client: _client,
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
        _apk = apk;
      } catch (_) {
        if (mounted) {
          setState(() {
            _step = _Step.idle;
            _error = "The download didn't finish. Check your connection.";
          });
        }
        return;
      } finally {
        _client?.close();
        _client = null;
      }
    }
    if (!mounted) return;
    setState(() => _step = _Step.installing);
    final error = await Updates.install(apk);
    // When the install goes through, Android closes Kyomiru and this never
    // runs; getting here means it was cancelled or refused.
    if (mounted) {
      setState(() {
        _step = _Step.idle;
        _error = error;
      });
    }
  }

  /// The sample's download: fills the bar in about three seconds.
  void _pretend() {
    setState(() {
      _step = _Step.downloading;
      _progress = 0;
    });
    _fake = Timer.periodic(const Duration(milliseconds: 60), (t) {
      setState(() => _progress = (_progress + 0.02).clamp(0, 1));
      if (_progress >= 1) {
        t.cancel();
        setState(() {
          _step = _Step.idle;
          _error = 'Sample only: a real update opens the installer here';
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final release = widget.release;
    final size = _asset?.size ?? 0;
    final details = [
      'Version ${release.version}',
      if (release.published case final d?) formatDate(d),
      if (size > 0) formatSize(size),
    ].join('  ·  ');

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 8, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'New version available',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            details,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (Updates.installed case final v?)
                            Text(
                              'You have $v',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Flexible(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Scrollbar(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: ReleaseNotes(release.changelog),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              child: _bottom(theme),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottom(ThemeData theme) {
    final scheme = theme.colorScheme;
    final note = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    if (_step != _Step.idle) {
      final size = _asset?.size ?? 0;
      final label = _step == _Step.installing
          ? 'Opening the installer…'
          : size > 0
          ? 'Downloading…  ${formatSize((size * _progress).round())} of '
                '${formatSize(size)}'
          : 'Downloading…  ${(_progress * 100).round()}%';
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _step == _Step.installing ? null : _progress,
              minHeight: 8,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'The first time, Android asks you to allow installs from '
            'Kyomiru. Allow it, then tap Install.',
            style: note,
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error case final e?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(e, style: note),
          ),
        // Side by side; stacked if big text leaves no room.
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          overflowSpacing: 8,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Remind me later'),
            ),
            FilledButton(
              onPressed: _update,
              child: Text(_apk != null ? 'Install' : 'Update'),
            ),
          ],
        ),
      ],
    );
  }
}

/// "12 Dec 2026".
String formatDate(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// "30 MB", "850 KB".
String formatSize(int bytes) {
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).round()} MB';
  return '${(bytes / 1024).round()} KB';
}

/// Release notes in the little bit of Markdown they use: headings, bullet
/// and numbered lists, paragraphs, **bold**, *italics*, `code` and links.
/// Tables and pictures are left out.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.markdown, {super.key});

  final String markdown;

  static final _emoji = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}]',
    unicode: true,
  );

  /// The "([abc1234](link))" commit links the automatic notes add.
  static final _commitLink = RegExp(r'\s*\(\[[0-9a-f]{7,40}\]\([^)]*\)\)');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium!.copyWith(height: 1.45);
    final blocks = <Widget>[];
    final paragraph = <String>[];

    void endParagraph() {
      if (paragraph.isEmpty) return;
      blocks.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text.rich(_inline(paragraph.join(' '), body, theme)),
        ),
      );
      paragraph.clear();
    }

    for (final raw in markdown.split('\n')) {
      final line = raw.replaceAll(_commitLink, '').trimRight();
      final t = line.trim();
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(t);
      final bullet = RegExp(r'^([-*+]|\d+[.)])\s+(.*)$').firstMatch(t);
      if (t.isEmpty || t.startsWith('|') || t.startsWith('![')) {
        endParagraph();
      } else if (heading != null) {
        endParagraph();
        final text = heading.group(2)!.replaceAll(_emoji, '').trim();
        final level = heading.group(1)!.length;
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 2),
            child: Text.rich(
              _inline(
                text,
                (level <= 2
                        ? theme.textTheme.titleMedium
                        : theme.textTheme.titleSmall)!
                    .copyWith(fontWeight: FontWeight.w600),
                theme,
              ),
            ),
          ),
        );
      } else if (bullet != null) {
        endParagraph();
        final marker = bullet.group(1)!;
        final indent = line.length - line.trimLeft().length >= 2 ? 16.0 : 0.0;
        blocks.add(
          Padding(
            padding: EdgeInsets.only(top: 6, left: indent),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 18,
                  child: Text(
                    RegExp(r'^\d').hasMatch(marker) ? marker : '•',
                    style: body.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
                Expanded(
                  child: Text.rich(_inline(bullet.group(2)!, body, theme)),
                ),
              ],
            ),
          ),
        );
      } else {
        paragraph.add(t);
      }
    }
    endParagraph();
    if (blocks.isEmpty) {
      blocks.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('No notes for this version.', style: body),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks,
    );
  }

  static final _inlinePattern = RegExp(
    r'\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`|\[([^\]]+)\]\([^)]*\)|\*([^*]+)\*|\b_([^_]+)_\b',
  );

  static TextSpan _inline(String text, TextStyle style, ThemeData theme) {
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in _inlinePattern.allMatches(text)) {
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      if (m.group(1) ?? m.group(2) case final bold?) {
        spans.add(
          TextSpan(
            text: bold,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        );
      } else if (m.group(3) case final code?) {
        spans.add(
          TextSpan(
            text: code,
            style: TextStyle(
              fontFamily: 'monospace',
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
            ),
          ),
        );
      } else if (m.group(4) case final link?) {
        spans.add(
          TextSpan(
            text: link,
            style: TextStyle(color: theme.colorScheme.primary),
          ),
        );
      } else if (m.group(5) ?? m.group(6) case final italic?) {
        spans.add(
          TextSpan(
            text: italic,
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      }
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}
