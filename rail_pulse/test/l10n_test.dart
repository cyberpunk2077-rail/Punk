import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/l10n/l10n.dart';
import 'package:rail_pulse/screens/between_screen.dart';
import 'package:rail_pulse/screens/more_screen.dart';
import 'package:rail_pulse/screens/train_detail_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  test('translate fills placeholders and falls back to English', () {
    expect(translate('hi', 'n_today', {'n': 5}), 'आज 5 ट्रेनें');
    expect(translate('xx', 'find_trains'), 'Find trains');
    expect(appLanguages.length, 12);
    expect(appLanguages.any((l) => l.code == 'ur'), isFalse);
  });

  for (final lang in appLanguages.map((l) => l.code)) {
    testWidgets('app renders in $lang', (tester) async {
      SharedPreferences.setMockInitialValues({
        'language': lang,
        'recent_routes': ['NDLS>CNB'],
        'recent_trains': ['12951'],
      });
      final repo = RailRepository(const AssetRailDataSource());
      await tester.runAsync(() async {
        await repo.init();
        await initializeDateFormatting();
      });
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(RailMateApp(repo: repo));
      await frames(tester);

      // Home is translated, and every language reads left to right.
      expect(find.text(translate(lang, 'find_trains')), findsWidgets);
      expect(Directionality.of(tester.element(find.byType(AppShell))), TextDirection.ltr);

      // The language picker opens from Home.
      await tester.tap(find.byIcon(Icons.translate_rounded));
      await frames(tester);
      expect(find.text(translate(lang, 'choose_language')), findsOneWidget);
      Navigator.of(tester.element(find.text(translate(lang, 'choose_language')))).pop();
      await frames(tester);

      // Results, train detail and the other tabs render without layout errors.
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      for (final page in <Widget>[
        BetweenResultsScreen(from: repo.station('NDLS')!, to: repo.station('CNB')!),
        TrainDetailScreen(train: repo.train('12951')!),
        TrainDetailScreen(train: repo.train('12839')!),
      ]) {
        nav.push(MaterialPageRoute(builder: (_) => page));
        await frames(tester);
        nav.pop();
        await frames(tester);
      }
      for (final key in ['nav_live', 'nav_more', 'nav_home']) {
        await tester.tap(find.text(translate(lang, key)).last);
        await frames(tester);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('switching language from More updates the app', (tester) async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    final repo = RailRepository(const AssetRailDataSource());
    await tester.runAsync(repo.init);
    await tester.pumpWidget(RailMateApp(repo: repo));
    await frames(tester);
    await tester.tap(find.text('More').last);
    await frames(tester);
    await tester.scrollUntilVisible(find.text('Language'), 200,
        scrollable: find.descendant(of: find.byType(MoreScreen), matching: find.byType(Scrollable)).first);
    await tester.pump();
    await tester.tap(find.text('Language'));
    await frames(tester);
    await tester.tap(find.text('தமிழ்'));
    await frames(tester);
    expect(repo.language, 'ta');
    expect(find.text('மேலும்'), findsWidgets); // "More" in Tamil
  });
}
