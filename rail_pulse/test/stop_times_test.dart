import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/services/live_api_service.dart';
import 'package:rail_pulse/services/live_estimator.dart';
import 'package:rail_pulse/services/route_points.dart';
import 'package:rail_pulse/widgets/route_timeline.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;
  late TrainRun run;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    await initializeDateFormatting();
    // 12626 left New Delhi 177 minutes late, now about 200 late (a real answer).
    run = TrainRun.fromJson(
        (jsonDecode(File('../website/tests/samples/live_running.json').readAsStringSync()) as Map)['data']);
  });

  String nameOf(String c) => repo.station(c)?.name ?? c;

  test('each live stop gets its day, so times compare with the timetable', () {
    final mathura = run.stops[1];
    expect(mathura.day, 2);
    expect(mathura.arrivesAbs, 1440 + 51); // 00:51 on day 2
    expect(run.stops.first.departsAbs, 23 * 60 + 7); // 23:07 on day 1
  });

  test('a run not started yet takes its delay from the stops\' forecast', () {
    final train = repo.train('12626')!;
    final yet = TrainRun.fromJson({
      'trainNumber': '12626', 'locationStatus': 'yet to start', 'currentDelayMin': null,
      'stops': [
        {'stationName': 'New Delhi', 'day': 1, 'departs': '23:30', 'delayMin': 200, 'status': 'upcoming'},
      ],
    });
    final place = placeOnRoute(yet, train, nameOf);
    expect(fitDelay(yet, place, train, DateTime(2026, 12, 27), DateTime(2026, 12, 27, 20, 22)), 200);
  });

  test('RailCore runs: matched by code, placed by the exact km', () {
    final train = repo.train('12626')!;
    final s = train.stops, a = s[2], b = s[3], mid = (a.km + b.km) / 2;
    final rc = TrainRun.fromJson({
      'trainNumber': '12626', 'currentLocation': 'Somewhere', 'locationStatus': 'departed from', 'currentDelayMin': 30,
      'stops': [
        for (final x in s.take(3)) {'stationName': 'Renamed ${x.code}', 'stationCode': x.code.toLowerCase(), 'status': 'passed', 'platform': '2'},
        {'stationName': 'Renamed', 'stationCode': b.code, 'status': 'upcoming'},
      ],
      'position': {
        'km': mid,
        'last': {'code': 'XX', 'name': 'Gate', 'km': mid - 2, 'away': 2},
        'next': {'code': b.code, 'name': 'B', 'km': b.km, 'stops': true, 'away': b.km - mid},
        'nextStop': {'code': b.code, 'name': 'B', 'stops': true, 'away': b.km - mid},
      },
    });
    expect(rc.stops.first.code, s.first.code);
    expect(rc.stops.first.platform, '2');
    expect(rc.position!.km, mid);
    expect(rc.position!.last!.away, 2);
    expect(rc.position!.next!.stops, isTrue);
    String noName(String c) => 'no name matches';
    expect(matchStops(rc, train, noName).keys, [0, 1, 2, 3], reason: 'by code, whatever the names');
    final place = placeOnRoute(rc, train, noName)!;
    expect([place.state, place.halt], [RunPlaceState.left, 2]);
    // Halfway between the two halts at the middle of their timetable times, 25 minutes on.
    final day = DateTime(2026, 12, 27);
    final halfway = a.depAbs + (b.arrAbs - a.depAbs) / 2;
    final now = day.add(Duration(seconds: ((halfway + 25) * 60).round()));
    expect(fitDelay(rc, place, train, day, now), 25);
    expect(TrainRun.fromJson(const {'stops': []}).position, isNull);
  });

  test('live stops are matched to ours, in order', () {
    final train = repo.train('12626')!;
    final m = matchStops(run, train, nameOf);
    expect(m.length, greaterThan(train.stops.length * .8));
    expect(m[0]!.name, 'New Delhi');
    final keys = m.keys.toList();
    expect(keys, [...keys]..sort(), reason: 'in route order');
  });

  test('every station on the line, in order, halts exact', () {
    final train = repo.train('12626')!;
    final points = routePoints(train, repo);
    expect(points.where((p) => p.stops).length, train.stops.length);
    expect(points.length, greaterThan(train.stops.length), reason: 'non-stopping stations too');
    for (var i = 1; i < points.length; i++) {
      expect(points[i].km, greaterThanOrEqualTo(points[i - 1].km));
    }
    for (final s in train.stops) {
      expect(points.firstWhere((p) => p.code == s.code && p.stops).km, s.km.toDouble());
    }

    // Halfway between two halts: the last station passed and the next ones.
    final a = train.stops[3], b = train.stops[4];
    final n = nearbyOnRoute(points, (a.km + b.km) / 2);
    expect(n.last!.km, lessThanOrEqualTo((a.km + b.km) / 2));
    expect(n.nextStop!.code, b.code);
    expect(n.toNextStop, closeTo((b.km - a.km) / 2, .01));
    expect(n.toNext!, lessThanOrEqualTo(n.toNextStop!));
  });

  testWidgets('arrival left, departure right, live times below: red when late', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final train = repo.train('12626')!;
    final m = matchStops(run, train, nameOf);
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: CustomScrollView(slivers: [
            RouteTimeline(
              train: train,
              live: LiveEstimator.estimate(train, DateTime(2026, 12, 21), DateTime(2026, 12, 22, 11, 30), delay: 197),
              runStops: m,
            ),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    String text(String key) => (tester.widget(find.byKey(ValueKey(key))) as Text).data!;
    Color colour(String key) => (tester.widget(find.byKey(ValueKey(key))) as Text).style!.color!;
    final first = train.stops.first.code, second = train.stops[1].code;

    expect(text('arr_$first'), 'Start');
    expect(text('dep_$first'), '20:10');
    expect(text('live_dep_$first'), '23:07', reason: 'the actual departure from the run');
    expect(colour('live_dep_$first'), Theme.of(tester.element(find.byType(RouteTimeline))).colorScheme.error);
    expect(find.byKey(ValueKey('live_arr_$first')), findsNothing, reason: 'no arrival where it starts');

    expect(text('live_arr_$second'), '00:51');
    expect(text('live_dep_$second'), '00:57');
    final arr = tester.getCenter(find.byKey(ValueKey('arr_$second')));
    final dep = tester.getCenter(find.byKey(ValueKey('dep_$second')));
    expect(arr.dx, lessThan(100), reason: 'arrival on the left');
    expect(dep.dx, greaterThan(260), reason: 'departure on the right');
    expect(tester.getCenter(find.byKey(ValueKey('live_arr_$second'))).dy, greaterThan(arr.dy), reason: 'live below');
    final last = find.byKey(ValueKey('dep_${train.stops.last.code}'));
    await tester.scrollUntilVisible(last, 600);
    expect(text('dep_${train.stops.last.code}'), 'Ends');
    expect(tester.takeException(), isNull);
  });

  test('RailCore line: the stations it runs through, with booked times', () {
    final line = lineFromJson({
      'line': [
        {'code': 'AAA', 'km': 0, 'stops': true},
        {'code': 'psg', 'name': 'Passing Gate', 'km': 4.5, 'day': 1, 'at': '23:50'},
        {'code': 'LBN', 'name': 'Laban', 'km': 9, 'day': 2, 'at': '00:05'},
        {'code': 'BBB', 'km': 12, 'stops': true},
      ],
    })!;
    expect([for (final q in line) q.code], ['AAA', 'PSG', 'LBN', 'BBB']);
    expect([line[1].bookedAbs, line[2].bookedAbs], [1430, 1445]);
    expect([for (final q in throughLine(line, 'AAA', 'BBB')!) q.code], ['PSG', 'LBN']);
    expect(throughLine(line, 'BBB', 'AAA'), isNull, reason: 'halts in the wrong order: use our own list');
    expect(throughLine(null, 'AAA', 'BBB'), isNull);
    expect(lineFromJson({'line': [{'code': 'AAA', 'stops': true}]}), isNull, reason: 'no stations run through');
    final pr = throughProgress(throughLine(line, 'AAA', 'BBB')!, 0, 12, 6);
    expect(pr.parts[0], closeTo(.5 + .5 * (1.5 / 4.5), 1e-9));
    expect(pr.parts[1], closeTo(.5 - .5 * (3 / 4.5), 1e-9));
    expect(pr.marker, 0, reason: 'the marker goes by the nearer station');
    expect(throughProgress(throughLine(line, 'AAA', 'BBB')!, 0, 12, 20).marker, isNull);

    final run = TrainRun.fromJson({
      'stops': [],
      'passing': [
        {'code': 'lbn', 'day': 2, 'at': '00:12', 'delayMin': 7, 'passed': false},
        {'code': 'PSG', 'day': 1, 'at': '23:58', 'passed': true},
      ],
    });
    expect([run.passing['LBN']!.abs, run.passing['LBN']!.delay, run.passing['LBN']!.passed], [1452, 7, false]);
    expect(run.passing['PSG']!.passed, isTrue);
    expect(TrainRun.fromJson({'stops': []}).passing, isEmpty);
  });

  testWidgets('non-stopping stations: booked times both sides, live below, train by its km', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final train = repo.train('12626')!;
    final a = train.stops[0], b = train.stops[1];
    final k1 = a.km + (b.km - a.km) * .3, k2 = a.km + (b.km - a.km) * .7;
    final t1 = a.depAbs + 20, t2 = a.depAbs + 40;
    String hm(int abs) => '${(abs % 1440 ~/ 60).toString().padLeft(2, '0')}:${(abs % 60).toString().padLeft(2, '0')}';
    final line = lineFromJson({
      'line': [
        {'code': a.code, 'km': a.km, 'stops': true},
        {'code': 'ZZA', 'name': 'Gate One', 'km': k1, 'day': 1 + t1 ~/ 1440, 'at': hm(t1)},
        {'code': 'ZZB', 'name': 'Laban', 'km': k2, 'day': 1 + t2 ~/ 1440, 'at': hm(t2)},
        {'code': b.code, 'km': b.km, 'stops': true},
      ],
    });
    final run = TrainRun.fromJson({
      'trainNumber': '12626', 'locationStatus': 'departed from', 'currentDelayMin': 12,
      'stops': [],
      'passing': [
        {'code': 'ZZA', 'day': 1 + (t1 + 12) ~/ 1440, 'at': hm(t1 + 12), 'passed': true},
        {'code': 'ZZB', 'day': 1 + (t2 + 12) ~/ 1440, 'at': hm(t2 + 12), 'passed': false},
      ],
      'position': {'km': k1 + 1},
    });
    final day = DateTime(2026, 12, 21);
    final now = day.add(Duration(minutes: t1 + 14));
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: CustomScrollView(slivers: [
            RouteTimeline(
              train: train,
              live: LiveEstimator.estimate(train, day, now, delay: 12),
              line: line,
              run: run,
            ),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('2 non-stopping stations'), findsOneWidget, reason: "RailCore's list for this stretch");
    await tester.tap(find.text('2 non-stopping stations'));
    await tester.pumpAndSettle();
    String text(String key) => (tester.widget(find.byKey(ValueKey(key))) as Text).data!;
    Color colour(String key) => (tester.widget(find.byKey(ValueKey(key))) as Text).style!.color!;

    expect([text('via_arr_ZZA'), text('via_dep_ZZA')], [hm(t1), hm(t1)], reason: 'booked time both sides');
    expect([text('via_live_arr_ZZA'), text('via_live_dep_ZZA')], [hm(t1 + 12), hm(t1 + 12)]);
    expect(colour('via_live_arr_ZZA'), const Color(0xFFFFB4A9), reason: 'late: red');
    expect(text('via_live_arr_ZZB'), hm(t2 + 12));
    expect(find.text('Laban'), findsOneWidget);
    final arr = tester.getCenter(find.byKey(const ValueKey('via_arr_ZZA')));
    final dep = tester.getCenter(find.byKey(const ValueKey('via_dep_ZZA')));
    expect(arr.dx, lessThan(100), reason: 'arrival on the left');
    expect(dep.dx, greaterThan(260), reason: 'departure on the right');
    expect(tester.getCenter(find.byKey(const ValueKey('via_live_arr_ZZA'))).dy, greaterThan(arr.dy), reason: 'live below');
    // The train is 1 km past Gate One, so the LIVE tag is on that row.
    expect(find.descendant(of: find.byKey(const ValueKey('via_ZZA')), matching: find.text('LIVE')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('via_ZZB')), matching: find.text('LIVE')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
