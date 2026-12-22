import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/screens/alarm_screen.dart';
import 'package:rail_pulse/services/alarm_notifier.dart';
import 'package:rail_pulse/services/alarm_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePhone implements AlarmNotifier {
  final scheduled = <int, DateTime>{};
  bool allowed = true, exact = true;

  @override
  Future<bool> requestPermission() async => allowed;

  @override
  Future<bool> schedule(StationAlarm alarm, DateTime at) async {
    scheduled[alarm.id] = at;
    return exact;
  }

  @override
  Future<void> cancel(int id) async => scheduled.remove(id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2026, 12, 21);
  late RailRepository repo;
  late _FakePhone phone;
  late DateTime now;
  late AlarmService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    phone = _FakePhone();
    now = day;
    service = AlarmService(notifier: phone, clock: () => now);
  });

  Future<AlarmResult> add(AlarmService s, {int before = 15, int delay = 0}) {
    now = now.add(const Duration(seconds: 1)); // ids come from the clock
    final train = repo.train('12951')!;
    return s.add(
      train: train,
      stop: train.destination,
      journeyDate: day,
      minutesBefore: before,
      delay: delay,
      title: 't',
      body: 'b',
    );
  }

  DateTime arrival() => day.add(Duration(minutes: repo.train('12951')!.destination.arrAbs));

  test('rings the chosen minutes before arrival, next day included', () async {
    expect(await add(service), AlarmResult.set);
    expect(phone.scheduled.values.single, arrival().subtract(const Duration(minutes: 15)));
    expect(arrival().day, 22);
  });

  test('a delay moves the alarm; a new alarm replaces the old one', () async {
    await add(service);
    await service.updateDelay('12951', day, 40);
    expect(phone.scheduled.values.single, arrival().add(const Duration(minutes: 25)));
    // Another run of the same train is left alone.
    await service.updateDelay('12951', day.subtract(const Duration(days: 1)), 90);
    expect(service.upcoming.single.delay, 40);

    await add(service, before: 30, delay: 40);
    expect(phone.scheduled.length, 1);
    expect(service.upcoming.single.minutesBefore, 30);
    await service.remove(service.upcoming.single);
    expect(phone.scheduled, isEmpty);
  });

  test('rings at once when a smaller delay means the train is nearly there', () async {
    await add(service, delay: 60);
    now = arrival().subtract(const Duration(minutes: 5));
    await service.updateDelay('12951', day, 0);
    expect(phone.scheduled.values.single.difference(now).inSeconds, 3);
  });

  test('nothing is saved when it is too late or not allowed', () async {
    phone.allowed = false;
    expect(await add(service), AlarmResult.denied);
    phone.allowed = true;
    now = arrival().subtract(const Duration(minutes: 10));
    expect(await add(service), AlarmResult.tooLate);
    expect(service.upcoming, isEmpty);
    expect(phone.scheduled, isEmpty);
  });

  test('alarms survive a restart, and past ones are dropped', () async {
    phone.exact = false;
    expect(await add(service), AlarmResult.inexact);
    final again = AlarmService(notifier: phone, clock: () => now);
    await again.load();
    expect(again.upcoming.single.station, repo.train('12951')!.destination.code);
    now = arrival();
    await again.load();
    expect(again.upcoming, isEmpty);
  });

  testWidgets('sets an alarm from the page, and it rings inside the app', (tester) async {
    now = DateTime.now();
    final inApp = AlarmService.inApp(clock: () => now);
    AlarmService.instance = inApp;
    addTearDown(inApp.dispose);
    await tester.pumpWidget(RailMateApp(repo: repo));
    await tester.pump(const Duration(seconds: 1));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    final train = repo.train('12951')!;
    nav.push(MaterialPageRoute(
        builder: (_) => AlarmScreen(train: train, journeyDate: now.add(const Duration(days: 1)))));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set alarm')); // no station yet: asks for one
    await tester.pumpAndSettle();
    final stop = train.stops[1];
    await tester.tap(find.text(repo.stationName(stop.code)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rings at'), findsOneWidget);
    await tester.tap(find.text('Set alarm'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Alarm set'), findsOneWidget);
    expect(inApp.upcoming.single.station, stop.code);

    now = inApp.upcoming.single.ringAt;
    inApp.ringDue();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('${repo.stationName(stop.code)} is coming up'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(inApp.upcoming, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
