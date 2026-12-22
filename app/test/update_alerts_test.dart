import 'dart:convert';

import 'package:anime_app/app_settings.dart';
import 'package:anime_app/data/backup.dart';
import 'package:anime_app/data/update_alerts.dart';
import 'package:anime_app/data/updates.dart';
import 'package:anime_app/screens/alert_opener.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const channel = MethodChannel('animeapp/updates');

/// What Android hands over for a tapped alert.
Map<String, Object?> tapped({bool sample = true, Object? release}) => {
  'release': release ?? jsonEncode(Release.sampleJson),
  'sample': sample,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Map<String, Object?>? pending;

  setUp(() {
    calls.clear();
    pending = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'takeOpen') return null;
      final p = pending;
      pending = null;
      return p;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'the switch: on by default, saved, in backups, sent to Android',
    () async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.load();
      expect(AppSettings.updateAlerts.value, isTrue);
      UpdateAlerts.start();
      AppSettings.updateAlerts.value = false;
      AppSettings.updateAlerts.value = true;
      await pumpEventQueue();
      final sent = calls.where((c) => c.method == 'watch');
      expect(sent.map((c) => c.arguments), [true, false, true]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('updateAlerts'), isTrue);
      expect(Backup.includes('updateAlerts'), isTrue);
    },
  );

  test('reads a tapped alert; damaged data asks GitHub again', () {
    expect(UpdateOpen.fromMap(null), isNull);
    final open = UpdateOpen.fromMap(tapped(sample: false))!;
    expect(open.release!.version, Release.sample.version);
    expect(open.release!.changelog, Release.sample.changelog);
    expect(UpdateOpen.fromMap(tapped(release: '{oops'))!.release, isNull);
    expect(UpdateOpen.fromMap({'release': null})!.release, isNull);
  });

  testWidgets('a tap shows the pop-up over anything, once', (tester) async {
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tap() async {
      pending = tapped();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('open')),
        (_) {},
      );
      await settle();
    }

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: AlertOpener.navigator,
        home: const Scaffold(body: Text('Home')),
      ),
    );
    // The app was closed: the alert that started it.
    AlertOpener.start(null, update: UpdateOpen.fromMap(tapped()));
    await settle();
    expect(find.text('New version available'), findsOneWidget);
    expect(find.text("What's new"), findsOneWidget);
    final seen = calls.where((c) => c.method == 'seen').single;
    expect(seen.arguments, {'version': Release.sample.version, 'sample': true});

    // A second tap doesn't stack another pop-up or close this one.
    await tap();
    expect(find.text('New version available'), findsOneWidget);
    await tester.tap(find.text('Remind me later'));
    await settle();
    expect(find.text('New version available'), findsNothing);

    // The app was open on another page, after Remind me later.
    AlertOpener.navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('Another page')),
    );
    await settle();
    await tap();
    expect(find.text('New version available'), findsOneWidget);
    expect(find.text('Another page'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await settle();
    expect(find.text('Home'), findsOneWidget);
  });
}
