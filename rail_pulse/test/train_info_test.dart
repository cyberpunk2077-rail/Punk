import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/l10n/l10n.dart';
import 'package:rail_pulse/models/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Running days and classes filled in from tool/build_train_info.py.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;
  late Map<String, dynamic> info, overlay;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    info = (jsonDecode(File('assets/data/train_info.json').readAsStringSync())['trains'] as Map).cast();
    overlay = (jsonDecode(File('assets/data/overlay.json').readAsStringSync())['trains'] as Map).cast();
  });

  test('overlay data always wins over filled-in data', () {
    for (final t in repo.trains) {
      final o = overlay[t.number] as Map?;
      if (o?['days'] case final List days) expect(t.days, days, reason: t.number);
      if (o?['classes'] case final List classes when classes.isNotEmpty) {
        expect(t.classes, classes, reason: t.number);
        expect(t.classesTypical, isFalse, reason: t.number);
      }
    }
  });

  test('gaps are filled from Wikipedia and the open dataset', () {
    final fromWiki = info.entries.where((e) => e.value['src'] == 'wikipedia' && e.value['c'] != null).toList();
    expect(fromWiki.length, greaterThan(150));
    for (final e in fromWiki.take(50)) {
      final t = repo.train(e.key)!;
      expect(t.classes, e.value['c'], reason: e.key);
      expect(t.infoSource, 'wikipedia');
    }
  });

  test('every train has running days', () {
    expect(repo.trains.where((t) => !t.daysKnown), isEmpty);
  });

  test('usual classes are marked and match the train type', () {
    final emu = repo.trains.firstWhere((t) => t.type == 'Suburban' && t.classesTypical);
    expect(emu.classes, ['GN']);
    final typical = repo.trains.where((t) => t.classesTypical).length;
    final withClasses = repo.trains.where((t) => t.classes.isNotEmpty).length;
    expect(withClasses, greaterThan(repo.trains.length * .9));
    expect(typical, lessThan(withClasses));
  });

  testWidgets('weekly trains say so instead of "Days n/a"', (tester) async {
    Train perWeek(int n) =>
        Train(number: '99999', name: 'Test', type: 'Express', stops: repo.trains.first.stops, perWeek: n);
    final weekly = perWeek(1), twice = perWeek(2);
    late String a, b;
    await tester.pumpWidget(RailMateApp(repo: repo));
    await tester.pump();
    final ctx = tester.element(find.byType(AppShell));
    a = ctx.runDays(weekly);
    b = ctx.runDays(twice);
    expect(a, 'Weekly');
    expect(b, '2 days a week');
  });
}
