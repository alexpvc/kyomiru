import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../brand.dart';
import '../data/downloads.dart';
import '../data/episode_alerts.dart';
import '../data/reading.dart';
import '../data/update_alerts.dart';
import '../data/updates.dart';
import '../widgets/account.dart';
import '../widgets/backup_section.dart';
import '../widgets/download_location.dart';
import '../widgets/layout.dart';
import '../widgets/update_dialog.dart';
import 'repos_section.dart';
import 'stats_screen.dart';

/// Repositories (kept by the extension engine), appearance, player, about.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String get _quality => AppSettings.quality;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: PageBody(
        maxWidth: 720,
        child: ListView(
          padding: EdgeInsets.only(bottom: bottomClearance(context)),
          children: [
            _SectionHeader('Profile'),
            const ProfileTile(),
            ListTile(
              leading: const Icon(Icons.insights_rounded),
              title: const Text('Stats'),
              subtitle: const Text('Shows, episodes, hours, chapters, pages'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const StatsScreen()),
              ),
            ),
            _SectionHeader('Linked accounts'),
            const LinkedAccounts(),
            const Divider(height: 32),
            _SectionHeader('Notifications'),
            ValueListenableBuilder(
              valueListenable: AppSettings.episodeAlerts,
              builder: (context, on, _) => SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('New episode alerts'),
                subtitle: const Text(
                  'About twice a day, for shows you\'re watching here or on '
                  'AniList',
                ),
                value: on,
                onChanged: (v) {
                  AppSettings.episodeAlerts.value = v;
                  if (v) EpisodeAlerts.askPermission();
                },
              ),
            ),
            ValueListenableBuilder(
              valueListenable: AppSettings.updateAlerts,
              builder: (context, on, _) => SwitchListTile(
                secondary: const Icon(Icons.system_update_rounded),
                title: const Text('App update notifications'),
                subtitle: const Text(
                  'When a new version of Kyomiru is out, once per version',
                ),
                value: on,
                onChanged: (v) {
                  AppSettings.updateAlerts.value = v;
                  if (v) EpisodeAlerts.askPermission();
                },
              ),
            ),
            // Kyomiru Dev only: try alerts without waiting for an episode.
            if (kDebugMode)
              ListTile(
                leading: const Icon(Icons.science_outlined),
                title: const Text('Send a sample alert'),
                subtitle: const Text('Test builds only'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => EpisodeAlerts.sample(1),
                      child: const Text('One'),
                    ),
                    TextButton(
                      onPressed: () => EpisodeAlerts.sample(3),
                      child: const Text('Three'),
                    ),
                  ],
                ),
              ),
            if (kDebugMode)
              ListTile(
                leading: const Icon(Icons.science_outlined),
                title: const Text('Send a sample update alert'),
                subtitle: const Text('Test builds only'),
                onTap: UpdateAlerts.sample,
              ),
            const Divider(height: 32),
            _SectionHeader('Extension repositories'),
            const ReposSection(),
            ValueListenableBuilder<bool>(
              valueListenable: AppSettings.adultSources,
              builder: (context, on, _) => SwitchListTile(
                secondary: const Icon(Icons.no_adult_content_rounded),
                title: const Text('Allow 18+ sources'),
                subtitle: const Text(
                  'Off hides sources marked 18+ from Browse and searches. Repos '
                  'also mark ordinary sites that have a few 18+ shows; those you '
                  'installed stay.',
                ),
                value: on,
                onChanged: (v) => AppSettings.adultSources.value = v,
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 32),
            _SectionHeader('Appearance'),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Accent color'),
              subtitle: ListenableBuilder(
                listenable: Listenable.merge([
                  AppSettings.accent,
                  AppSettings.useWallpaper,
                  AppSettings.wallpaperColor,
                ]),
                builder: (context, _) {
                  final wallpaper = AppSettings.wallpaperColor.value;
                  final fromWallpaper =
                      AppSettings.useWallpaper.value && wallpaper != null;
                  return Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        // Only on phones that offer wallpaper colors.
                        if (wallpaper != null)
                          _Swatch(
                            name: 'From wallpaper',
                            color: wallpaper,
                            selected: fromWallpaper,
                            icon: Icons.wallpaper_rounded,
                            onTap: () => AppSettings.useWallpaper.value = true,
                          ),
                        for (final (name, color) in AppSettings.accentChoices)
                          _Swatch(
                            name: name,
                            color: color,
                            selected:
                                !fromWallpaper &&
                                color == AppSettings.accent.value,
                            onTap: () {
                              AppSettings.useWallpaper.value = false;
                              AppSettings.accent.value = color;
                            },
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.dark_mode_outlined),
              title: const Text('Theme'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ValueListenableBuilder<String>(
                  valueListenable: AppSettings.theme,
                  builder: (context, current, _) => SegmentedButton<String>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: [
                      for (final (id, label, _) in AppSettings.themeChoices)
                        ButtonSegment(value: id, label: Text(label)),
                    ],
                    selected: {current},
                    onSelectionChanged: (s) =>
                        AppSettings.theme.value = s.first,
                  ),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.language),
              title: const Text('Language'),
              trailing: Text(
                'English',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const Divider(height: 32),
            _SectionHeader('Player'),
            ListTile(
              leading: const Icon(Icons.high_quality_outlined),
              title: const Text('Preferred quality'),
              trailing: DropdownButton<String>(
                value: _quality,
                underline: const SizedBox(),
                items: const ['Auto', '1080p', '720p', '480p']
                    .map((q) => DropdownMenuItem(value: q, child: Text(q)))
                    .toList(),
                onChanged: (q) => setState(() => AppSettings.quality = q!),
              ),
            ),
            const Divider(height: 32),
            _SectionHeader('Manga reader'),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('Reading mode'),
              subtitle: const Text(
                'Each manga can have its own, set while reading',
              ),
              trailing: DropdownButton<String>(
                value: AppSettings.readingMode,
                underline: const SizedBox(),
                items: [
                  const DropdownMenuItem(value: 'auto', child: Text('Auto')),
                  for (final m in ReadingMode.values)
                    DropdownMenuItem(value: m.name, child: Text(m.label)),
                ],
                onChanged: (v) => setState(() => AppSettings.readingMode = v!),
              ),
            ),
            const Divider(height: 32),
            _SectionHeader('Downloads'),
            SwitchListTile(
              secondary: const Icon(Icons.wifi_rounded),
              title: const Text('Only on Wi-Fi'),
              value: Downloads.instance.wifiOnly,
              onChanged: (v) => setState(() => Downloads.instance.wifiOnly = v),
            ),
            const DownloadLocation(),
            ListTile(
              leading: const Icon(Icons.high_quality_outlined),
              title: const Text('Download quality'),
              trailing: DropdownButton<String>(
                value: AppSettings.downloadQuality,
                underline: const SizedBox(),
                items: [
                  for (final q in const ['Best', '1080p', '720p', '480p'])
                    DropdownMenuItem(value: q, child: Text(q)),
                ],
                onChanged: (q) =>
                    setState(() => AppSettings.downloadQuality = q!),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.record_voice_over_outlined),
              title: const Text('Sub or dub'),
              subtitle: const Text('Servers to prefer, when they say which'),
              trailing: DropdownButton<String>(
                value: AppSettings.downloadAudio,
                underline: const SizedBox(),
                items: [
                  for (final a in const ['Any', 'Sub', 'Dub'])
                    DropdownMenuItem(value: a, child: Text(a)),
                ],
                onChanged: (a) =>
                    setState(() => AppSettings.downloadAudio = a!),
              ),
            ),
            const Divider(height: 32),
            _SectionHeader('Backup'),
            const BackupSection(),
            const Divider(height: 32),
            _SectionHeader('About'),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: KyomiruLogo(size: 36),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Version'),
              subtitle: Text(Updates.installed ?? 'Unknown'),
            ),
            ListTile(
              leading: const Icon(Icons.system_update_rounded),
              title: const Text('Check for updates'),
              subtitle: const Text('New versions come from GitHub'),
              onTap: () => UpdateDialog.checkNow(context),
              // Test builds: hold to see the pop-up with a made-up release.
              onLongPress: kDebugMode
                  ? () =>
                        UpdateDialog.show(context, Release.sample, sample: true)
                  : null,
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Open-source licenses'),
              subtitle: const Text('The code and fonts Kyomiru is built with'),
              onTap: () => showLicensePage(
                context: context,
                applicationName: Brand.name,
                applicationVersion: Updates.installed,
                applicationIcon: const Padding(
                  padding: EdgeInsets.all(12),
                  child: KyomiruMark(size: 48),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// One round color choice. The wallpaper choice also carries a small icon so
/// it reads as "from your wallpaper", not just another color.
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.name,
    required this.color,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final onColor = color.computeLuminance() > 0.4
        ? Colors.black87
        : Colors.white;
    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: selected,
        label: '$name accent',
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? Theme.of(context).colorScheme.onSurface
                    : Colors.transparent,
                width: 3,
              ),
            ),
            child: selected || icon != null
                ? Icon(selected ? Icons.check : icon, size: 18, color: onColor)
                : null,
          ),
        ),
      ),
    );
  }
}
