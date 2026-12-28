import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/services/app_update.dart';
import 'package:rail_pulse/widgets/update_prompt.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
  });
  const channel = MethodChannel('rail_mate/update');
  const api = 'https://rail-mate.example/api/rail';
  final h1 = 'a' * 64, h2 = 'b' * 64;
  Map<String, dynamic> site(String v) => {
        'version': v,
        'apk': '/download/rail-mate.apk?v=$v', 'sha256': h1, 'size': 27000000,
        'apkOld': '/download/rail-mate-older-phones.apk?v=$v', 'sha256Old': h2, 'sizeOld': 25000000,
      };
  AppUpdater updater(Object answer, {String current = '1.0.8', bool supported = true, List<Uri>? asked}) => AppUpdater(
        api: api,
        current: current,
        supported: supported,
        client: MockClient((r) async {
          asked?.add(r.url);
          return answer is int ? http.Response('', answer) : http.Response(jsonEncode(answer), 200);
        }),
      );

  // What the phone side answered, and what it was asked.
  final calls = <MethodCall>[];
  var is64 = true, canInstall = true;
  String? downloadError;
  setUp(() {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    calls.clear();
    is64 = true;
    canInstall = true;
    downloadError = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'is64':
          return is64;
        case 'canInstall':
          return canInstall;
        case 'download':
          if (downloadError != null) throw PlatformException(code: downloadError!);
          return '/cache/updates/rail-mate-update.apk';
      }
      return null;
    });
  });

  test('the app\'s version is the one in pubspec.yaml', () {
    final m = RegExp(r'^version:\s*([\d.]+)\+', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
    expect(appVersion, m![1], reason: 'the update check compares against appVersion');
  });

  test('versions compare part by part', () {
    expect(isNewerVersion('1.0.9', '1.0.8'), isTrue);
    expect(isNewerVersion('1.0.10', '1.0.9'), isTrue);
    expect(isNewerVersion('1.1', '1.0.9'), isTrue);
    expect(isNewerVersion('1.0.8', '1.0.8'), isFalse);
    expect(isNewerVersion('1.0.7', '1.0.8'), isFalse);
    expect(isNewerVersion('1.0.8.0', '1.0.8'), isFalse);
  });

  test('a newer version on the website is offered, with absolute addresses', () async {
    final asked = <Uri>[];
    final r = await updater(site('1.0.9'), asked: asked).check();
    expect(asked.single.toString(), 'https://rail-mate.example/download/version.json');
    expect(r!.version, '1.0.9');
    expect(r.apk.toString(), 'https://rail-mate.example/download/rail-mate.apk?v=1.0.9');
    expect(r.apkOld.toString(), 'https://rail-mate.example/download/rail-mate-older-phones.apk?v=1.0.9');
    expect([r.sha256, r.sha256Old, r.size], [h1, h2, 27000000]);
  });

  test('nothing is offered when this is the latest, or the check fails', () async {
    expect(await updater(site('1.0.8')).check(), isNull);
    expect(await updater(site('1.0.7')).check(), isNull);
    expect(await updater(404).check(), isNull);
    expect(await updater({'version': 'new!', 'apk': '/x.apk'}).check(), isNull);
    expect(await updater(site('1.0.9'), supported: false).check(), isNull, reason: 'only Android phones');
    expect(await AppUpdater(api: '', supported: true).check(), isNull, reason: 'no website set');
  });

  test('installs the APK for this phone, checked against its SHA-256', () async {
    final up = updater(site('1.0.9'));
    final r = (await up.check())!;
    await up.install(r);
    final download = calls.firstWhere((c) => c.method == 'download');
    expect(download.arguments, {'url': r.apk.toString(), 'sha256': h1});
    expect(calls.last.method, 'install');
    expect(calls.last.arguments, {'path': '/cache/updates/rail-mate-update.apk'});

    calls.clear();
    is64 = false;
    await up.install(r);
    expect(calls.firstWhere((c) => c.method == 'download').arguments, {'url': r.apkOld.toString(), 'sha256': h2},
        reason: 'older 32-bit phones take their own APK');

    downloadError = 'bad_file';
    await expectLater(up.install(r), throwsA(isA<UpdateError>().having((e) => e.problem, 'problem', UpdateProblem.badFile)));
    downloadError = 'failed';
    await expectLater(up.install(r), throwsA(isA<UpdateError>().having((e) => e.problem, 'problem', UpdateProblem.offline)));
  });

  test('"Later" hides that version for a day', () async {
    final up = updater(site('1.0.9'));
    final now = DateTime(2026, 12, 28, 10);
    expect(await up.snoozed('1.0.9', now: now), isFalse);
    await up.later('1.0.9', now: now);
    expect(await up.snoozed('1.0.9', now: now.add(const Duration(hours: 23))), isTrue);
    expect(await up.snoozed('1.0.9', now: now.add(const Duration(hours: 25))), isFalse);
    expect(await up.snoozed('1.0.10', now: now), isFalse, reason: 'a newer version is offered again');
  });

  Future<void> openApp(WidgetTester tester, AppUpdater up, {bool manual = false}) async {
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: Builder(builder: (context) {
            return Center(
                child: TextButton(onPressed: () => offerUpdate(context, manual: manual, updater: up), child: const Text('go')));
          }),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  testWidgets('the update pop-up: permission first, then download and install', (tester) async {
    final up = updater(site('1.0.9'));
    await openApp(tester, up);
    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('Rail Mate 1.0.9 is ready to install.'), findsOneWidget);
    expect(find.text('Download size: 27 MB'), findsOneWidget);

    // Android does not let Rail Mate install apps yet: say how, and open the setting.
    canInstall = false;
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('upd_allow')), findsOneWidget);
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), contains('allowInstall'));

    // Back from the setting: Update downloads and opens the installer.
    canInstall = true;
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'install');
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('Update available'), findsNothing);
    expect(await up.snoozed('1.0.9'), isTrue);
  });

  testWidgets('a damaged download says so', (tester) async {
    downloadError = 'bad_file';
    await openApp(tester, updater(site('1.0.9')));
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(find.text('The download was damaged. Please try again.'), findsOneWidget);
  });

  testWidgets('from More: says when this is the latest version', (tester) async {
    await openApp(tester, updater(site('1.0.8')), manual: true);
    expect(find.text('Update available'), findsNothing);
    expect(find.text('You have the latest version'), findsOneWidget);
  });

  testWidgets('at start, a snoozed version is not offered again', (tester) async {
    final up = updater(site('1.0.9'));
    await up.later('1.0.9');
    await openApp(tester, up);
    expect(find.text('Update available'), findsNothing);
  });
}
