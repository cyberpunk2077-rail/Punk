import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/models/models.dart';
import 'package:rail_pulse/services/gps_locator.dart';
import 'package:rail_pulse/services/live_estimator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
  });

  test('loads the full CSV timetable and it is consistent', () {
    expect(repo.trains.length, greaterThan(9000));
    expect(repo.stations.length, greaterThan(8000));
    for (final t in repo.trains) {
      expect(t.stops.length, greaterThanOrEqualTo(2));
      for (var i = 0; i < t.stops.length; i++) {
        final s = t.stops[i];
        expect(repo.station(s.code), isNotNull, reason: '${t.number} ${s.code}');
        expect(s.depAbs, greaterThanOrEqualTo(s.arrAbs));
        if (i > 0) {
          expect(s.arrAbs, greaterThanOrEqualTo(t.stops[i - 1].depAbs), reason: '${t.number} @ ${s.code}');
          expect(s.km, greaterThanOrEqualTo(t.stops[i - 1].km));
        }
      }
    }
  });

  test('day rollover is inferred from clock times', () {
    final t = repo.train('12951')!;
    final rtm = t.stops[t.indexOf('RTM')];
    expect(rtm.day, 2);
    expect(rtm.arrAbs, 1440 + 25); // 00:25 on day 2 (2026 NTES)
    expect(t.destination.code, 'NDLS');
    expect(t.type, 'Rajdhani');
  });

  test('renamed station codes resolve to codes in the data', () {
    expect(repo.station('ALD')!.code, 'PRYJ');
    expect(repo.searchStations('ALD').first.code, 'PRYJ');
    final via = repo.trainsBetween('NDLS', 'ALD').map((c) => c.train.number);
    expect(via, contains('12302'));
  });

  test('trains between respects direction', () {
    final out = repo.trainsBetween('NDLS', 'CNB').map((c) => c.train.number).toList();
    expect(out, contains('12302'));
    expect(out, isNot(contains('12301')));
  });

  test('search finds trains by number, name and station', () {
    expect(repo.searchTrains('12951').first.number, '12951');
    expect(repo.searchTrains('rajdh').every((t) => t.name.toLowerCase().contains('rajdh')), isTrue);
    expect(repo.searchTrains('shimla').any((t) => t.number == '52451'), isTrue);
  });

  test('estimator places a train between stations', () {
    final t = repo.train('12951')!; // BVI dep 17:32 → ST arr 19:53
    final d = DateTime(2026, 12, 21);
    final p = LiveEstimator.estimate(t, d, DateTime(2026, 12, 21, 18, 40));
    expect(p.state, LiveState.running);
    expect(t.stops[p.lastIndex].code, 'BVI');
    expect(LiveEstimator.estimate(t, d, DateTime(2026, 12, 21, 16)).state, LiveState.notStarted);
    expect(LiveEstimator.estimate(t, d, DateTime(2026, 12, 22, 12)).state, LiveState.arrived);
    expect(LiveEstimator.activeJourneyDate(t, DateTime(2026, 12, 22, 3)), d);
  });

  test('GPS fix uses stations with coordinates and skips those without', () {
    final t = repo.train('12951')!; // BRC → (NAD, no coords) → RTM
    final d = DateTime(2026, 12, 21);
    final a = repo.station('BRC')!, b = repo.station('RTM')!;
    final lat = (a.lat! + b.lat!) / 2, lng = (a.lng! + b.lng!) / 2;
    // Midpoint arrival on 2026 NTES schedule; check delay matches expected offset.
    final fix = GpsLocator.locate(repo, t, d, lat, lng, DateTime(2026, 12, 21, 23, 33))!;
    expect(t.stops[fix.segmentIndex].code, 'BRC');
    expect(fix.offRouteKm, lessThan(1));
    expect(fix.delay, closeTo(43, 2));
  });

  test('Rajdhani trains are recognised, also when listed as Superfast', () {
    expect(repo.train('12951')!.isRajdhani, isTrue); // type Rajdhani
    expect(repo.train('12425')!.isRajdhani, isTrue); // Jammu Rajdhani, typed Superfast
    expect(repo.train('12002')!.isRajdhani, isFalse); // Shatabdi
  });

  test('every train number has five digits; short forms still find the train', () {
    for (final t in repo.trains) {
      expect(t.number, matches(RegExp(r'^\d{5}$')), reason: t.number);
    }
    final sample = repo.trains.firstWhere((t) => t.number.startsWith('0'));
    final short = sample.number.replaceFirst(RegExp(r'^0+'), '');
    expect(repo.train(short)?.number, sample.number);
    expect(repo.train(sample.number)?.number, sample.number);
    expect(repo.train(' $short ')?.number, sample.number);
    expect(repo.searchTrains(short).map((t) => t.number), contains(sample.number));
    expect(padTrainNumber('12951'), '12951');
    expect(padTrainNumber('8573'), '08573');
  });

  test('Kolkata and Chennai locals (3xxxx, 4xxxx) are suburban, not express', () {
    final locals = repo.trains.where((t) => t.number.startsWith('3') || t.number.startsWith('4'));
    expect(locals, isNotEmpty);
    for (final t in locals) {
      expect(t.type, isNot('Express'), reason: t.number);
    }
  });

  test('connectingTrains finds JP -> RTM chains (1..3 changes) sorted by total time', () {
    final chains = repo.connectingTrains('JP', 'RTM', maxChanges: 3, limit: 15);
    expect(chains, isNotEmpty);
    for (var i = 0; i < chains.length; i++) {
      final c = chains[i];
      expect(c.changes, inInclusiveRange(1, 3));
      expect(c.legs.map((l) => l.train.number).toSet().length, c.legs.length);
      for (var k = 1; k < c.legs.length; k++) {
        expect(c.legs[k].waitBefore, inInclusiveRange(30, 360));
      }
      if (i > 0) {
        expect(c.totalMinutes, greaterThanOrEqualTo(chains[i - 1].totalMinutes));
      }
    }
  });
}
