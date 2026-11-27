import 'anilist_account.dart';
import 'anime.dart';
import 'library.dart';

/// Records that you watched up to episode [n]: in your library, and on
/// AniList when sync is on for the show. Only ever moves forward, so
/// rewatching an old episode changes nothing.
void watchedUpTo(Anime a, int n, {void Function(String)? onError}) {
  final lib = Library.instance;
  final before = lib.entryFor(a)?.watched ?? a.watched;
  if (n <= before) return;
  if (lib.entryFor(a) == null) lib.add(a, LibraryStatus.watching);
  lib.setWatched(a, n);
  final entry = lib.entryFor(a)!;
  AniListAccount.instance.pushProgress(
    entry.anime,
    entry.watched,
    onError: onError,
  );
}
