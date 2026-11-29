import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'anilist.dart';
import 'anime.dart';
import 'episode_alerts.dart';

/// The logged-in AniList user, as shown in the app.
class AniListUser {
  const AniListUser({required this.id, required this.name, this.avatarUrl});

  final int id;
  final String name;
  final String? avatarUrl;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'avatarUrl': avatarUrl,
  };

  static AniListUser fromJson(Map<String, dynamic> j) => AniListUser(
    id: j['id'] as int,
    name: j['name'] as String,
    avatarUrl: j['avatarUrl'] as String?,
  );
}

/// Your AniList login (phone only).
///
/// Logging in opens AniList's own page in a browser tab; your password only
/// ever goes to AniList. AniList then sends a login token back to the app
/// through animeapp://auth. The token is kept in Android's encrypted storage
/// and lasts about a year.
///
/// The in-app library and its categories never go to AniList. Only episode
/// progress does, and only while "Sync progress" is on in Settings.
class AniListAccount extends ChangeNotifier {
  AniListAccount._();
  static final instance = AniListAccount._();

  /// This app's ID on AniList (anilist.co/settings/developer). Not a secret.
  static const clientId = '58397';
  static const callbackScheme = 'animeapp';

  /// Login only runs on the phone; the browser preview is for the design.
  static bool get supported => !kIsWeb;

  final _vault = const FlutterSecureStorage();
  static const _tokenKey = 'anilist_token';
  static const _expiresKey = 'anilist_expires';
  static const _userKey = 'anilist_user';
  static const _syncKey = 'anilist_sync_progress';

  String? _token;
  AniListUser? _user;
  late SharedPreferences _prefs;

  AniListUser? get user => _user;
  bool get loggedIn => _token != null && _user != null;

  /// Bumped when your AniList lists change, so Home reloads them.
  final listsRevision = ValueNotifier<int>(0);

  /// Default for every show: send episode progress to AniList when you mark
  /// episodes in the app. Each show can override it ([syncFor]).
  final syncProgress = ValueNotifier<bool>(true);

  static const _overridesKey = 'anilist_sync_per_show';

  /// Shows whose sync differs from the default: AniList id -> on/off.
  final _overrides = <int, bool>{};

  /// Whether this show's progress goes to AniList.
  bool syncFor(int? aniListId) =>
      aniListId != null && (_overrides[aniListId] ?? syncProgress.value);

  /// Turns sync on or off for one show. Matching the default removes the
  /// override, so the show follows later changes to the default again.
  void setSyncFor(int aniListId, bool on) {
    if (on == syncProgress.value) {
      _overrides.remove(aniListId);
    } else {
      _overrides[aniListId] = on;
    }
    _prefs.setString(
      _overridesKey,
      jsonEncode({for (final e in _overrides.entries) '${e.key}': e.value}),
    );
    notifyListeners();
  }

  /// Reads the saved login at startup. Never throws.
  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    syncProgress.value = _prefs.getBool(_syncKey) ?? true;
    syncProgress.addListener(
      () => _prefs.setBool(_syncKey, syncProgress.value),
    );
    try {
      final saved = jsonDecode(_prefs.getString(_overridesKey) ?? '{}') as Map;
      for (final e in saved.entries) {
        final id = int.tryParse('${e.key}');
        if (id != null && e.value is bool) _overrides[id] = e.value as bool;
      }
    } catch (_) {}
    if (!supported) return;
    try {
      final token = await _vault.read(key: _tokenKey);
      final expires = int.tryParse(await _vault.read(key: _expiresKey) ?? '');
      final user = await _vault.read(key: _userKey);
      if (token == null || user == null) return;
      if (expires != null && DateTime.now().millisecondsSinceEpoch > expires) {
        await _forget();
        return;
      }
      _token = token;
      _user = AniListUser.fromJson(jsonDecode(user) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('AniList: could not read the saved login ($e)');
    }
  }

  /// Opens AniList's login page and waits for you to approve. Returns the
  /// user on success. Throws a readable message on failure; returns null
  /// when you close the page without approving.
  Future<AniListUser?> login() async {
    if (!supported) throw Exception('Log in on the phone');
    final String result;
    try {
      result = await FlutterWebAuth2.authenticate(
        url:
            'https://anilist.co/api/v2/oauth/authorize'
            '?client_id=$clientId&response_type=token',
        callbackUrlScheme: callbackScheme,
      );
    } on Exception catch (e) {
      // Closing the page counts as "not now", not as an error.
      if ('$e'.contains('CANCELED')) return null;
      rethrow;
    }

    // animeapp://auth#access_token=...&token_type=Bearer&expires_in=...
    final params = Uri.splitQueryString(Uri.parse(result).fragment);
    final token = params['access_token'];
    if (token == null || token.isEmpty) {
      throw Exception('AniList didn\'t send a login back. Try again.');
    }
    final seconds = int.tryParse(params['expires_in'] ?? '') ?? 31536000;

    final data = await AniList.graphql(
      'query { Viewer { id name avatar { large } } }',
      token: token,
    );
    final v = data['Viewer'] as Map<String, dynamic>;
    final user = AniListUser(
      id: v['id'] as int,
      name: v['name'] as String,
      avatarUrl: (v['avatar'] as Map?)?['large'] as String?,
    );

    final expires = DateTime.now()
        .add(Duration(seconds: seconds))
        .millisecondsSinceEpoch;
    await _vault.write(key: _tokenKey, value: token);
    await _vault.write(key: _expiresKey, value: '$expires');
    await _vault.write(key: _userKey, value: jsonEncode(user.toJson()));
    _token = token;
    _user = user;
    notifyListeners();
    listsRevision.value++;
    return user;
  }

  /// Forgets the login on this phone. (To revoke it on AniList's side too:
  /// anilist.co → Settings → Apps.)
  Future<void> logout() async {
    await _forget();
    notifyListeners();
    listsRevision.value++;
  }

  Future<void> _forget() async {
    _token = null;
    _user = null;
    try {
      await _vault.delete(key: _tokenKey);
      await _vault.delete(key: _expiresKey);
      await _vault.delete(key: _userKey);
    } catch (_) {}
  }

  /// Runs a request as you; logs out if AniList no longer accepts the login.
  Future<Map<String, dynamic>> _asUser(
    String query, [
    Map<String, dynamic> variables = const {},
  ]) async {
    final token = _token;
    if (token == null) throw const AniListAuthError();
    try {
      return await AniList.graphql(query, variables: variables, token: token);
    } on AniListAuthError {
      await logout();
      rethrow;
    }
  }

  /// What you're watching (or reading) on AniList, repeats included, most
  /// recently updated first, each with your progress as its watched count.
  Future<List<Anime>> watching({bool manga = false}) async {
    final user = _user;
    if (user == null) return const [];
    final data = await _asUser(
      'query (\$user: Int) { MediaListCollection(userId: \$user, '
      'type: ${manga ? 'MANGA' : 'ANIME'}, status_in: [CURRENT, REPEATING], sort: UPDATED_TIME_DESC) '
      '{ lists { entries { progress updatedAt media { ${AniList.fields} } } } } }',
      {'user': user.id},
    );
    final lists = (data['MediaListCollection']?['lists'] as List?) ?? const [];
    final entries =
        <Map<String, dynamic>>[
          for (final l in lists)
            ...((l as Map)['entries'] as List).cast<Map<String, dynamic>>(),
        ]..sort(
          (a, b) => ((b['updatedAt'] as int?) ?? 0).compareTo(
            (a['updatedAt'] as int?) ?? 0,
          ),
        );
    final seen = <int>{};
    final list = [
      for (final e in entries)
        if (seen.add((e['media'] as Map)['id'] as int))
          AniList.toAnime((e['media'] as Map).cast<String, dynamic>())
              .withWatched((e['progress'] as int?) ?? 0),
    ];
    if (!manga) EpisodeAlerts.fromAniList(list);
    return list;
  }

  final _pending = <int, Timer>{};

  /// Sends your progress for a show to AniList, if you're logged in and sync
  /// is on for it. Quick taps on several episodes send one update, a second
  /// after the last one.
  ///
  /// It reads AniList's own entry first and only ever moves it forward (see
  /// [aniListUpdate]), so the app can't wipe progress made elsewhere.
  ///
  /// With a longer [delay] there's time to take it back with [cancelPush].
  void pushProgress(
    Anime a,
    int watched, {
    void Function(String)? onError,
    Duration delay = const Duration(seconds: 1),
  }) {
    final id = a.id;
    if (id == null) return;
    // Always drop an update still waiting: it's out of date now.
    _pending.remove(id)?.cancel();
    if (!loggedIn || !syncFor(id)) return;
    final token = _token;
    _pending[id] = Timer(delay, () async {
      _pending.remove(id);
      // Logged out, switched account or turned sync off while waiting.
      if (_token != token || !syncFor(id)) return;
      try {
        final data = await _asUser(
          r'query ($id: Int) { Media(id: $id) '
          r'{ mediaListEntry { status progress } } }',
          {'id': id},
        );
        final media = data['Media'];
        if (media is! Map) throw Exception('AniList sent an unexpected answer');
        final entry = media['mediaListEntry'] as Map?;
        final change = aniListUpdate(
          status: entry?['status'] as String?,
          progress: (entry?['progress'] as int?) ?? 0,
          watched: watched,
          finished: a.episodes > 0 && watched >= a.episodes && !a.airing,
        );
        if (change == null || _token != token) return;
        await _asUser(
          r'mutation ($id: Int, $progress: Int, $status: MediaListStatus) '
          r'{ SaveMediaListEntry(mediaId: $id, progress: $progress, '
          r'status: $status) { id } }',
          {'id': id, 'progress': change.progress, 'status': change.status},
        );
        listsRevision.value++;
      } catch (e) {
        debugPrint('AniList: progress not saved ($e)');
        onError?.call('Couldn\'t update AniList: $e');
      }
    });
  }

  /// Drops an update that hasn't been sent yet.
  void cancelPush(Anime a) => _pending.remove(a.id)?.cancel();
}

/// What to save on AniList after watching up to [watched] in the app, given
/// the entry already there ([status] is null when there is none). Null means
/// leave AniList alone.
///
/// Never lowers progress, never touches a Completed entry, and keeps a
/// rewatch as a rewatch.
({int progress, String status})? aniListUpdate({
  required String? status,
  required int progress,
  required int watched,
  required bool finished,
}) {
  if (watched <= progress || status == 'COMPLETED') return null;
  if (finished) return (progress: watched, status: 'COMPLETED');
  return (
    progress: watched,
    status: status == 'REPEATING' ? 'REPEATING' : 'CURRENT',
  );
}
