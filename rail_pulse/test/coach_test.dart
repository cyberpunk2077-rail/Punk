import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/services/live_api_service.dart';
import 'package:rail_pulse/services/live_estimator.dart';
import 'package:rail_pulse/widgets/coach_strip.dart';
import 'package:rail_pulse/widgets/route_timeline.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Made-up answers in the shape Rail Mate's server sends (see website/api/rail.js).
const _rake = {
  'coaches': [
    {'name': 'ENG', 'cls': 'LOCO', 'type': 'LOCOMOTIVE'},
    {'name': 'GEN', 'cls': 'GS', 'type': 'UNRESERVED'},
    {'name': 'S1', 'cls': 'SL', 'type': 'RESERVED'},
    {'name': 'PC', 'cls': 'PC', 'type': 'PANTRY'},
    {'name': 'B1', 'cls': '3A', 'type': 'RESERVED'},
    {'name': 'C1', 'cls': 'CC', 'type': 'RESERVED'},
    {'name': 'SLRD', 'cls': 'SLR', 'type': 'LUGGAGE_BRAKE'},
  ],
  'reversals': ['NDLS'],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    await initializeDateFormatting();
  });

  test('coach list reads in order, with a kind for each colour', () {
    final r = Rake.fromJson(_rake);
    expect(r.coaches.map((c) => c.name), ['ENG', 'GEN', 'S1', 'PC', 'B1', 'C1', 'SLRD']);
    expect(r.coaches.map((c) => c.kind), [
      CoachKind.engine, CoachKind.general, CoachKind.sleeper, CoachKind.pantry,
      CoachKind.ac, CoachKind.chair, CoachKind.other,
    ]);
    expect(r.reversals, ['NDLS']);
    expect(Rake.fromJson(const {'coaches': [{'name': ''}, 'x']}).coaches, isEmpty);
    expect(platformsFromJson(const {'stops': {'NDLS': '3', 'MTJ': '', 'AGC': 1}}), {'NDLS': '3'});
  });

  test('coach order and platforms are asked once per train', () async {
    final asked = <String>[];
    final api = LiveApi(
      url: 'http://x/api/rail',
      client: MockClient((req) async {
        asked.add(req.url.query);
        final kind = req.url.queryParameters['kind'];
        if (req.url.queryParameters['no'] == '99999') {
          return http.Response(jsonEncode({'error': 'unavailable'}), 503);
        }
        return http.Response(
            jsonEncode(kind == 'coach' ? _rake : {'stops': {'NDLS': '3'}}), 200,
            headers: {'content-type': 'application/json'});
      }),
    );
    expect((await api.coach('12626')).coaches.length, 7);
    await api.coach('12626');
    expect(await api.platforms('12626'), {'NDLS': '3'});
    await api.platforms('12626');
    expect(asked, ['kind=coach&no=12626', 'kind=platforms&no=12626']);
    // A failure is asked again next time.
    await expectLater(api.coach('99999'), throwsA(isA<LiveApiError>()));
    await expectLater(api.coach('99999'), throwsA(isA<LiveApiError>()));
    expect(asked.where((q) => q.contains('99999')).length, 2);
  });

  testWidgets('coach strip: engine first, every coach, the reversal and the note', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(12), child: CoachStrip(rake: Rake.fromJson(_rake)))),
      ),
    ));
    expect(find.text('Coach position'), findsOneWidget);
    expect(find.text('Engine'), findsOneWidget);
    for (final n in ['GEN', 'S1', 'B1', 'C1']) {
      expect(find.text(n), findsOneWidget);
    }
    expect(find.text('6'), findsOneWidget, reason: 'coaches counted without the engine');
    expect(find.textContaining('reverses after New Delhi'), findsOneWidget);
    expect(find.textContaining('Coach order can change'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('platforms from the server show on the route', (tester) async {
    final train = repo.train('12626')!;
    final first = train.stops.first.code;
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: CustomScrollView(slivers: [
            RouteTimeline(
              train: train,
              live: LiveEstimator.estimate(train, DateTime(2026, 12, 27), DateTime(2026, 12, 27, 9)),
              platforms: {first: '7'},
            ),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect((tester.widget(find.byKey(ValueKey('pf_$first'))) as Text).data, 'PF 7');
  });
}
