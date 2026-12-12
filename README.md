<p align="center">
  <img src=".github/assets/banner.png" alt="Kyomiru" width="100%">
</p>

<p align="center"><b>Anime and manga in one app, from the sources you choose.</b></p>

## What it is

Kyomiru is an Android app for watching anime and reading manga. It doesn't come with any content of its own: you add the extension repositories you want, and the app finds shows and chapters through them.

- **Your own sources:** paste a repository link and install its extensions. Aniyomi, Mangayomi, CloudStream and Sora repositories all work.
- **Watch:** a full player with quality and server choice, subtitles, phone gestures, skip intro, auto-play next and picture-in-picture.
- **Read:** a manga reader with page and long-strip modes.
- **Library:** your own categories, continue watching, history, downloads for offline viewing, and new-episode alerts.
- **AniList:** log in to keep your progress in sync.
- **Backup:** save everything to one file and restore it on a new phone.

## Install

Download the latest `.apk` from [Releases](../../releases) and open it on your phone. Android will ask you to allow installing apps from your browser or file manager the first time.

## Building

Flutter app in [`app/`](app). The extension engine and other pinned packages are in [`vendor/`](vendor) (see its README for what was changed).

## Credits

- [DartotsuExtensionBridge](https://github.com/aayush2622/DartotsuExtensionBridge) by aayush2622: the extension engine.
- [flutter_qjs](https://github.com/aayush2622/flutter_qjs), [epubx](https://github.com/kodjodevf/epubx.dart) and [install_plugin](https://pub.dev/packages/install_plugin): pinned in [`vendor/`](vendor).
- [Unbounded](https://github.com/googlefonts/unbounded) by the Unbounded Project Authors: the name font.
- Every other package's license is listed in the app under Settings › About › Open-source licenses.

## License

GPLv3, because Kyomiru includes the [DartotsuExtensionBridge](https://github.com/aayush2622/DartotsuExtensionBridge) engine, whose license (UPL, based on GPLv3) requires apps built on it to share their source. See [LICENSE](LICENSE). The name font, Unbounded, is under the SIL Open Font License ([app/assets/fonts/unbounded_license.txt](app/assets/fonts/unbounded_license.txt)).

Kyomiru doesn't host, store or distribute any videos or images. Everything comes from the extensions you choose to install.
