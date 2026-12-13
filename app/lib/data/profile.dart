import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'anilist_account.dart';

/// A tracker you can link to your profile. Only AniList works so far;
/// MyAnimeList and Simkl come with E6.
enum LinkedService {
  aniList('AniList'),
  myAnimeList('MyAnimeList'),
  simkl('Simkl');

  const LinkedService(this.label);
  final String label;
}

/// Your profile on this phone: a name, and the picture of a linked account.
///
/// There is one profile. Your library, history and progress belong to it
/// (they were saved before profiles existed and stay where they are).
/// Linking AniList, MyAnimeList or Simkl is optional.
class Profile extends ChangeNotifier {
  Profile._();
  static final instance = Profile._();

  static const nameKey = 'profile_name';
  static const pictureKey = 'profile_picture';

  SharedPreferences? _prefs;
  String _name = '';
  String? _pictureFrom;

  /// Call once at startup, after the AniList login is read. Never throws.
  Future<void> load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    _name = p.getString(nameKey) ?? '';
    _pictureFrom = p.getString(pictureKey);
    if (!_listening) AniListAccount.instance.addListener(notifyListeners);
    _listening = true;
  }

  bool _listening = false;

  /// The name you typed; empty when you haven't.
  String get name => _name;

  void setName(String value) {
    _name = value.trim();
    if (_name.isEmpty) {
      _prefs?.remove(nameKey);
    } else {
      _prefs?.setString(nameKey, _name);
    }
    notifyListeners();
  }

  /// The accounts linked right now, with their name and picture.
  List<LinkedAccount> get linked {
    final al = AniListAccount.instance.user;
    return [
      if (al != null)
        LinkedAccount(LinkedService.aniList, al.name, al.avatarUrl),
    ];
  }

  /// Which linked account's picture to show, when more than one is linked.
  LinkedService? get pictureFrom =>
      LinkedService.values.where((s) => s.name == _pictureFrom).firstOrNull;

  void setPictureFrom(LinkedService service) {
    _pictureFrom = service.name;
    _prefs?.setString(pictureKey, service.name);
    notifyListeners();
  }

  String get displayName => profileName(typed: _name, linked: linked);

  String? get pictureUrl => profilePicture(linked: linked, from: pictureFrom);
}

/// One linked account as the profile sees it.
class LinkedAccount {
  const LinkedAccount(this.service, this.name, this.pictureUrl);

  final LinkedService service;
  final String name;
  final String? pictureUrl;
}

/// The name to show: what you typed, else the first linked account's name,
/// else "You".
String profileName({
  required String typed,
  required List<LinkedAccount> linked,
}) {
  final t = typed.trim();
  if (t.isNotEmpty) return t;
  return linked.firstOrNull?.name ?? 'You';
}

/// The picture to show: the chosen linked account's, else the first linked
/// account that has one. Null shows your initial instead.
String? profilePicture({
  required List<LinkedAccount> linked,
  LinkedService? from,
}) {
  final chosen = linked.where((a) => a.service == from).firstOrNull;
  return chosen?.pictureUrl ??
      linked.where((a) => a.pictureUrl != null).firstOrNull?.pictureUrl;
}

/// First letter of the name, for the plain avatar.
String profileInitial(String name) {
  final t = name.trim();
  return t.isEmpty ? '?' : t.characters.first.toUpperCase();
}
