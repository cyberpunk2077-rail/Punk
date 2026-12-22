import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/services/live_api_service.dart';
import 'package:rail_pulse/services/live_estimator.dart';
import 'package:rail_pulse/widgets/live_footer.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    await initializeDateFormatting();
  });

  final journey = DateTime(2026, 12, 21);
  final now = DateTime(2026, 12, 22, 11, 30);

  Future<void> show(WidgetTester tester, int delay, {RunPlace? place}) async {
    final train = repo.train('12626')!;
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: const SizedBox.expand(),
          bottomNavigationBar: LiveFooter(
            train: train,
            journeyDate: journey,
            pos: LiveEstimator.estimate(train, journey, now, delay: delay),
            place: place,
            now: now,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester, String key) {
    final w = tester.widget(find.byKey(ValueKey(key)));
    return w is Text ? (w.data ?? w.textSpan!.toPlainText()) : '';
  }

  Color colourOf(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('footer_delay'))).style!.color!;

  testWidgets('late: red, with the station it left and when', (tester) async {
    final run = TrainRun.fromJson(
        (jsonDecode(File('../website/tests/samples/live_running.json').readAsStringSync()) as Map)['data']);
    final train = repo.train('12626')!;
    final place = placeOnRoute(run, train, (c) => repo.station(c)?.name ?? c);
    final delay = fitDelay(run, place, train, journey, now);
    await show(tester, delay, place: place);

    expect(text(tester, 'footer_delay'), endsWith('late'));
    final c = colourOf(tester);
    expect(c.r, greaterThan(c.g), reason: 'late is red');
    // It left Itarsi at 10:28, as irctc.dev reported, not a worked-out time.
    expect(text(tester, 'footer_station'), allOf(contains('Itarsi'), contains('10:28')));
    expect(find.text('Departed from'), findsOneWidget);
    expect(find.byKey(const ValueKey('footer_next')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('live_footer')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('footer_next')), findsOneWidget);
    expect(find.byKey(const ValueKey('footer_dest')), findsOneWidget);
    expect(find.text('Next stop'), findsOneWidget);
    expect(find.text('Destination'), findsOneWidget);
    expect(find.textContaining('Scheduled'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('live_footer')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('footer_next')), findsNothing);
  });

  testWidgets('on time: green', (tester) async {
    // Running on time at this hour would be further along; any place will do.
    await show(tester, 0);
    expect(text(tester, 'footer_delay'), 'On time');
    final c = colourOf(tester);
    expect(c.g, greaterThan(c.r), reason: 'on time is green');
    expect(find.textContaining('Scheduled'), findsNothing);
  });

  testWidgets('before the start: where it starts from, and when', (tester) async {
    final train = repo.train('12626')!;
    final day = DateTime(2026, 12, 22);
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        home: Scaffold(
          bottomNavigationBar: LiveFooter(
            train: train,
            journeyDate: day,
            pos: LiveEstimator.estimate(train, day, now, delay: 0),
            now: now,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Starts from'), findsOneWidget);
    expect(text(tester, 'footer_station'), contains(formatHmOf(train.origin.depAbs)));
  });
}

String formatHmOf(int m) => '${(m % 1440 ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
