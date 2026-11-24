# Kyomiru (app)

The Flutter app for Android. See the README one folder up for what Kyomiru is.
Anime info comes from AniList; episodes and video come from extension repos
the user adds (Aniyomi, Mangayomi, CloudStream or Sora).

## Run it

Always load the environment first, so every tool stays on D:.

```powershell
. D:\AnimeApp\env.ps1
cd D:\AnimeApp\app
flutter run -d <phone id>        # on the phone (see: flutter devices)
flutter run -d web-server --web-hostname localhost --web-port 8080   # browser preview
flutter test                     # logic tests
```

Extensions only run on the phone; the browser preview shows everything else.

## Layout

| Folder | What's there |
|---|---|
| `lib/data/` | `anime.dart` (the show model), `anilist.dart` (AniList API), `library.dart` (your saved library) |
| `lib/engine/` | The extension engine wrapper: real on the phone, a stand-in in the browser |
| `lib/screens/` | Home, Browse, Library, Settings, detail page, search |
| `lib/widgets/` | Cover cards, episode strip, cached images, motion helpers, loading shapes |
| `lib/theme.dart` | Colors, type and component styles |
| `test/` | Logic tests (no phone needed) |
| `../vendor/` | Our pinned copies of the engine and its helpers (see `vendor/README.md`) |
| `../docs/` | Decisions (`app-decisions.md`) and the roadmap |
