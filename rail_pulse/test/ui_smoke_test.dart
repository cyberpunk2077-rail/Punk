import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/l10n/l10n.dart';
import 'package:rail_pulse/screens/coach_screen.dart';
import 'package:rail_pulse/screens/alarm_screen.dart';
import 'package:rail_pulse/screens/between_screen.dart';
import 'package:rail_pulse/screens/exceptions_screen.dart';
import 'package:rail_pulse/screens/heritage_screen.dart';
import 'package:rail_pulse/screens/stations_screen.dart';
import 'package:rail_pulse/screens/train_detail_screen.dart';
import 'package:rail_pulse/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lets route and sheet animations run to the end.
Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  for (final theme in const ['light', 'dark']) {
    for (final size in const [Size(360, 760), Size(820, 1100), Size(1400, 900)]) {
      testWidgets('all screens render at ${size.width.toInt()}px ($theme)', (tester) async {
        SharedPreferences.setMockInitialValues({
          'language': 'en',
          'recent_trains': ['12951'],
          'recent_routes': ['NDLS>CNB'],
          'favourites': ['12002'],
          'theme_mode': theme,
        });
        final repo = RailRepository(const AssetRailDataSource());
        await tester.runAsync(repo.init);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(RailMateApp(repo: repo));
        await frames(tester);
        expect(Theme.of(tester.element(find.byType(AppShell))).brightness,
            theme == 'dark' ? Brightness.dark : Brightness.light);

        // Home: date chips, and "Find trains" with nothing chosen opens the station picker.
        await tester.tap(find.text('Tomorrow'));
        await tester.pump();
        await tester.tap(find.text('Find trains'));
        await frames(tester);
        expect(find.text('Where are you starting?'), findsOneWidget);
        await tester.enterText(find.byType(TextField).last, 'NDLS');
        await tester.pump();
        await tester.tap(find.widgetWithText(ListTile, 'New Delhi').first);
        await frames(tester);
        expect(find.text('Where are you going?'), findsOneWidget);
        Navigator.of(tester.element(find.text('Where are you going?'))).pop();
        await frames(tester);

        // A recent journey opens the results page.
        await tester.ensureVisible(find.text('NDLS  →  CNB'));
        await tester.pump();
        await tester.tap(find.text('NDLS  →  CNB'));
        await frames(tester);
        expect(find.byType(BetweenResultsScreen), findsOneWidget);
        for (final chip in ['Tomorrow', 'Any day', 'Today']) {
          await tester.tap(find.descendant(of: find.byType(BetweenResultsScreen), matching: find.text(chip)));
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(find.textContaining('trains today'), findsOneWidget);
        Navigator.of(tester.element(find.byType(BetweenResultsScreen))).pop();
        await tester.pump(const Duration(seconds: 1));

        await frames(tester);
        for (final label in ['Live', 'More', 'Home']) {
          await tester.tap(find.text(label).last);
          await frames(tester);
        }

        final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
        for (final page in <Widget>[
          TrainDetailScreen(train: repo.train('12137')!),
          TrainDetailScreen(train: repo.train('12839')!),
          StationTimetableScreen(station: repo.station('NDLS')!),
          const StationsScreen(),
          const HeritageScreen(),
          const ExceptionsScreen(),
        ]) {
          nav.push(MaterialPageRoute(builder: (_) => page));
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          nav.pop();
          await tester.pump(const Duration(seconds: 1));
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  // Small phone with the largest text size the app allows: nothing may overflow.
  testWidgets('screens fit at 320px with large text', (tester) async {
    SharedPreferences.setMockInitialValues({'language': 'en', 'recent_trains': ['12951'], 'recent_routes': ['NDLS>CNB']});
    final repo = RailRepository(const AssetRailDataSource());
    await tester.runAsync(repo.init);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(RailMateApp(repo: repo));
    await frames(tester);
    for (final label in ['Live', 'More', 'Home']) {
      await tester.tap(find.text(label).last);
      await frames(tester);
    }
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    for (final page in <Widget>[
      BetweenResultsScreen(from: repo.station('NDLS')!, to: repo.station('CNB')!),
      TrainDetailScreen(train: repo.train('12951')!),
      TrainDetailScreen(train: repo.train('12839')!),
      StationTimetableScreen(station: repo.station('NDLS')!),
      const StationsScreen(),
      const HeritageScreen(),
      const ExceptionsScreen(),
    ]) {
      nav.push(MaterialPageRoute(builder: (_) => page));
      await frames(tester);
      nav.pop();
      await frames(tester);
    }
    expect(tester.takeException(), isNull);
  });

  // The date options stay in one row, even in long languages on small phones.
  for (final lang in const ['en', 'ta', 'ml', 'kn', 'te']) {
    testWidgets('date options fit one row at 320px ($lang)', (tester) async {
      SharedPreferences.setMockInitialValues({'language': lang});
      final repo = RailRepository(const AssetRailDataSource());
      await tester.runAsync(repo.init);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(RailMateApp(repo: repo));
      await frames(tester);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute(
          builder: (_) => BetweenResultsScreen(from: repo.station('NDLS')!, to: repo.station('CNB')!)));
      await frames(tester);

      final options = find.descendant(
        of: find.byType(BetweenResultsScreen),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'DateOption'),
      );
      expect(options, findsNWidgets(4));
      final ys = {for (final e in options.evaluate()) tester.getCenter(find.byWidget(e.widget)).dy};
      expect(ys.length, 1, reason: 'all four options on one line');

      // Train page: live status only (no tabs), one row of header buttons.
      nav.push(MaterialPageRoute(builder: (_) => TrainDetailScreen(train: repo.train('12951')!)));
      await frames(tester);
      expect(find.descendant(of: find.byType(TrainDetailScreen), matching: find.byType(TabBar)), findsNothing);
      final buttons = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_HeaderButton');
      expect(buttons, findsNWidgets(4));
      final buttonYs = {for (final e in buttons.evaluate()) tester.getCenter(find.byWidget(e.widget)).dy};
      expect(buttonYs.length, 1, reason: 'header buttons on one line');

      // The day button opens the date popup; choosing a day updates the button.
      await tester.tap(buttons.first);
      await frames(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      final tomorrow =
          find.descendant(of: find.byType(AlertDialog), matching: find.text(translate(lang, 'tomorrow')));
      await tester.ensureVisible(tomorrow);
      await tester.pump();
      await tester.tap(tomorrow);
      await frames(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.descendant(of: buttons.first, matching: find.text(translate(lang, 'tomorrow'))), findsOneWidget);

      // Coaches page and alarm page fit too.
      await tester.tap(buttons.at(2));
      await frames(tester);
      expect(find.byType(CoachScreen), findsOneWidget);
      nav.pop();
      await frames(tester);
      await tester.tap(buttons.at(1));
      await frames(tester);
      expect(find.byType(AlarmScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  // Rajdhani trains show in a light blue card; other trains keep the default.
  for (final theme in const ['light', 'dark']) {
    testWidgets('Rajdhani card is light blue ($theme)', (tester) async {
      SharedPreferences.setMockInitialValues({'language': 'en', 'theme_mode': theme});
      final repo = RailRepository(const AssetRailDataSource());
      await tester.runAsync(repo.init);
      await tester.pumpWidget(RailMateApp(repo: repo));
      await frames(tester);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute(
        builder: (_) => Scaffold(
          body: ListView(children: [
            TrainCard(train: repo.train('12951')!), // Rajdhani
            TrainCard(train: repo.train('12425')!), // Rajdhani listed as Superfast
            TrainCard(train: repo.train('12002')!), // Shatabdi
          ]),
        ),
      ));
      await frames(tester);
      Color? colorOf(String number) => tester
          .widget<Card>(find.descendant(
            of: find.byWidgetPredicate((w) => w is TrainCard && w.train.number == number),
            matching: find.byType(Card),
          ))
          .color;
      final blue = theme == 'light' ? const Color(0xFFE3F2FD) : const Color(0xFF0F2A42);
      expect(colorOf('12951'), blue);
      expect(colorOf('12425'), blue);
      expect(colorOf('12002'), isNull); // default card colour
      expect(tester.takeException(), isNull);
    });
  }
}
