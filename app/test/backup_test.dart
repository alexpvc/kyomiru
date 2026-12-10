import 'dart:convert';

import 'package:anime_app/data/backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'a backup brings back the app\'s data and leaves the rest alone',
    () async {
      SharedPreferences.setMockInitialValues({
        'library': jsonEncode([{}, {}, {}]),
        'history': jsonEncode([{}, {}]),
        'manga': true,
        'accent': 0xFF5B9DFF,
        'subtitle_scale': 1.25,
        'categories': ['Favs', 'Later'],
        'server:sora:1': ['720p', 'HD-1'],
        'downloads': '[{"file":"/x"}]',
        'someEngineKey': 'keep me',
      });
      final p = await SharedPreferences.getInstance();
      final text = Backup.make(
        prefs: Backup.collect(p),
        repos: ['https://a/index.json', 'https://a/index.json', 'https://b'],
        sources: const [BackupSource('sora:manga:7', 'Some Source')],
        now: DateTime.utc(2026, 12, 10, 9),
      );
      expect(text, isNot(contains('/x')), reason: 'downloads stay out');
      expect(text, isNot(contains('keep me')));

      // Things change after the backup...
      await p.setBool('manga', false);
      await p.setString('library', '[]');
      await p.setString('reading_pages', '{"a":1}');
      await p.setString('downloads', 'mine');

      final b = Backup.read(text);
      expect(b.repos, ['https://a/index.json', 'https://b']);
      expect(b.sources.single.name, 'Some Source');
      expect(b.made!.toUtc(), DateTime.utc(2026, 12, 10, 9));
      expect(b.summary, '3 in library · 2 in history · 2 repos · 1 extension');

      await Backup.apply(p, b);
      expect(p.getBool('manga'), true);
      expect(jsonDecode(p.getString('library')!), hasLength(3));
      expect(p.getInt('accent'), 0xFF5B9DFF);
      expect(p.getDouble('subtitle_scale'), 1.25);
      expect(p.getStringList('categories'), ['Favs', 'Later']);
      expect(p.getStringList('server:sora:1'), ['720p', 'HD-1']);
      expect(p.getString('reading_pages'), isNull, reason: 'not in the backup');
      expect(p.getString('downloads'), 'mine');
      expect(p.getString('someEngineKey'), 'keep me');
    },
  );

  test('other files are refused with a clear reason', () {
    expect(() => Backup.read('hello'), throwsA(isA<BackupError>()));
    expect(() => Backup.read('{"a":1}'), throwsA(isA<BackupError>()));
    expect(
      () => Backup.read('{"format":"animeapp-backup","version":99}'),
      throwsA(
        isA<BackupError>().having(
          (e) => e.message,
          'message',
          contains('newer'),
        ),
      ),
    );
  });

  test('unknown keys and wrong types in a file are skipped', () {
    final b = Backup.read(
      jsonEncode({
        'format': 'animeapp-backup',
        'version': 1,
        'saved': {
          'library': {'type': 'string', 'value': '[]'},
          'evil': {'type': 'string', 'value': 'x'},
          'manga': {'type': 'bool', 'value': 'yes'},
        },
      }),
    );
    expect(b.prefs.keys, ['library']);
    expect(b.repos, isEmpty);
  });

  test('file name has the date', () {
    expect(
      Backup.fileName(DateTime(2026, 3, 5)),
      'animeapp-backup-2026-03-05.json',
    );
  });
}
