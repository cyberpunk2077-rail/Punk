import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/models/models.dart';
import 'package:rail_pulse/screens/fare_screen.dart';
import 'package:rail_pulse/screens/pnr_screen.dart';
import 'package:rail_pulse/services/live_api_service.dart';
import 'package:rail_pulse/widgets/live_board.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Real answers from irctc.dev, saved once (website/tests/samples).
final stationSample = File('../website/tests/samples/station.json').readAsStringSync();
final fareSample = File('../website/tests/samples/fare.json').readAsStringSync();

// The PNR example irctc.dev publishes, with a waiting-list and an RAC passenger added.
const pnrSample = '''{"pnr":"2265248473","trainNumber":"12951","trainName":"MUMBAI RAJDHANI",
  "from":{"code":"MMCT","time":"17:00"},"to":{"code":"NDLS","time":"08:32"},"journeyDate":"24-12-2026",
  "class":"3A","quota":"GN","chartStatus":"chart not prepared",
  "passengers":[{"number":1,"status":"CNF","coach":"B4","seat":"65","berth":"LOWER BERTH","raw":"CNF/B4/65/LB"},
    {"number":2,"bookingStatus":"WL 14","status":"RAC 3","raw":"RAC 3"},
    {"number":3,"status":"GNWL 22","raw":"GNWL 22"}]}''';

/// A pretend middle server answering every kind of question.
LiveApi fakeApi({int status = 200, String? body}) => LiveApi(
      url: 'http://test/api/rail',
      client: MockClient((r) async {
        final kind = r.url.queryParameters['kind'];
        final text = body ?? switch (kind) { 'pnr' => pnrSample, 'station' => stationSample, _ => fareSample };
        return http.Response.bytes(utf8.encode(text), status, headers: {'content-type': 'application/json'});
      }),
    );

Future<RailRepository> openRepo(WidgetTester tester, {Size size = const Size(390, 900)}) async {
  SharedPreferences.setMockInitialValues({'language': 'en'});
  final repo = RailRepository(const AssetRailDataSource());
  await tester.runAsync(repo.init);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return repo;
}

Future<void> show(WidgetTester tester, RailRepository repo, Widget page) async {
  await tester.pumpWidget(RepoScope(repo: repo, child: MaterialApp(theme: buildTheme(Brightness.light), home: page)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  test('reads the live station board', () {
    final b = StationBoard.fromJson(jsonDecode(stationSample));
    expect(b.code, 'NDLS');
    expect(b.trains, hasLength(13));
    final first = b.trains.first;
    expect([first.number, first.platform, first.arrival.scheduled, first.arrival.expected, first.arrival.delay],
        ['11057', '6', '03:30', '03:40', 10]);
    expect(first.arrival.state, BoardState.late);
    final cancelled = b.trains.where((t) => t.cancelled).toList();
    expect(cancelled, hasLength(1));
    expect(cancelled.single.platform, isNull, reason: '"Train Cancelled" is not a platform');
    expect(b.trains[1].departure.state, BoardState.ends);
  });

  test('reads fares, dearest class first, with every part of the price', () {
    final q = FareQuote.fromJson(jsonDecode(fareSample));
    expect(q.classes.map((c) => c.code), ['1A', '2A', '3A']);
    final a2 = q.classes[1];
    expect(a2.total, 4325);
    expect({for (final p in a2.parts) p.key: p.amount}, {
      'fare_base': 2601, 'fare_reservation': 50, 'fare_superfast': 45, 'fare_dynamic': 1041, 'fare_catering': 400, 'fare_gst': 187,
    });
    // Their parts can differ from the total by a rupee of rounding: the total is shown as given.
    expect((a2.parts.fold(0, (s, p) => s + p.amount) - a2.total).abs(), lessThanOrEqualTo(1));
    expect(q.km, 1384);
  });

  test('reads PNR status and sorts seats into kinds', () {
    final s = PnrStatus.fromJson(jsonDecode(pnrSample));
    expect([s.from, s.to, s.fromTime, s.chartPrepared], ['MMCT', 'NDLS', '17:00', false]);
    final p = s.passengers;
    expect([p[0].coach, p[0].seat, p[0].berth, p[0].state], ['B4', '65', 'LOWER BERTH', SeatState.confirmed]);
    expect([p[1].booking, p[1].status, p[1].state], ['WL 14', 'RAC 3', SeatState.rac]);
    expect(p[2].state, SeatState.waiting);
    expect(PnrStatus.fromJson({'chartStatus': 'Chart Prepared', 'passengers': []}).chartPrepared, isTrue);
    for (final (status, kind) in [
      ('CNF', SeatState.confirmed), ('S4/65/LB', SeatState.confirmed), ('RAC 12', SeatState.rac), ('WL 3', SeatState.waiting),
      ('PQWL 8', SeatState.waiting), ('TQWL 2', SeatState.waiting), ('RLWL 5', SeatState.waiting), ('CAN', SeatState.cancelled),
    ]) {
      expect(seatState(status), kind, reason: status);
    }
  });

  test('rupees are grouped the Indian way', () {
    expect([rupees(60), rupees(5335), rupees(123456), rupees(10000000)], ['60', '5,335', '1,23,456', '1,00,00,000']);
  });

  test('problems from the middle server become clear reasons', () async {
    Future<LiveApiProblem> problem(LiveApi api) async {
      try {
        await api.pnr('1234567890');
      } on LiveApiError catch (e) {
        return e.problem;
      }
      fail('no error');
    }

    expect(await problem(LiveApi(url: '')), LiveApiProblem.notSetUp);
    expect(await problem(fakeApi(status: 429, body: '{"error":"busy"}')), LiveApiProblem.busy);
    expect(await problem(fakeApi(status: 404, body: '{"error":"not_found"}')), LiveApiProblem.notFound);
    expect(await problem(fakeApi(status: 402, body: '{"error":"no_credits"}')), LiveApiProblem.unavailable);
    expect(await problem(fakeApi(status: 502, body: '<html>')), LiveApiProblem.unavailable);
    expect(
      await problem(LiveApi(url: 'http://test', client: MockClient((_) async => throw const SocketException('off')))),
      LiveApiProblem.offline,
    );
    // Only the three questions, with the right values, are sent.
    final asked = <Uri>[];
    final api = LiveApi(url: 'http://test/api/rail', client: MockClient((r) async {
      asked.add(r.url);
      return http.Response(fareSample, 200);
    }));
    await api.fare('12951', 'MMCT', 'NDLS', tatkal: true);
    expect(asked.single.queryParameters, {'kind': 'fare', 'no': '12951', 'from': 'MMCT', 'to': 'NDLS', 'quota': 'TQ'});
  });

  for (final size in const [Size(390, 900), Size(320, 640)]) {
    testWidgets('PNR screen shows the journey and each passenger (${size.width.toInt()}px)', (tester) async {
      final repo = await openRepo(tester, size: size);
      await show(tester, repo, PnrScreen(api: fakeApi()));
      await tester.enterText(find.byKey(const ValueKey('pnr_field')), '12345');
      await tester.tap(find.text('Check'));
      await tester.pump();
      expect(find.text('A PNR number has 10 digits.'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('pnr_field')), '2265248473');
      await tester.tap(find.text('Check'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Chart not prepared'), findsOneWidget);
      expect(find.text('Coach B4 · Seat 65 · LOWER BERTH'), findsOneWidget);
      expect(find.text('Booked: WL 14'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('GNWL 22'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Waiting list'), findsOneWidget);
      expect(repo.recentPnrs, ['2265248473']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fares show every class and open to the breakdown (${size.width.toInt()}px)', (tester) async {
      final repo = await openRepo(tester, size: size);
      await show(tester, repo, FareScreen(train: repo.train('12951')!, api: fakeApi()));
      expect(find.text('₹5,335'), findsOneWidget);
      expect(find.text('Third AC'), findsOneWidget);
      await tester.tap(find.text('Second AC'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Dynamic fare'), findsOneWidget);
      expect(find.text('₹1,041'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('live board shows delays, platforms and cancellations (${size.width.toInt()}px)', (tester) async {
      final repo = await openRepo(tester, size: size);
      await show(tester, repo, Scaffold(body: ListView(children: [LiveBoard(code: 'NDLS', hours: 2, api: fakeApi())])));
      expect(find.text('PF 6'), findsWidgets);
      expect(find.text('${formatDuration(10)} late'), findsWidgets);
      expect(find.text('Expected 03:40'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.textContaining('Platforms can change'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox()); // stops the refresh timer
    });
  }

  for (final size in const [Size(390, 900), Size(320, 640)]) {
    testWidgets('PNR screen shows where the PNR is on a ticket (${size.width.toInt()}px)', (tester) async {
      final repo = await openRepo(tester, size: size);
      await show(tester, repo, PnrScreen(api: fakeApi()));
      // Just below the PNR box, open at first.
      final field = tester.getRect(find.byKey(const ValueKey('pnr_field')));
      final guide = tester.getRect(find.byKey(const ValueKey('pnr_guide')));
      expect(guide.top, greaterThan(field.bottom));
      expect(find.text('Where is the PNR on my ticket?'), findsOneWidget);
      final image = find.byKey(const ValueKey('pnr_guide_image'));
      expect(image, findsOneWidget);
      final shown = tester.getSize(image);
      expect(shown.width, lessThanOrEqualTo(size.width), reason: 'fits the screen');
      expect(shown.width / shown.height, closeTo(4 / 3, .02), reason: 'not stretched');

      // Tap: full screen, to zoom.
      await tester.tap(image);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pnr_ticket_zoom')), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      // Checking a PNR folds it away so the answer shows; one tap opens it again.
      await tester.enterText(find.byKey(const ValueKey('pnr_field')), '2265248473');
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pnr_guide_image')), findsNothing);
      expect(find.text('Chart not prepared'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pnr_guide_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pnr_guide_image')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a failed request explains itself and offers the official page', (tester) async {
    final repo = await openRepo(tester);
    await show(tester, repo, PnrScreen(api: fakeApi(status: 503, body: '{"error":"unavailable"}'), initial: '2265248473'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Live data is not available right now. Please try again later.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Official page'), findsOneWidget);
    expect(repo.recentPnrs, isEmpty, reason: 'only PNRs that worked are remembered');
  });
}
