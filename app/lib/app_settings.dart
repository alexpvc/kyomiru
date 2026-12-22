import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide settings, saved on the device so they survive restarts.
/// (In the browser preview they're kept in the browser's local storage.)
class AppSettings {
  AppSettings._();

  static late SharedPreferences _prefs;

  /// Accent colors offered in Settings. The first one is the default.
  static const accentChoices = <(String, Color)>[
    // Kyomiru's own color, a lighter shade of the logo's crimson so it
    // still reads on dark screens.
    ('Crimson', Color(0xFFC2646C)),
    ('Amber', Color(0xFFF2A541)),
    ('Blue', Color(0xFF5B9DFF)),
    ('Teal', Color(0xFF3CC2B0)),
    ('Green', Color(0xFF5CC57A)),
    ('Red', Color(0xFFEF5D68)),
    ('Pink', Color(0xFFEC6FA0)),
    ('Violet', Color(0xFF9D85FF)),
  ];

  /// Changing this re-themes the whole app instantly (and saves it).
  static final accent = ValueNotifier<Color>(accentChoices.first.$2);

  /// Use the phone's wallpaper color as the accent (Android 12+) instead of
  /// [accent]. Saved.
  static final useWallpaper = ValueNotifier<bool>(false);

  /// The wallpaper color the phone offers, or null where there is none
  /// (older Android, the browser preview). Filled in by the app at startup.
  static final wallpaperColor = ValueNotifier<Color?>(null);

  /// Theme: 'system', 'light', 'dark' or 'black' (pure black for OLED screens).
  static final theme = ValueNotifier<String>('dark');
  static const themeChoices = <(String, String, IconData)>[
    ('system', 'Auto', Icons.brightness_auto_outlined),
    ('light', 'Light', Icons.light_mode_outlined),
    ('dark', 'Dark', Icons.dark_mode_outlined),
    ('black', 'Black', Icons.contrast),
  ];

  /// Call once at startup, before the app is shown.
  static Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final saved = _prefs.getInt('accent');
    // Ignore colors that are no longer offered (the palette was refreshed).
    if (saved != null && accentChoices.any((c) => c.$2.toARGB32() == saved)) {
      accent.value = Color(saved);
    }
    accent.addListener(() => _prefs.setInt('accent', accent.value.toARGB32()));
    useWallpaper.value = _prefs.getBool('useWallpaper') ?? false;
    useWallpaper.addListener(
      () => _prefs.setBool('useWallpaper', useWallpaper.value),
    );
    theme.value = _prefs.getString('theme') ?? 'dark';
    theme.addListener(() => _prefs.setString('theme', theme.value));
    manga.value = _prefs.getBool('manga') ?? false;
    manga.addListener(() => _prefs.setBool('manga', manga.value));
    episodeAlerts.value = _prefs.getBool('episodeAlerts') ?? true;
    episodeAlerts.addListener(
      () => _prefs.setBool('episodeAlerts', episodeAlerts.value),
    );
    updateAlerts.value = _prefs.getBool('updateAlerts') ?? true;
    updateAlerts.addListener(
      () => _prefs.setBool('updateAlerts', updateAlerts.value),
    );
    adultSources.value = _prefs.getBool('adultSources') ?? false;
    adultSources.addListener(
      () => _prefs.setBool('adultSources', adultSources.value),
    );
  }

  /// Notify about new episodes of shows you're watching. Saved.
  static final episodeAlerts = ValueNotifier<bool>(true);

  /// Notify when a new version of Kyomiru is out. Saved.
  static final updateAlerts = ValueNotifier<bool>(true);

  /// Home, Library, Browse, Search and History show manga, not anime. Saved.
  static final manga = ValueNotifier<bool>(false);

  /// How manga is read when you didn't choose for that manga: see
  /// ReadingMode.
  static String get readingMode => _prefs.getString('readingMode') ?? 'auto';
  static set readingMode(String v) => _prefs.setString('readingMode', v);

  /// Chapter lists start with the newest. Saved.
  static bool get newestChapterFirst =>
      _prefs.getBool('newestChapterFirst') ?? false;
  static set newestChapterFirst(bool v) =>
      _prefs.setBool('newestChapterFirst', v);

  /// Behind the pages: black, gray or white.
  static String get readerBackground =>
      _prefs.getString('readerBackground') ?? 'black';
  static set readerBackground(String v) =>
      _prefs.setString('readerBackground', v);

  /// Preferred video quality: Auto, 1080p, 720p or 480p.
  static String get quality => _prefs.getString('quality') ?? 'Auto';
  static set quality(String value) => _prefs.setString('quality', value);

  /// Allow sources marked 18+ in Browse and in searches. Saved.
  static final adultSources = ValueNotifier<bool>(false);

  /// Quality to download: Best, 1080p, 720p or 480p.
  static String get downloadQuality =>
      _prefs.getString('downloadQuality') ?? '720p';
  static set downloadQuality(String v) =>
      _prefs.setString('downloadQuality', v);

  /// Servers to prefer for downloads: Any, Sub or Dub.
  static String get downloadAudio => _prefs.getString('downloadAudio') ?? 'Any';
  static set downloadAudio(String v) => _prefs.setString('downloadAudio', v);

  /// The hint about swiping episodes has been read.
  static bool get swipeHintSeen => _prefs.getBool('swipeHintSeen') ?? false;
  static set swipeHintSeen(bool v) => _prefs.setBool('swipeHintSeen', v);

  /// Library filters.
  static bool get onlyDownloaded => _prefs.getBool('onlyDownloaded') ?? false;
  static set onlyDownloaded(bool v) => _prefs.setBool('onlyDownloaded', v);
  static bool get onlyUnwatched => _prefs.getBool('onlyUnwatched') ?? false;
  static set onlyUnwatched(bool v) => _prefs.setBool('onlyUnwatched', v);

  /// How the library is sorted: 'recent', 'title', 'score' or 'left'.
  static String get librarySort => _prefs.getString('librarySort') ?? 'recent';
  static set librarySort(String v) => _prefs.setString('librarySort', v);

  /// Browse's language filter, per kind. Null shows every language.
  static String? browseLanguage({required bool manga}) =>
      _prefs.getString(manga ? 'browse_manga_lang' : 'browse_lang');
  static void setBrowseLanguage(String? lang, {required bool manga}) {
    final key = manga ? 'browse_manga_lang' : 'browse_lang';
    lang == null ? _prefs.remove(key) : _prefs.setString(key, lang);
  }

  /// Recent searches, newest first, per kind.
  static List<String> recentSearches({required bool manga}) =>
      _prefs.getStringList(
        manga ? 'recent_manga_searches' : 'recent_searches',
      ) ??
      const [];

  /// Puts [text] first; keeps 8. An empty list clears them.
  static void rememberSearch(String text, {required bool manga}) {
    final t = text.trim();
    if (t.length < 2) return;
    final list = [
      t,
      for (final r in recentSearches(manga: manga))
        if (r.toLowerCase() != t.toLowerCase()) r,
    ].take(8).toList();
    _prefs.setStringList(
      manga ? 'recent_manga_searches' : 'recent_searches',
      list,
    );
  }

  static void forgetSearches({required bool manga}) =>
      _prefs.remove(manga ? 'recent_manga_searches' : 'recent_searches');

  /// Library categories the user created (besides the fixed tabs).
  static List<String> get categories =>
      _prefs.getStringList('categories') ?? const [];
  static set categories(List<String> value) =>
      _prefs.setStringList('categories', value);
}

/// Grid used for cover posters: 3 per row on phones, more on wider screens.
const coverGridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 130,
  childAspectRatio: 0.52,
  crossAxisSpacing: 10,
  mainAxisSpacing: 14,
);
