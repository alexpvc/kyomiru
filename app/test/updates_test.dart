import 'dart:convert';

import 'package:anime_app/data/updates.dart';
import 'package:anime_app/widgets/update_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A trimmed copy of what api.github.com/repos/…/releases/latest sends.
Map<String, dynamic> githubRelease({
  String tag = 'v0.2.0',
  bool draft = false,
  bool prerelease = false,
  String? body,
}) => {
  'url': 'https://api.github.com/repos/alexpvc/kyomiru/releases/1',
  'html_url': 'https://github.com/alexpvc/kyomiru/releases/tag/$tag',
  'tag_name': tag,
  'name': 'Kyomiru ${tag.substring(1)}',
  'draft': draft,
  'prerelease': prerelease,
  'created_at': '2026-12-12T17:40:00Z',
  'published_at': '2026-12-12T18:00:00Z',
  'assets': [
    for (final (abi, size) in [
      ('arm64-v8a', 31457280),
      ('armeabi-v7a', 28311552),
    ])
      {
        'name': 'Kyomiru-$tag-$abi.apk',
        'content_type': 'application/vnd.android.package-archive',
        'size': size,
        'browser_download_url':
            'https://github.com/alexpvc/kyomiru/releases/download/$tag/Kyomiru-$tag-$abi.apk',
      },
    {
      'name': 'SHA256SUMS',
      'size': 180,
      'browser_download_url':
          'https://github.com/alexpvc/kyomiru/releases/download/$tag/SHA256SUMS',
    },
  ],
  'body':
      body ??
      '## Kyomiru ${tag.substring(1)}\n\n'
          "### 🌟 What's new\n"
          '- In-app updates ([339dd55](https://github.com/alexpvc/kyomiru/commit/339dd55))\n'
          '- **Stats** in Settings\n\n'
          '### 📥 Which file do I download?\n'
          '| File | For |\n|---|---|\n'
          '| **Kyomiru-$tag-arm64-v8a.apk** | Almost every phone |\n',
};

MockClient answering(int status, Object body, {List<Uri>? asked}) =>
    MockClient((request) async {
      asked?.add(request.url);
      return http.Response(
        body is String ? body : jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('versions', () {
    test('compares numbers, not text', () {
      expect(Updates.isNewer('v0.2.0', '0.1.0'), isTrue);
      expect(Updates.isNewer('0.1.10', '0.1.9'), isTrue);
      expect(Updates.isNewer('1.0', '0.9.9'), isTrue);
      expect(Updates.isNewer('0.1.0', '0.1.0'), isFalse);
      expect(Updates.isNewer('0.1', '0.1.0'), isFalse);
      expect(Updates.isNewer('0.0.9', '0.1.0'), isFalse);
    });

    test('test builds and odd tags never count as newer', () {
      expect(Updates.isNewer('v0.2.0-test.4', '0.1.0'), isFalse);
      expect(Updates.isNewer('latest', '0.1.0'), isFalse);
    });

    test('reads the phone type from the Dart version line', () {
      expect(
        Updates.abiFromPlatform('3.14.0 (stable) on "android_arm64"'),
        'arm64-v8a',
      );
      expect(Updates.abiFromPlatform('… on "android_arm"'), 'armeabi-v7a');
      expect(Updates.abiFromPlatform('… on "windows_x64"'), isNull);
    });
  });

  group('release', () {
    test('reads a GitHub answer', () {
      final r = Release.fromJson(githubRelease())!;
      expect(r.version, '0.2.0');
      expect(r.published!.toUtc(), DateTime.utc(2026, 12, 12, 18));
      expect(r.assets, hasLength(3));
    });

    test('drafts, pre-releases and test tags are ignored', () {
      expect(Release.fromJson(githubRelease(draft: true)), isNull);
      expect(Release.fromJson(githubRelease(prerelease: true)), isNull);
      expect(Release.fromJson(githubRelease(tag: 'v0.2.0-test.7')), isNull);
    });

    test('picks the APK for the phone', () {
      final r = Release.fromJson(githubRelease())!;
      expect(r.apkFor('arm64-v8a')!.name, 'Kyomiru-v0.2.0-arm64-v8a.apk');
      expect(r.apkFor('arm64-v8a')!.size, 31457280);
      expect(r.apkFor('armeabi-v7a')!.name, 'Kyomiru-v0.2.0-armeabi-v7a.apk');
      expect(r.apkFor('x86_64'), isNull);
    });

    test('a lone APK fits every phone', () {
      final r = Release.fromJson({
        ...githubRelease(),
        'assets': [
          {
            'name': 'Kyomiru-v0.2.0.apk',
            'size': 10,
            'browser_download_url': 'https://example.invalid/a.apk',
          },
        ],
      })!;
      expect(r.apkFor('x86_64')!.name, 'Kyomiru-v0.2.0.apk');
    });

    test('changelog drops the title and the download table', () {
      final notes = Release.fromJson(githubRelease())!.changelog;
      expect(notes, startsWith("### 🌟 What's new"));
      expect(notes, contains('**Stats** in Settings'));
      expect(notes, isNot(contains('Which file')));
      expect(notes, isNot(contains('arm64-v8a.apk')));
    });

    test('download badges on top don\'t keep the title', () {
      final notes = Release.fromJson(
        githubRelease(
          body: '![This release](https://img/x)\n\n## Kyomiru 0.2.0\n\n- New',
        ),
      )!.changelog;
      expect(notes, isNot(contains('## Kyomiru')));
      expect(notes, contains('- New'));
    });
  });

  group('check', () {
    test('finds a newer release', () async {
      final asked = <Uri>[];
      final result = await Updates.check(
        client: answering(200, githubRelease(), asked: asked),
        current: '0.1.0',
      );
      expect(result, isA<UpdateAvailable>());
      expect((result as UpdateAvailable).release.version, '0.2.0');
      expect(asked.single, Updates.latestUrl);
    });

    test('same version is up to date', () async {
      final result = await Updates.check(
        client: answering(200, githubRelease(tag: 'v0.1.0')),
        current: '0.1.0',
      );
      expect(result, isA<UpToDate>());
    });

    test('a private repo answers 404: the check fails quietly', () async {
      final result = await Updates.check(
        client: answering(404, {'message': 'Not Found'}),
        current: '0.1.0',
      );
      expect(result, isA<UpdateFailed>());
    });

    test('bad answers and no connection fail, never throw', () async {
      expect(
        await Updates.check(client: answering(200, 'oops'), current: '0.1.0'),
        isA<UpdateFailed>(),
      );
      final offline = MockClient((_) async => throw http.ClientException('x'));
      expect(
        await Updates.check(client: offline, current: '0.1.0'),
        isA<UpdateFailed>(),
      );
    });

    test('waits 12 hours after an answered check', () async {
      expect(await Updates.due(), isTrue);
      await Updates.check(client: answering(404, {}), current: '0.1.0');
      final now = DateTime.now();
      expect(await Updates.due(now: now), isFalse);
      expect(
        await Updates.due(now: now.add(const Duration(hours: 11))),
        isFalse,
      );
      expect(
        await Updates.due(now: now.add(const Duration(hours: 12, minutes: 1))),
        isTrue,
      );
    });

    test('no connection: the next launch tries again', () async {
      final offline = MockClient((_) async => throw http.ClientException('x'));
      await Updates.check(client: offline, current: '0.1.0');
      expect(await Updates.due(), isTrue);
    });
  });

  group('pop-up', () {
    Future<void> open(WidgetTester tester, Release release) async {
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => UpdateDialog.show(context, release),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('shows the version, date and changelog', (tester) async {
      await open(tester, Release.fromJson(githubRelease())!);
      expect(find.text('New version available'), findsOneWidget);
      expect(find.textContaining('Version 0.2.0'), findsOneWidget);
      expect(find.textContaining('12 Dec 2026'), findsOneWidget);
      expect(find.text("What's new"), findsOneWidget);
      expect(find.textContaining('In-app updates'), findsOneWidget);
      // The commit link is left out.
      expect(find.textContaining('339dd55'), findsNothing);
      expect(find.textContaining('Which file'), findsNothing);
      expect(find.text('Remind me later'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
    });

    testWidgets('Remind me later and X both close it', (tester) async {
      final release = Release.fromJson(githubRelease())!;
      await open(tester, release);
      await tester.tap(find.text('Remind me later'));
      await tester.pumpAndSettle();
      expect(find.text('New version available'), findsNothing);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('New version available'), findsNothing);
    });

    testWidgets('long notes scroll inside the pop-up', (tester) async {
      final long = [for (var i = 0; i < 80; i++) '- Change number $i'];
      await open(
        tester,
        Release.fromJson(githubRelease(body: long.join('\n')))!,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Update'), findsOneWidget);
      expect(find.byType(Scrollbar), findsOneWidget);
    });
  });

  test('sizes and dates read plainly', () {
    expect(formatSize(31457280), '30 MB');
    expect(formatSize(870400), '850 KB');
    expect(formatDate(DateTime(2026, 1, 5)), '5 Jan 2026');
  });
}
