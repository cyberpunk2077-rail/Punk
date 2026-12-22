import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/services/live_api_service.dart';
import 'package:rail_pulse/services/live_estimator.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Real answers from irctc.dev (website/tests/samples), unwrapped from
// { success, data } as Rail Mate's server passes them on.
Map<String, dynamic> sample(String name) =>
    (jsonDecode(File('../website/tests/samples/$name.json').readAsStringSync()) as Map)['data'] as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;
  String english(String code) => repo.station(code)?.name ?? code;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
  });

  group('a train on the move (12626, left New Delhi on 21 Dec)', () {
    final run = TrainRun.fromJson(sample('live_running'));
    final journey = DateTime(2026, 12, 21);
    final updated = DateTime(2026, 12, 22, 11, 25); // its lastUpdated

    test('reads the answer', () {
      expect(run.trainNumber, '12626');
      expect(run.delay, 197);
      expect(run.currentLocation, 'Barbatpur');
      expect(run.notStarted, isFalse);
      expect(run.finished, isFalse);
      expect(run.standing, isFalse);
      expect(run.stops.first.state, RunState.passed);
      expect(run.stops.where((s) => s.state == RunState.current), hasLength(1));
      expect(run.updatedText(DateTime(2026, 12, 22)), '11:25');
      expect(run.updatedText(DateTime(2026, 12, 23)), '22 Dec 11:25');
    });

    test('finds it after Itarsi, at a station it does not stop at', () {
      final train = repo.train('12626')!;
      final place = placeOnRoute(run, train, english)!;
      expect(place.state, RunPlaceState.left);
      expect(train.stops[place.halt!].code, 'ET');
      expect(place.between, 'Barbatpur');
    });

    test('the fitted delay puts the train between Itarsi and the next stop', () {
      final train = repo.train('12626')!;
      final place = placeOnRoute(run, train, english);
      for (final now in [updated, updated.add(const Duration(minutes: 2))]) {
        final delay = fitDelay(run, place, train, journey, now);
        final pos = LiveEstimator.estimate(train, journey, now, delay: delay);
        expect(pos.state, LiveState.running, reason: 'at $now with delay $delay');
        expect(train.stops[pos.lastIndex].code, 'ET');
        expect((delay - 197).abs(), lessThan(120), reason: 'stays near the reported delay');
      }
    });
  });

  group('a train not started yet (12951 on 22 Dec)', () {
    final run = TrainRun.fromJson(sample('live_train'));
    final journey = DateTime(2026, 12, 22);

    test('is yet to start, on time', () {
      expect(run.notStarted, isTrue);
      expect(run.delay, isNull);
      final train = repo.train('12951')!;
      final place = placeOnRoute(run, train, english)!;
      expect(place.state, RunPlaceState.notStarted);
      final now = DateTime(2026, 12, 22, 11, 27);
      final delay = fitDelay(run, place, train, journey, now);
      expect(delay, 0);
      expect(LiveEstimator.estimate(train, journey, now, delay: delay).state, LiveState.notStarted);
    });

    test('a late start keeps it at the start, not on its way', () {
      final train = repo.train('12951')!;
      final place = placeOnRoute(run, train, english);
      final now = DateTime(2026, 12, 22, 17, 40); // 40 minutes after its 17:00 start
      final delay = fitDelay(run, place, train, journey, now);
      expect(LiveEstimator.estimate(train, journey, now, delay: delay).state, LiveState.notStarted);
    });
  });

  test('stops named differently are still matched in order', () {
    final train = repo.train('12626')!;
    final run = TrainRun.fromJson({
      'trainNumber': '12626',
      'currentLocation': 'Bhopal Jn',
      'locationStatus': 'arrived at',
      'currentDelayMin': 30,
      'stops': [
        for (final (n, st) in [('New Delhi', 'passed'), ('Mathura Jn', 'passed'), ('Agra Cantt', 'passed'),
          ('Gwalior', 'passed'), ('V Lakshmibai Jhansi Jhs', 'passed'), ('Bina Jn', 'passed'),
          ('Bhopal Jn', 'current'), ('Itarsi Jn', 'upcoming')])
          {'stationName': n, 'status': st},
      ],
    });
    final place = placeOnRoute(run, train, english)!;
    expect(place.state, RunPlaceState.atHalt);
    expect(train.stops[place.halt!].code, 'BPL');
    expect(place.between, isNull);
  });

  test('asks the server for the run of that date', () async {
    late Uri asked;
    final api = LiveApi(
      url: 'http://rail.test/api/rail',
      client: MockClient((r) async {
        asked = r.url;
        return http.Response(jsonEncode(sample('live_running')), 200, headers: {'content-type': 'application/json'});
      }),
    );
    final run = await api.train('12626', DateTime(2026, 12, 21));
    expect(asked.queryParameters, {'kind': 'train', 'no': '12626', 'date': '2026-12-21'});
    expect(run.delay, 197);
  });

  test('a run irctc.dev does not know is "not found"', () async {
    final api = LiveApi(
      url: 'http://rail.test/api/rail',
      client: MockClient((_) async => http.Response('{"error":"not_found"}', 404)),
    );
    expect(() => api.train('12626', DateTime(2026, 12, 21)),
        throwsA(isA<LiveApiError>().having((e) => e.problem, 'problem', LiveApiProblem.notFound)));
  });
}
