import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'alarm_notifier.dart';

/// Wake-me-up alarm for one stop of one run of a train.
class StationAlarm {
  final int id;
  final String train, station;

  /// Date the train left its origin.
  final DateTime journeyDate;

  /// Timetable arrival at [station], before any delay.
  final DateTime scheduled;
  final int minutesBefore, delay;

  /// Notification wording, kept so the alarm can be moved without the UI.
  final String title, body;

  const StationAlarm({
    required this.id,
    required this.train,
    required this.station,
    required this.journeyDate,
    required this.scheduled,
    required this.minutesBefore,
    required this.delay,
    required this.title,
    required this.body,
  });

  DateTime get arrival => scheduled.add(Duration(minutes: delay));
  DateTime get ringAt => arrival.subtract(Duration(minutes: minutesBefore));

  StationAlarm withDelay(int delay) => StationAlarm(
        id: id,
        train: train,
        station: station,
        journeyDate: journeyDate,
        scheduled: scheduled,
        minutesBefore: minutesBefore,
        delay: delay,
        title: title,
        body: body,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'train': train,
        'station': station,
        'date': journeyDate.toIso8601String(),
        'scheduled': scheduled.toIso8601String(),
        'before': minutesBefore,
        'delay': delay,
        'title': title,
        'body': body,
      };

  factory StationAlarm.fromJson(Map<String, dynamic> j) => StationAlarm(
        id: j['id'] as int,
        train: j['train'] as String,
        station: j['station'] as String,
        journeyDate: DateTime.parse(j['date'] as String),
        scheduled: DateTime.parse(j['scheduled'] as String),
        minutesBefore: j['before'] as int,
        delay: j['delay'] as int,
        title: j['title'] as String,
        body: j['body'] as String,
      );
}

/// What happened when an alarm was set.
enum AlarmResult {
  set,

  /// Set, but the phone may ring it a few minutes late.
  inexact,

  /// The ring time has already passed.
  tooLate,

  /// Notifications are not allowed, so nothing was set.
  denied,
}

/// Keeps the user's alarms and hands them to the phone, which rings them even
/// when the app is closed. Where that is not possible (browser, desktop) they
/// ring through [ringing] while the app is open.
class AlarmService extends ChangeNotifier {
  AlarmService({AlarmNotifier? notifier, DateTime Function()? clock})
      : _notifier = notifier ?? AlarmNotifier.forPlatform(),
        _clock = clock ?? DateTime.now;

  /// Alarms that only ring inside the app.
  @visibleForTesting
  AlarmService.inApp({DateTime Function()? clock})
      : _notifier = null,
        _clock = clock ?? DateTime.now;

  static AlarmService instance = AlarmService();

  static const _key = 'station_alarms';

  /// Null when the platform cannot ring alarms in the background.
  final AlarmNotifier? _notifier;
  final DateTime Function() _clock;
  final _ringing = StreamController<StationAlarm>.broadcast();
  List<StationAlarm> _alarms = [];
  Timer? _timer;

  bool get ringsWhenClosed => _notifier != null;

  /// Alarms going off inside the app.
  Stream<StationAlarm> get ringing => _ringing.stream;

  /// Alarms still to ring, soonest first.
  List<StationAlarm> get upcoming =>
      _alarms.where((a) => a.ringAt.isAfter(_clock())).toList()..sort((a, b) => a.ringAt.compareTo(b.ringAt));

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      _alarms = [
        for (final s in prefs.getStringList(_key) ?? const <String>[])
          StationAlarm.fromJson(jsonDecode(s) as Map<String, dynamic>),
      ];
    } catch (_) {
      _alarms = [];
    }
    // Phones have already rung anything past its time. In a browser, a missed
    // alarm is still worth ringing until the train arrives.
    final now = _clock();
    _alarms.removeWhere((a) => !(ringsWhenClosed ? a.ringAt : a.arrival).isAfter(now));
    await _save();
  }

  Future<AlarmResult> add({
    required Train train,
    required Stop stop,
    required DateTime journeyDate,
    required int minutesBefore,
    required int delay,
    required String title,
    required String body,
  }) async {
    final day = DateTime(journeyDate.year, journeyDate.month, journeyDate.day);
    final alarm = StationAlarm(
      id: _clock().millisecondsSinceEpoch ~/ 100 % 0x7fffffff,
      train: train.number,
      station: stop.code,
      journeyDate: day,
      scheduled: day.add(Duration(minutes: stop.arrAbs)),
      minutesBefore: minutesBefore,
      delay: delay,
      title: title,
      body: body,
    );
    if (!alarm.ringAt.isAfter(_clock())) return AlarmResult.tooLate;

    var result = AlarmResult.set;
    final notifier = _notifier;
    if (notifier != null) {
      if (!await notifier.requestPermission()) return AlarmResult.denied;
      // The permission screens take time: the moment may have passed.
      if (!alarm.ringAt.isAfter(_clock())) return AlarmResult.tooLate;
      final exact = await notifier.schedule(alarm, alarm.ringAt);
      if (!exact) result = AlarmResult.inexact;
    }
    // One alarm per station per run: a new one replaces the old.
    for (final old in _alarms
        .where((a) => a.train == alarm.train && a.station == alarm.station && a.journeyDate == day)
        .toList()) {
      await notifier?.cancel(old.id);
      _alarms.remove(old);
    }
    _alarms.add(alarm);
    await _save();
    return result;
  }

  Future<void> remove(StationAlarm alarm) async {
    await _notifier?.cancel(alarm.id);
    _alarms.removeWhere((a) => a.id == alarm.id);
    await _save();
  }

  /// Moves this run's alarms when the user learns the train is late or early.
  Future<void> updateDelay(String train, DateTime journeyDate, int delay) async {
    var changed = false;
    for (final old in upcoming) {
      final sameRun = old.train == train &&
          old.journeyDate == DateTime(journeyDate.year, journeyDate.month, journeyDate.day);
      if (!sameRun || old.delay == delay) continue;
      changed = true;
      final moved = old.withDelay(delay);
      final now = _clock();
      if (!moved.arrival.isAfter(now)) {
        _alarms.removeWhere((a) => a.id == old.id);
        await _notifier?.cancel(old.id);
        continue;
      }
      final i = _alarms.indexWhere((a) => a.id == old.id);
      if (i >= 0) _alarms[i] = moved;
      // Same id, so this replaces the earlier schedule. Ring at once if the
      // new time has just gone by but the train is not there yet.
      final soon = now.add(const Duration(seconds: 3));
      await _notifier?.schedule(moved, moved.ringAt.isAfter(soon) ? moved.ringAt : soon);
    }
    if (changed) await _save();
  }

  Future<void> _save() async {
    if (_notifier == null) {
      _timer?.cancel();
      _timer = _alarms.isEmpty ? null : Timer.periodic(const Duration(seconds: 5), (_) => ringDue());
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [for (final a in _alarms) jsonEncode(a.toJson())]);
  }

  /// Rings, inside the app, every alarm whose time has come.
  @visibleForTesting
  void ringDue() {
    final now = _clock();
    final due = _alarms.where((a) => !a.ringAt.isAfter(now)).toList();
    if (due.isEmpty) return;
    _alarms.removeWhere(due.contains);
    _save();
    due.where((a) => a.arrival.isAfter(now)).forEach(_ringing.add);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ringing.close();
    super.dispose();
  }
}
