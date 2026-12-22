// Draws the app screenshots shown on the website's home page:
//   flutter test --no-pub tool/website_shots_test.dart
// Writes PNGs to build/website_shots/; website/build_site.py is not involved,
// they are turned into website/img/app-*.webp separately.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/screens/between_screen.dart';
import 'package:rail_pulse/screens/train_detail_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const out = 'build/website_shots';

/// Real fonts, so the text reads (tests draw boxes otherwise). Segoe UI stands
/// in for the phone's Roboto.
Future<void> loadFonts() async {
  Future<void> font(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files.where((f) => File(f).existsSync())) {
      loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await loader.load();
  }

  const text = ['C:/Windows/Fonts/segoeui.ttf', 'C:/Windows/Fonts/seguisb.ttf', 'C:/Windows/Fonts/segoeuib.ttf'];
  await font('MaterialIcons', ['D:/Project 2077/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf']);
  await font('Roboto', text);
  await font('FlutterTest', text);
}

Future<void> frames(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> snap(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$out/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('website screenshots', (tester) async {
    await tester.runAsync(loadFonts);
    SharedPreferences.setMockInitialValues({'language': 'en', 'theme_mode': 'light'});
    final repo = RailRepository(const AssetRailDataSource());
    await tester.runAsync(repo.init);
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // The top bar's text has no font of its own: on a phone that means Roboto.
    final theme = buildTheme(Brightness.light);
    final shown = theme.copyWith(
      appBarTheme: theme.appBarTheme.copyWith(titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(fontFamily: 'Roboto')),
    );
    // Each screen is opened on top of another, as in the app, so it has its back arrow.
    final nav = GlobalKey<NavigatorState>();
    Future<void> open(WidgetTester tester, Widget child) async {
      await tester.pumpWidget(RepaintBoundary(
        key: const ValueKey('shot'),
        child: RepoScope(
          repo: repo,
          child: MaterialApp(navigatorKey: nav, debugShowCheckedModeBanner: false, theme: shown, home: const Scaffold()),
        ),
      ));
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => child));
    }

    await open(tester, BetweenResultsScreen(from: repo.station('JP')!, to: repo.station('RTM')!, when: When.tomorrow));
    await frames(tester, 20);
    await snap(tester, 'app-results');

    // The same search further down: trains with a change on the way. A
    // shorter screen, so the picture shows just the first two journeys.
    tester.view.physicalSize = const Size(390, 712);
    await frames(tester, 4);
    final down = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
    final title = find.textContaining('Connecting trains');
    await tester.scrollUntilVisible(title, 300, scrollable: down);
    await Scrollable.ensureVisible(tester.element(title));
    await frames(tester, 4);
    await snap(tester, 'app-connecting');

    await tester.pumpWidget(const SizedBox());
    await open(tester, TrainDetailScreen(train: repo.train('12956')!));
    await frames(tester, 20);
    // The page scrolls to where the train is; show its top, with the status.
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await frames(tester, 4);
    await snap(tester, 'app-train');
    await tester.pumpWidget(const SizedBox());
  });
}
