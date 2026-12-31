import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_settings.dart';
import 'data/anilist_account.dart';
import 'data/profile.dart';
import 'data/stats.dart';
import 'data/downloads.dart';
import 'data/episode_alerts.dart';
import 'data/history.dart';
import 'data/library.dart';
import 'data/playback.dart';
import 'data/reading.dart';
import 'data/source_health.dart';
import 'data/source_links.dart';
import 'data/update_alerts.dart';
import 'engine/downloader.dart';
import 'engine/engine.dart';
import 'screens/alert_opener.dart';
import 'screens/browse_screen.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/settings_screen.dart';
import 'theme.dart';
import 'widgets/layout.dart';
import 'widgets/opening.dart';
import 'widgets/update_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _addFontLicenses();
  await AppSettings.load(); // read saved settings before the first frame
  await Library.instance.load();
  await AniListAccount.instance.load();
  await Profile.instance.load();
  await SourceLinks.load();
  await Playback.load();
  await Reading.load();
  await SourceHealth.instance.load();
  EpisodeAlerts.start();
  UpdateAlerts.start();
  if (AppSettings.episodeAlerts.value) unawaited(EpisodeAlerts.askPermission());
  await History.instance.load();
  await Stats.instance.load(); // after History: the first run starts from it
  Downloads.instance = Downloads(PhoneDownloader());
  await Downloads.instance.load();
  // Start the extension engine in the background; the UI doesn't wait for it.
  unawaited(Engine.init());
  unawaited(Downloads.instance.start());
  // Started from an alert (new episode, or new Kyomiru): go straight there,
  // without the opening.
  final alert = await EpisodeAlerts.takeOpen();
  final update = await UpdateAlerts.takeOpen();
  AppShell.fromAlert = alert != null || update != null;
  if (AppShell.fromAlert) Opening.played = true;
  runApp(const AnimeApp());
  AlertOpener.start(alert, update: update);
}

/// The bundled fonts' licenses, for Settings › About › Open-source licenses
/// (Flutter lists the code packages by itself).
void _addFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (font, file) in [
      ('Unbounded', 'unbounded_license.txt'),
      ('Roboto', 'roboto_license.txt'),
    ]) {
      final text = await rootBundle.loadString('assets/fonts/$file');
      yield LicenseEntryWithLineBreaks([font], text);
    }
  });
}

class AnimeApp extends StatelessWidget {
  const AnimeApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Android 12+ offers colors taken from the wallpaper; elsewhere both are
    // null and the wallpaper option stays hidden in Settings.
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        final wallpaper = darkDynamic?.primary ?? lightDynamic?.primary;
        if (AppSettings.wallpaperColor.value != wallpaper) {
          // Tell Settings after this frame (can't change state mid-build).
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => AppSettings.wallpaperColor.value = wallpaper,
          );
        }
        return _themed(wallpaper);
      },
    );
  }

  /// Rebuilds the theme whenever the accent or theme changes in Settings.
  Widget _themed(Color? wallpaper) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppSettings.accent,
        AppSettings.theme,
        AppSettings.useWallpaper,
      ]),
      builder: (context, _) {
        final accent = AppSettings.useWallpaper.value && wallpaper != null
            ? wallpaper
            : AppSettings.accent.value;
        final mode = AppSettings.theme.value;
        return MaterialApp(
          title: 'Kyomiru',
          navigatorKey: AlertOpener.navigator,
          debugShowCheckedModeBanner: false,
          themeMode: switch (mode) {
            'system' => ThemeMode.system,
            'light' => ThemeMode.light,
            _ => ThemeMode.dark,
          },
          theme: AppTheme.build(accent, Brightness.light),
          darkTheme: AppTheme.build(
            accent,
            Brightness.dark,
            pureBlack: mode == 'black',
          ),
          home: const AppShell(),
        );
      },
    );
  }
}

/// The main frame: floating nav bar on phones, side rail on wide screens.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  /// Started from an alert: no update pop-up over the episode this time.
  static bool fromAlert = false;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  int _index = 0;

  /// The opening plays once per fresh start (not with Remove animations).
  bool _opening = !Opening.played;

  /// Keeps the tabs alive when turning the phone swaps the layout around
  /// them (the player does that every time).
  final _tabs = GlobalKey();

  // Fade-through between tabs: the new page fades in and settles from 98%.
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  late final _curve = CurvedAnimation(parent: _fade, curve: AppTheme.ease);

  /// Each tab's own scroll position, so tapping its icon again can go to
  /// the top.
  final _scrolls = List.generate(4, (_) => ScrollController());

  @override
  void initState() {
    super.initState();
    // Look for a new version once the opening has played.
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted && !AppShell.fromAlert) {
        unawaited(UpdateDialog.checkAtLaunch(context));
      }
    });
  }

  @override
  void dispose() {
    _fade.dispose();
    for (final c in _scrolls) {
      c.dispose();
    }
    super.dispose();
  }

  static const _destinations = [
    (icon: Icons.home_outlined, selected: Icons.home_rounded, label: 'Home'),
    (icon: Icons.explore_outlined, selected: Icons.explore, label: 'Browse'),
    (
      icon: Icons.video_library_outlined,
      selected: Icons.video_library_rounded,
      label: 'Library',
    ),
    (
      icon: Icons.settings_outlined,
      selected: Icons.settings_rounded,
      label: 'Settings',
    ),
  ];

  void _select(int i) {
    if (i == _index) {
      // Already here: back to the top.
      for (final p in _scrolls[i].positions) {
        if (p.pixels > 0) {
          p.animateTo(
            0,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
          );
        }
      }
      return;
    }
    setState(() => _index = i);
    _fade.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    // On Android the very first frame can arrive before the window has a
    // size; draw nothing until it does (grids can't lay out at 0 width).
    if (MediaQuery.sizeOf(context).isEmpty) return const SizedBox.shrink();

    final pages = [
      const HomeScreen(),
      BrowseScreen(onOpenSettings: () => _select(3)),
      const LibraryScreen(),
      const SettingsScreen(),
    ];
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final body = FadeTransition(
      opacity: _curve,
      child: ScaleTransition(
        // With "Remove animations" on, it's a plain crossfade.
        scale: still
            ? const AlwaysStoppedAnimation(1.0)
            : Tween(begin: 0.98, end: 1.0).animate(_curve),
        child: IndexedStack(
          key: _tabs,
          index: _index,
          children: [
            for (final (i, p) in pages.indexed)
              PrimaryScrollController(controller: _scrolls[i], child: p),
          ],
        ),
      ),
    );
    final wide = isWide(context);
    Opening.played = true;
    final showOpening = _opening && !still;
    if (!showOpening) Opening.finish();

    // Android Back on another tab returns to Home first; on Home it exits.
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: Stack(
        children: [
          wide ? _railLayout(body) : _phoneLayout(body),
          if (showOpening)
            Positioned.fill(
              child: OpeningOverlay(
                onDone: () => setState(() => _opening = false),
              ),
            ),
        ],
      ),
    );
  }

  Widget _railLayout(Widget body) {
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: _select,
            // A phone held sideways is too short for labels.
            labelType: MediaQuery.sizeOf(context).height < 420
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.all,
            destinations: [
              for (final d in _destinations)
                NavigationRailDestination(
                  icon: Icon(d.icon),
                  selectedIcon: Icon(d.selected),
                  label: Text(d.label),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            // The system bar sits at the side when held sideways.
            child: SafeArea(
              left: false,
              top: false,
              bottom: false,
              // The rail already stays clear of the camera cutout.
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: true,
                removeRight: true,
                child: body,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _phoneLayout(Widget body) {
    return Scaffold(
      extendBody: true, // lets pages scroll underneath the floating bar
      body: body,
      bottomNavigationBar: _FloatingNavBar(
        index: _index,
        onSelect: _select,
        items: [for (final d in _destinations) (d.icon, d.selected, d.label)],
      ),
    );
  }
}

/// Solid pill-shaped bar floating above the content. The selected tab is a
/// small surface step with its icon in the accent color.
class _FloatingNavBar extends StatelessWidget {
  const _FloatingNavBar({
    required this.index,
    required this.onSelect,
    required this.items,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final List<(IconData, IconData, String)> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 12 + bottomInset),
      child: Container(
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(32),
          border: Border.all(color: scheme.outlineVariant),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: Theme.of(context).brightness == Brightness.dark
                    ? 0.35
                    : 0.08,
              ),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            for (var i = 0; i < items.length; i++)
              Tooltip(
                message: items[i].$3,
                // Screen readers hear "Library, tab, selected".
                child: Semantics(
                  label: items[i].$3,
                  button: true,
                  selected: i == index,
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () => onSelect(i),
                    radius: 28,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: AppTheme.ease,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: i == index
                            ? scheme.surfaceContainerHighest
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Icon(
                        i == index ? items[i].$2 : items[i].$1,
                        size: 24,
                        color: i == index
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
