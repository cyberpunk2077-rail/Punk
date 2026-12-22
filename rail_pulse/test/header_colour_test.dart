import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The colours of the home page's top tile, and of the logo inside it.
(List<Color>, Color) homeColours(WidgetTester tester) {
  final tile = tester
      .widgetList<Container>(find.byType(Container))
      .map((c) => c.decoration)
      .whereType<BoxDecoration>()
      .firstWhere((d) => d.gradient is LinearGradient && d.borderRadius == const BorderRadius.vertical(bottom: Radius.circular(28)));
  final logo = tester
      .widgetList<Container>(find.ancestor(of: find.byIcon(Icons.train), matching: find.byType(Container)))
      .map((c) => c.decoration)
      .whereType<BoxDecoration>()
      .first;
  return ((tile.gradient as LinearGradient).colors, logo.color!);
}

void expectHome(WidgetTester tester, HeaderColour c, bool dark) {
  final (tile, logo) = homeColours(tester);
  expect(tile, c.colours(dark));
  expect(logo, c.logo(dark));
}

void main() {
  test('the version shown in the app is the one in pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':').last.trim().split('+').first, appVersion);
  });

  for (final theme in const ['light', 'dark']) {
    testWidgets('the colour bar on More changes the home tile and logo ($theme)', (tester) async {
      SharedPreferences.setMockInitialValues({'language': 'en', 'theme_mode': theme});
      final repo = RailRepository(const AssetRailDataSource());
      await tester.runAsync(repo.init);
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dark = theme == 'dark';

      await tester.pumpWidget(RailMateApp(repo: repo));
      await frames(tester);
      expectHome(tester, headerColours.first, dark);

      await tester.tap(find.text('More').last);
      await frames(tester);
      final orange = headerColours.firstWhere((c) => c.id == 'orange');
      final swatch = find.byKey(const ValueKey('header_colour_orange'));
      await tester.scrollUntilVisible(swatch, 200, scrollable: find.byType(Scrollable).last);
      await tester.pump();
      await tester.tap(swatch);
      await frames(tester);
      expect(repo.headerColour, orange);
      // The version sits at the bottom of More.
      await tester.scrollUntilVisible(find.text('Version $appVersion'), 200, scrollable: find.byType(Scrollable).last);
      expect(find.text('Version $appVersion'), findsOneWidget);

      await tester.tap(find.text('Home').last);
      await frames(tester);
      expectHome(tester, orange, dark);
      expect(tester.takeException(), isNull);

      // The choice is kept after the app is closed.
      final again = RailRepository(const AssetRailDataSource());
      await tester.runAsync(again.init);
      expect(again.headerColour, orange);
    });
  }
}
