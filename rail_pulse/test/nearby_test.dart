import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/screens/between_screen.dart';
import 'package:rail_pulse/screens/more_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Trains from and to other main stations near the picked ones.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
  });

  test('main stations of a city are nearby; halts and other towns are not', () {
    final delhi = {for (final (s, km) in repo.nearbyStations('NDLS')) s.code: km};
    expect(delhi.keys, containsAll(['NZM', 'DLI', 'ANVT', 'DEE']));
    expect(delhi['NZM'], lessThan(10));
    for (final km in delhi.values) {
      expect(km, lessThanOrEqualTo(RailRepository.nearbyKm));
    }
    // Suburban halts next to New Delhi are left out.
    expect(delhi.keys, isNot(contains('CSB'))); // Shivaji Bridge
    final mumbai = repo.nearbyStations('CSMT').map((e) => e.$1.code);
    expect(mumbai, containsAll(['MMCT', 'DR', 'LTT', 'BDTS']));
    expect(repo.nearbyStations('KOTA').map((e) => e.$1.code), ['SGAC']); // Sogaria, same city
  });

  test('New Delhi to Kota also finds trains from Hazrat Nizamuddin', () {
    final exact = repo.trainsBetween('NDLS', 'KOTA');
    final near = repo.trainsBetweenNearby('NDLS', 'KOTA');
    expect(near.length, greaterThan(exact.length));
    expect(near.any((c) => c.from.code == 'NZM'), isTrue);
    // Nothing found before is lost, and it still uses the picked station.
    final byTrain = {for (final c in near) c.train.number: c};
    for (final c in exact) {
      expect(byTrain[c.train.number]?.from.code, 'NDLS', reason: c.train.number);
    }
    // Each train once.
    expect(byTrain.length, near.length);
    // Every result really goes from a Delhi station to the Kota area, in that order.
    final delhi = {'NDLS', for (final (s, _) in repo.nearbyStations('NDLS')) s.code};
    for (final c in near) {
      expect(delhi, contains(c.from.code));
      expect(['KOTA', 'SGAC'], contains(c.to.code));
      expect(c.train.stops.indexOf(c.to), greaterThan(c.train.stops.indexOf(c.from)));
    }
  });

  test('works at the destination end too', () {
    final exact = repo.trainsBetween('KOTA', 'NDLS');
    final near = repo.trainsBetweenNearby('KOTA', 'NDLS');
    expect(near.length, greaterThan(exact.length));
    expect(near.any((c) => c.to.code == 'NZM'), isTrue);
  });

  test('two stations close to each other are searched exactly', () {
    final exact = repo.trainsBetween('NDLS', 'NZM');
    final near = repo.trainsBetweenNearby('NDLS', 'NZM');
    expect(near.map((c) => c.train.number), exact.map((c) => c.train.number));
  });

  test('date filter applies to nearby trains as well', () {
    final monday = DateTime(2026, 12, 21);
    for (final c in repo.trainsBetweenNearby('NDLS', 'KOTA', date: monday)) {
      final origin = monday.subtract(Duration(days: c.from.depAbs ~/ 1440));
      expect(c.train.runsOn(origin.weekday), isTrue, reason: c.train.number);
    }
  });

  testWidgets('results page: nearby on by default, turned off from More', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RailMateApp(repo: repo));
    await tester.pump(const Duration(milliseconds: 500));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(
      builder: (_) => BetweenResultsScreen(
        from: repo.station('NDLS')!,
        to: repo.station('KOTA')!,
        when: When.any,
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final nearCount = repo.trainsBetweenNearby('NDLS', 'KOTA').length;
    final exactCount = repo.trainsBetween('NDLS', 'KOTA').length;
    expect(find.textContaining('$nearCount trains on any day'), findsOneWidget);
    expect(find.textContaining('from nearby stations'), findsOneWidget);
    expect(find.text('From:'), findsOneWidget); // station filter row
    expect(find.textContaining('km from New Delhi'), findsWidgets);

    // The switch and the train type filters are not on this page.
    expect(find.byType(Switch), findsNothing);
    expect(find.text('All types'), findsNothing);
    expect(find.byType(FilterChip), findsNothing);

    // The switch is on the More screen; the open results follow it.
    nav.push(MaterialPageRoute(builder: (_) => const Scaffold(body: MoreScreen())));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.scrollUntilVisible(find.byType(Switch), 200,
        scrollable: find.descendant(of: find.byType(MoreScreen), matching: find.byType(Scrollable)).first);
    await tester.tap(find.byType(Switch));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repo.includeNearby, isFalse); // saved for next time
    nav.pop();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('$exactCount trains on any day'), findsOneWidget);
    expect(find.textContaining('from nearby stations'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
