import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/screens/coach_screen.dart';
import 'package:rail_pulse/services/live_api_service.dart';
import 'package:rail_pulse/services/live_estimator.dart';
import 'package:rail_pulse/services/route_points.dart';
import 'package:rail_pulse/services/seat_layout.dart';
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

  test('usual layouts: berth order and counts by class', () {
    final sl = seatLayout('SL')!;
    expect([sl.count, sl.berths, sl.blocks.length], [72, true, 9]);
    expect(sl.blocks.first.main.map((s) => s.code), ['LB', 'MB', 'UB', 'LB', 'MB', 'UB']);
    expect(sl.blocks.first.side.map((s) => '${s.number}${s.code}'), ['7SL', '8SU']);
    expect(seatLayout('SL', lhb: true)!.count, 80);
    expect(seatLayout('3A', lhb: true)!.count, 72);
    final twoA = seatLayout('2A')!;
    expect(twoA.blocks.first.main.map((s) => s.code), ['LB', 'UB', 'LB', 'UB']);
    expect(twoA.blocks.first.side.map((s) => s.code), ['SL', 'SU']);
    final first = seatLayout('1A')!;
    expect([first.count, first.blocks.last.main.length], [18, 2], reason: 'ends with a coupe');
    final cc = seatLayout('CC', lhb: true)!;
    expect([cc.count, cc.berths], [78, false]);
    expect([...cc.blocks.first.main, ...cc.blocks.first.side].map((s) => s.code), ['W', 'M', 'A', 'A', 'W']);
    for (final none in ['GS', 'PC', 'LOCO', 'SLR', null]) {
      expect(seatLayout(none), isNull);
    }
    // Numbers run 1..count with no gap.
    final all = [for (final b in sl.blocks) ...[...b.main, ...b.side]].map((s) => s.number).toList()..sort();
    expect(all, List.generate(72, (i) => i + 1));
  });

  Future<void> open(WidgetTester tester, Rake? rake) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: CoachScreen(train: repo.train('12626')!, rake: rake, about: const Text('facts here')),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('coaches: the first coach with seats shows, tap another to see its seats', (tester) async {
    await open(tester, Rake.fromJson(const {
      'rake': 'LHB',
      'coaches': [
        {'name': 'ENG', 'cls': 'LOCO', 'type': 'LOCOMOTIVE'},
        {'name': 'GEN', 'cls': 'GS', 'type': 'UNRESERVED'},
        {'name': 'S1', 'cls': 'SL', 'type': 'RESERVED'},
        {'name': 'B1', 'cls': '3A', 'type': 'RESERVED'},
      ],
    }));
    expect(find.byKey(const ValueKey('seat_map_S1')), findsOneWidget, reason: 'the first coach with seats');
    expect(find.text('80 berths'), findsOneWidget, reason: 'LHB sleeper');
    expect(find.text('Side upper'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('coach_3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seat_map_B1')), findsOneWidget);
    expect(find.text('72 berths'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('coach_1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('General coach'), findsOneWidget);
    expect(find.text('About this train'), findsOneWidget);
    expect(find.text('facts here'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no coach list: says so, still shows the facts', (tester) async {
    await open(tester, null);
    expect(find.byKey(const ValueKey('coach_none')), findsOneWidget);
    expect(find.text('facts here'), findsOneWidget);
  });

  testWidgets('footer, on the way: the next station and how far, not where it left', (tester) async {
    final train = repo.train('12626')!;
    final journey = DateTime(2026, 12, 21);
    final now = DateTime(2026, 12, 22, 2, 0);
    final pos = LiveEstimator.estimate(train, journey, now);
    expect(pos.state, LiveState.running);
    final near = RouteNearby(
      last: const RoutePoint(code: 'XAA', name: 'GATE CABIN', km: 100, stops: false),
      next: const RoutePoint(code: 'XBB', name: 'SMALL HALT', km: 103.6, stops: false),
      km: 100.5,
    );
    await tester.pumpWidget(RepoScope(
      repo: repo,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: const SizedBox.expand(),
          bottomNavigationBar: LiveFooter(train: train, journeyDate: journey, pos: pos, near: near, now: now),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Next station'), findsOneWidget);
    final line = (tester.widget(find.byKey(const ValueKey('footer_station'))) as Text).textSpan!.toPlainText();
    expect(line, '3 km to Small Halt');
  });
}
