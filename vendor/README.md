# Vendored code (our own pinned copies)

The app builds from these folders, not from the internet, so upstream changes
or deletions can't break it. Update one only on purpose, then rebuild and test.

| Folder | Upstream | Pinned at |
|---|---|---|
| `DartotsuExtensionBridge/` | github.com/aayush2622/DartotsuExtensionBridge | `32ebcba` (2026-11-25) |
| `flutter_qjs/` | github.com/aayush2622/flutter_qjs, branch `dartotsu-ios-exedir-fix` | `6f7e8de` (2026-10-18) |
| `epubx/` | github.com/kodjodevf/epubx.dart, branch `dev` | `c8203a4` (2025-05-27) |

| `install_plugin/` | pub.dev `install_plugin` 2.1.0 | copied 2026-11-28 |

## Our changes to these copies

Keep this list current; re-apply it when updating a copy.

- `install_plugin/android/build.gradle`: added `namespace`, `compileSdk` 28 → 36,
  `minSdk` 21, Java/Kotlin target 17, removed its 2022 Gradle/Kotlin plugin pins.
  `android/src/main/AndroidManifest.xml`: removed the old `package=` attribute.
  (The original no longer builds with current Android tools.)
- `DartotsuExtensionBridge/hook/build.dart` and `flutter_qjs/hook/build.dart`:
  skip building for Windows. The app ships to Android only; Windows builds
  happen just for `flutter test` on the PC and would need Visual Studio's
  compiler on C:. Marked with "AnimeApp change" comments.

- `DartotsuExtensionBridge/lib/Network/MClient.dart` (`_dnsAwareConnect`): use
  a `SecureSocket` for direct https connections. Upstream returned a plain
  socket, so the engine's fallback client failed every https request with
  "Invalid request method". Found while testing on the phone (2026-11-28).
  The app also passes its own `BridgeNetwork` (`lib/engine/app_network.dart`),
  which is the normal path and doesn't use this fallback.

## runtime-plugins/

Backups of the Android runtime plugins the engine downloads on first use to run
Aniyomi and CloudStream extensions (Mangayomi and Sora need none). Taken
2026-11-28 from the upstream `latest` release; sizes match `plugins.json`.

| File | Version | Size | SHA-256 (first 16) |
|---|---|---|---|
| `aniyomiAndroid-plugin.apk` | 2.0.29 (code 31) | 11,839,915 | AC34CFE8E015D7C9 |
| `cloudStreamAndroid-plugin.apk` | see plugins.json | 12,866,639 | 4211C81DDCDC156B |
| `plugins.json` | upstream index snapshot | 9,775 | CC13656E8E8ECC21 |

The app carries its own copies of the two APKs in `app/assets/runtimes/` and
puts them in place itself (`lib/engine/runtimes.dart`), with the engine's
auto-update off. When updating one, also raise its version there.

Older plan (no longer needed): host these on the app's own GitHub (with the G4 self-update setup) and point
the engine there with `DownloadablePlugin.setIndexUrl(...)`, so nothing depends on
the upstream author's server.

## License

The bridge is GPL-3.0 based (Unabandon Public License). Fine for personal use;
if the app is ever distributed, its source must be published under GPL too.
