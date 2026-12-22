<p align="center">
  <img src=".github/assets/banner.png" alt="Kyomiru" width="100%">
</p>

<p align="center">
  <b>Anime and manga in one app, from the sources you choose.</b>
</p>

<p align="center">
  <img alt="Android 7.0+" src="https://img.shields.io/badge/Android-7.0%2B-3DDC84?style=flat-square&logo=android&logoColor=white">
  <img alt="Built with Flutter" src="https://img.shields.io/badge/Flutter-3.50-02569B?style=flat-square&logo=flutter&logoColor=white">
  <img alt="License: GPLv3" src="https://img.shields.io/badge/License-GPLv3-A8545B?style=flat-square">
  <img alt="Status: preview" src="https://img.shields.io/badge/Status-preview-8C8880?style=flat-square">
</p>

<p align="center">
  <a href="../../releases/latest">
    <img alt="Download the latest APK" src="https://img.shields.io/badge/Download-APK-A8545B?style=for-the-badge&logo=android&logoColor=white">
  </a>
  <img alt="Downloads" src="https://img.shields.io/github/downloads/alexpvc/kyomiru/total?style=for-the-badge&label=Downloads&labelColor=17181B&color=6B6670&logo=data:image/svg%2bxml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI+PHBhdGggZmlsbD0iI0U4RTJEQSIgZD0iTTExIDNoMnYxMC4xN2wzLjU5LTMuNThMMTggMTFsLTYgNi02LTYgMS40MS0xLjQxTDExIDEzLjE3ek01IDE5aDE0djJINXoiLz48L3N2Zz4=">
</p>

---

## About

Kyomiru is an Android app for watching anime and reading manga. It ships with no content of its own: you add the extension repositories you want, and Kyomiru finds shows, episodes and chapters through them. Your library, progress and history stay on your phone.

<p align="center">
  <img src=".github/assets/screens/home.png" alt="Home" width="30%">
  &nbsp;
  <img src=".github/assets/screens/show.png" alt="A show's page" width="30%">
  &nbsp;
  <img src=".github/assets/screens/settings.png" alt="Settings" width="30%">
</p>
<p align="center">
  <img src=".github/assets/screens/player.png" alt="The player" width="92%">
</p>

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Your own sources</h3>
      Paste a repository link and install its extensions. Aniyomi, Mangayomi, CloudStream and Sora repositories all work, with per-source settings, one-tap updates and a warning when a source stops working.
    </td>
    <td width="50%" valign="top">
      <h3>A real player</h3>
      Server and quality choice, styled subtitles, swipe for brightness and volume, double-tap to skip, skip intro, auto-play next and picture-in-picture.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Manga reader</h3>
      Page-by-page or long strip, right-to-left, zoom, and it opens where you stopped.
    </td>
    <td valign="top">
      <h3>Library</h3>
      Your own categories, continue watching, history, sorting and filters, plus alerts when a new episode of a show you're watching comes out.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Downloads</h3>
      Queue episodes for offline viewing, pause and resume, Wi-Fi only, sub or dub, and your own download folder.
    </td>
    <td valign="top">
      <h3>AniList and backup</h3>
      Log in to AniList to keep progress in sync, and save everything to one backup file to move to a new phone.
    </td>
  </tr>
</table>

## Install

1. Download the latest `.apk` from [Releases](../../releases/latest). Most phones want the one ending in **`arm64-v8a`**; pick **`armeabi-v7a`** only for an older 32-bit phone.
2. Open it on your phone. The first time, Android asks you to allow installs from your browser or file manager.
3. In Kyomiru, open **Settings › Repositories** and add the repository links you want to use.

Updates install over the old version and keep everything.

## FAQ

<details>
<summary><b>Where do I get sources?</b></summary>
<br>
Kyomiru doesn't include, host or recommend any. It works with repositories made for Aniyomi, Mangayomi, CloudStream and Sora: if you have a repository link, paste it in <b>Settings › Repositories</b> and install the extensions you want from it.
</details>

<details>
<summary><b>A show won't load, or an episode won't play.</b></summary>
<br>
That usually comes from the source, not from Kyomiru: sites change and extensions break. On the show's page, tap <b>Change</b> next to the source name to try another one, and update your extensions in <b>Settings › Repositories</b>. If every source fails the same way, please <a href="../../issues/new/choose">report a bug</a>.
</details>

<details>
<summary><b>Do I need an account?</b></summary>
<br>
No. Kyomiru works on its own. Linking AniList is optional and keeps your progress in sync with it.
</details>

<details>
<summary><b>Where is my data kept?</b></summary>
<br>
On your phone only. Kyomiru has no servers of its own and collects nothing. It talks to the sources you add, to AniList for show details (and your list, if you link it), and to AniSkip for skip-intro times. <b>Settings › Backup</b> saves everything to one file you keep.
</details>

<details>
<summary><b>How do I update?</b></summary>
<br>
Download the newer <code>.apk</code> from <a href="../../releases/latest">Releases</a> and open it. It installs over the old version and keeps your library, progress and settings.
</details>

<details>
<summary><b>Is there an iPhone or PC version?</b></summary>
<br>
Not yet. Kyomiru is Android only for now.
</details>

<details>
<summary><b>Is it free?</b></summary>
<br>
Yes. No ads, no subscriptions, and the full source code is here.
</details>

## Building from source

Kyomiru is a Flutter app in [`app/`](app). The extension engine and a few other packages are pinned in [`vendor/`](vendor); its README lists what was changed in each copy.

```sh
cd app
flutter pub get
flutter build apk --release
```

## Credits

- [DartotsuExtensionBridge](https://github.com/aayush2622/DartotsuExtensionBridge) by aayush2622: the extension engine.
- [flutter_qjs](https://github.com/aayush2622/flutter_qjs), [epubx](https://github.com/kodjodevf/epubx.dart) and [install_plugin](https://pub.dev/packages/install_plugin): pinned in [`vendor/`](vendor).
- Every other package's license is listed in the app under **Settings › About › Open-source licenses**.

## License

Kyomiru is licensed under the [GNU GPLv3](LICENSE), because it includes the DartotsuExtensionBridge engine, whose license (UPL, built on GPLv3) requires apps that use it to share their source.

## Disclaimer

Kyomiru doesn't host, store or distribute any videos or images. Everything comes from the third-party extensions you choose to install, and Kyomiru has no control over them.
