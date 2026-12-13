import 'package:anime_app/data/backup.dart';
import 'package:anime_app/data/profile.dart';
import 'package:anime_app/widgets/account.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const al = LinkedAccount(LinkedService.aniList, 'Alex', 'https://a/al.png');
  const mal = LinkedAccount(
    LinkedService.myAnimeList,
    'alexm',
    'https://a/m.png',
  );

  test('the name you type wins, then the linked account, then "You"', () {
    expect(profileName(typed: ' Mika ', linked: [al]), 'Mika');
    expect(profileName(typed: '', linked: [al]), 'Alex');
    expect(profileName(typed: '  ', linked: const []), 'You');
  });

  test('the picture comes from the chosen linked account', () {
    expect(profilePicture(linked: const []), isNull);
    expect(profilePicture(linked: [al, mal]), 'https://a/al.png');
    expect(
      profilePicture(linked: [al, mal], from: LinkedService.myAnimeList),
      'https://a/m.png',
    );
    // Chosen account no longer linked: fall back to one that is.
    expect(
      profilePicture(linked: [al], from: LinkedService.myAnimeList),
      'https://a/al.png',
    );
    const noPic = LinkedAccount(LinkedService.aniList, 'Alex', null);
    expect(profilePicture(linked: [noPic, mal]), 'https://a/m.png');
  });

  test('initial of the name', () {
    expect(profileInitial('mika'), 'M');
    expect(profileInitial(''), '?');
  });

  test('the profile is saved, and goes into backups', () async {
    SharedPreferences.setMockInitialValues({});
    final p = Profile.instance;
    await p.load();
    expect(p.displayName, 'You');
    p.setName('  Mika ');
    expect(p.name, 'Mika');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(Profile.nameKey), 'Mika');
    p.setPictureFrom(LinkedService.aniList);
    final saved = Backup.collect(prefs);
    expect(saved[Profile.nameKey], 'Mika');
    expect(saved[Profile.pictureKey], 'aniList');
    p.setName('');
    expect(prefs.containsKey(Profile.nameKey), isFalse);
  });

  test(
    'data from 0.1.0 (no profile saved) still loads as your profile',
    () async {
      SharedPreferences.setMockInitialValues({
        'library': '[]',
        'history': '{}',
      });
      await Profile.instance.load();
      expect(Profile.instance.name, '');
      expect(Profile.instance.displayName, 'You');
    },
  );

  testWidgets('editing the name saves it and closes cleanly', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Profile.instance.load();
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ProfileTile())),
    );
    expect(find.text('You'), findsOneWidget);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Mika');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Mika'), findsOneWidget);
    expect(find.text('M'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
