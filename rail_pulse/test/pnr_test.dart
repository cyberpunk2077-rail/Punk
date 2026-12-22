import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/screens/pnr_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the PNR page stays on Indian Railways and ads cannot open', () {
    for (final ok in [
      pnrPage,
      'https://www.indianrail.gov.in/enquiry/CommonCaptcha?inputCaptcha=1',
      'https://indianrail.gov.in/enquiry/PNR/PnrEnquiry.html?locale=hi',
      'about:blank',
    ]) {
      expect(pnrAllows(ok, mainFrame: true), isTrue, reason: ok);
    }
    for (final ad in [
      'https://securepubads.g.doubleclick.net/gampad/ads?x=1',
      'https://googleads.g.doubleclick.net/pcs/click?x=1',
      'https://cdn.momagic.com/publisher/x/truereachAdRender.js',
      'https://www.google.com/recaptcha/api2/anchor',
      'https://indianrail.gov.in.evil.example/x',
      'intent://open#Intent;end',
      'market://details?id=x',
    ]) {
      expect(pnrAllows(ad, mainFrame: true), isFalse, reason: ad);
    }
    // The captcha may load inside the page, never in place of it.
    expect(pnrAllows('https://www.google.com/recaptcha/api2/anchor', mainFrame: false), isTrue);
    expect(pnrAllows('https://googleads.g.doubleclick.net/pagead/x', mainFrame: false), isFalse);
  });

  test('the charts page stays on IRCTC', () {
    for (final ok in [chartsPage, 'https://www.irctc.co.in/online-charts/api/trainComposition', 'https://irctc.co.in/x', 'about:blank']) {
      expect(chartsAllows(ok, mainFrame: true), isTrue, reason: ok);
    }
    for (final no in [
      'http://www.irctc.co.in/online-charts/',
      'https://www.irctc.co.in.evil.example/',
      'https://securepubads.g.doubleclick.net/gampad/ads?x=1',
      'https://www.indianrail.gov.in/',
      'intent://open#Intent;end',
    ]) {
      expect(chartsAllows(no, mainFrame: true), isFalse, reason: no);
    }
  });

  testWidgets('Check Available Berths sits just above Check PNR', (tester) async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    final repo = RailRepository(const AssetRailDataSource());
    await tester.runAsync(repo.init);
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RailMateApp(repo: repo));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final station = tester.getTopLeft(find.text('Trains at a station'));
    final berths = tester.getTopLeft(find.text('Check Available Berths'));
    final pnr = tester.getTopLeft(find.text('Check PNR status'));
    expect(berths.dy, greaterThan(station.dy));
    expect(pnr.dy, greaterThan(berths.dy), reason: 'berths just above PNR');
    expect(find.text('Vacant berths from the train chart, on IRCTC'), findsOneWidget);
    expect(find.text('Official Indian Railways page, no ads'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
