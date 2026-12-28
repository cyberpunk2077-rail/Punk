import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'live_run.dart';
import 'rake.dart';
import 'train_line.dart';

export 'live_run.dart' show TrainRun, RunStop, RunState, RunPlace, RunPlaceState, RunPosition, RunPoint, RunPass, placeOnRoute, matchStops, fitDelay;
export 'train_line.dart';
export 'rake.dart';

/// Asks Rail Mate's middle server (website/api/rail.js) for live data from
/// irctc.dev. The app never holds the irctc.dev key: the server does.
///
/// The server's address is set when the app is built:
///   flutter run --dart-define=RAIL_API=http://10.0.2.2:8090/api/rail   (testing)
///   flutter build apk --dart-define=RAIL_API=https://your-site/api/rail  (release)
/// Without it, live features say they are not set up and the app works as before.
class LiveApi {
  LiveApi({String? url, http.Client? client})
      : url = (url ?? const String.fromEnvironment('RAIL_API')).trim(),
        _client = client ?? http.Client();

  final String url;
  final http.Client _client;

  bool get isSetUp => url.isNotEmpty;

  static LiveApi instance = LiveApi();

  Future<Map<String, dynamic>> _get(Map<String, String> query) async {
    if (!isSetUp) throw const LiveApiError(LiveApiProblem.notSetUp);
    final uri = Uri.parse(url).replace(queryParameters: query);
    http.Response? r;
    // A dropped connection is tried once more; answers from the server are not.
    for (var attempt = 0; r == null; attempt++) {
      try {
        r = await _client.get(uri).timeout(const Duration(seconds: 20));
      } catch (_) {
        if (attempt >= 1) throw const LiveApiError(LiveApiProblem.offline);
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      }
    }
    Object? body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw const LiveApiError(LiveApiProblem.unavailable);
    }
    if (r.statusCode != 200 || body is! Map<String, dynamic>) {
      final why = body is Map ? body['error'] : null;
      throw LiveApiError(switch (why) {
        'bad_request' => LiveApiProblem.badRequest,
        'not_found' => LiveApiProblem.notFound,
        'busy' => LiveApiProblem.busy,
        'no_credits' => LiveApiProblem.unavailable,
        _ => LiveApiProblem.unavailable,
      });
    }
    return body;
  }

  Future<PnrStatus> pnr(String pnr) async => PnrStatus.fromJson(await _get({'kind': 'pnr', 'pnr': pnr}));

  Future<StationBoard> station(String code, int hours) async =>
      StationBoard.fromJson(await _get({'kind': 'station', 'code': code, 'hours': '$hours'}));

  /// The run of train [no] that started on [date].
  Future<TrainRun> train(String no, DateTime date) async => TrainRun.fromJson(await _get({
        'kind': 'train',
        'no': no,
        'date': '${date.year}-${'${date.month}'.padLeft(2, '0')}-${'${date.day}'.padLeft(2, '0')}',
      }));

  Future<FareQuote> fare(String train, String from, String to, {bool tatkal = false}) async => FareQuote.fromJson(
      await _get({'kind': 'fare', 'no': train, 'from': from, 'to': to, 'quota': tatkal ? 'TQ' : 'GN'}));

  // Coach order and platforms barely change, and each lookup costs a RailCore
  // request: ask once per train while the app is open.
  final _rakes = <String, Future<Rake>>{};
  final _timetables = <String, Future<Map<String, dynamic>>>{};

  /// Train [no]'s coaches in order from the engine.
  Future<Rake> coach(String no) => _rakes[no] ??= _get({'kind': 'coach', 'no': no})
      .then(Rake.fromJson)
      .catchError((Object e) => throw _forget(_rakes, no, e));

  /// RailCore's timetable for train [no]: one answer, kept, for both of these.
  Future<Map<String, dynamic>> _timetable(String no) => _timetables[no] ??=
      _get({'kind': 'platforms', 'no': no}).catchError((Object e) => throw _forget(_timetables, no, e));

  /// Train [no]'s booked platform at each stop, by station code.
  Future<Map<String, String>> platforms(String no) => _timetable(no).then(platformsFromJson);

  /// Train [no]'s line: every station in order, with the booked time at
  /// those it runs through. Null when RailCore has none.
  Future<List<LinePoint>?> line(String no) => _timetable(no).then(lineFromJson);

  /// A failed lookup is asked again next time, except when there is nothing to find.
  Object _forget(Map<String, Object> saved, String no, Object e) {
    if (e is! LiveApiError || e.problem != LiveApiProblem.notFound) saved.remove(no);
    return e;
  }
}

enum LiveApiProblem { notSetUp, offline, busy, notFound, badRequest, unavailable }

class LiveApiError implements Exception {
  const LiveApiError(this.problem);
  final LiveApiProblem problem;

  /// The text key that explains the problem to the user.
  String get textKey => switch (problem) {
        LiveApiProblem.notSetUp => 'live_not_set_up',
        LiveApiProblem.offline => 'live_offline',
        LiveApiProblem.busy => 'live_busy',
        LiveApiProblem.notFound => 'live_not_found',
        LiveApiProblem.badRequest => 'live_not_found',
        LiveApiProblem.unavailable => 'live_unavailable',
      };

  @override
  String toString() => 'LiveApiError($problem)';
}

String? _text(Object? v) {
  if (v == null) return null;
  final s = '$v'.trim();
  return s.isEmpty || s == 'null' || s == 'N.A' || s == 'NA' ? null : s;
}

int? _int(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}'.replaceAll(RegExp(r'[^\d-]'), ''));

// ---------------- PNR ----------------

/// Broad kinds of booking status, for colours and words.
enum SeatState { confirmed, rac, waiting, cancelled, other }

SeatState seatState(String? status) {
  final s = (status ?? '').toUpperCase();
  if (s.startsWith('CAN') || s.contains('CANCEL')) return SeatState.cancelled;
  if (s.startsWith('RAC')) return SeatState.rac;
  if (RegExp(r'^(GN|PQ|RL|TQ|RS|NO|CK)?WL|WAIT').hasMatch(s)) return SeatState.waiting;
  if (s.startsWith('CNF') || s.contains('CONFIRM') || RegExp(r'^[A-Z]{1,2}\d+/').hasMatch(s)) return SeatState.confirmed;
  return SeatState.other;
}

class PnrPassenger {
  const PnrPassenger({required this.number, this.booking, this.current, this.coach, this.seat, this.berth});
  final int number;
  final String? booking, current, coach, seat, berth;

  /// The status that matters now: the current one, else the booking one.
  String? get status => current ?? booking;
  SeatState get state => seatState(status);

  factory PnrPassenger.fromJson(Map<String, dynamic> j, int index) {
    final raw = _text(j['raw']);
    final parts = raw?.split('/') ?? const <String>[];
    final current = _text(j['currentStatus']) ?? _text(j['status']) ?? (parts.isEmpty ? null : parts.first);
    return PnrPassenger(
      number: _int(j['number']) ?? index + 1,
      booking: _text(j['bookingStatus']),
      current: current,
      coach: _text(j['coach']) ?? (parts.length > 1 ? _text(parts[1]) : null),
      seat: _text(j['seat'] ?? j['berthNumber'] ?? j['seatNumber']) ?? (parts.length > 2 ? _text(parts[2]) : null),
      berth: _text(j['berth'] ?? j['berthType']) ?? (parts.length > 3 ? _text(parts[3]) : null),
    );
  }
}

class PnrStatus {
  const PnrStatus({
    required this.pnr,
    this.trainNumber,
    this.trainName,
    this.from,
    this.to,
    this.fromTime,
    this.journeyDate,
    this.travelClass,
    this.quota,
    required this.chartPrepared,
    required this.passengers,
  });
  final String pnr;
  final String? trainNumber, trainName, from, to, fromTime, journeyDate, travelClass, quota;
  final bool chartPrepared;
  final List<PnrPassenger> passengers;

  factory PnrStatus.fromJson(Map<String, dynamic> j) {
    String? code(Object? v) => v is Map ? _text(v['code']) : _text(v);
    final chart = (_text(j['chartStatus']) ?? '').toLowerCase();
    final list = (j['passengers'] ?? j['passengerList']) as List? ?? const [];
    return PnrStatus(
      pnr: _text(j['pnr']) ?? '',
      trainNumber: _text(j['trainNumber'] ?? j['trainNo']),
      trainName: _text(j['trainName']),
      from: code(j['from'] ?? j['boardingStation']),
      to: code(j['to'] ?? j['destinationStation']),
      fromTime: j['from'] is Map ? _text((j['from'] as Map)['time']) : null,
      journeyDate: _text(j['journeyDate'] ?? j['dateOfJourney'] ?? j['doj']),
      travelClass: _text(j['class'] ?? j['journeyClass']),
      quota: _text(j['quota']),
      chartPrepared: j['chartPrepared'] == true || (chart.contains('prepared') && !chart.contains('not')),
      passengers: [
        for (final (i, p) in list.indexed)
          if (p is Map<String, dynamic>) PnrPassenger.fromJson(p, i),
      ],
    );
  }
}

// ---------------- Live station board ----------------

enum BoardState { onTime, late, starts, ends, cancelled, unknown }

class BoardTime {
  const BoardTime({this.scheduled, this.expected, this.delay = 0, this.state = BoardState.unknown});
  final String? scheduled, expected;
  final int delay;
  final BoardState state;

  factory BoardTime.fromJson(Object? v) {
    if (v is! Map) return const BoardTime();
    final status = (_text(v['status']) ?? '').toUpperCase();
    final delay = _int(v['delayMinutes']) ?? 0;
    return BoardTime(
      scheduled: _text(v['scheduled']),
      expected: _text(v['actualOrEstimated'])?.replaceAll('*', ''),
      delay: delay,
      state: switch (status) {
        'SOURCE' => BoardState.starts,
        'DESTINATION' => BoardState.ends,
        'CANCELLED' => BoardState.cancelled,
        'DELAYED' => BoardState.late,
        'ON_TIME' => delay > 0 ? BoardState.late : BoardState.onTime,
        _ => delay > 0 ? BoardState.late : BoardState.unknown,
      },
    );
  }
}

class BoardTrain {
  const BoardTrain({
    required this.number,
    required this.name,
    this.route,
    this.platform,
    this.platformSure = false,
    this.cancelled = false,
    required this.arrival,
    required this.departure,
  });
  final String number, name;
  final String? route, platform;
  final bool platformSure, cancelled;
  final BoardTime arrival, departure;

  /// The time that is later than planned (or the departure, when neither is):
  /// a train can reach the station late and still leave on time.
  BoardTime get worst {
    if (departure.state == BoardState.ends || departure.scheduled == null) return arrival;
    if (arrival.state == BoardState.starts || arrival.scheduled == null) return departure;
    return arrival.delay > departure.delay ? arrival : departure;
  }

  int get delay => worst.delay;

  factory BoardTrain.fromJson(Map<String, dynamic> j) {
    final pf = j['platform'];
    final pfText = pf is Map ? _text(pf['number']) : _text(pf);
    final arrival = BoardTime.fromJson(j['arrival']), departure = BoardTime.fromJson(j['departure']);
    final cancelled = j['cancelled'] == true ||
        (pfText ?? '').toLowerCase().contains('cancel') ||
        arrival.state == BoardState.cancelled ||
        departure.state == BoardState.cancelled;
    final no = _text(j['trainNo'] ?? j['trainNumber']) ?? '';
    return BoardTrain(
      number: RegExp(r'^\d{1,4}$').hasMatch(no) ? no.padLeft(5, '0') : no,
      name: _text(j['trainName']) ?? '',
      route: _text(j['route']),
      platform: cancelled || pfText == null || !RegExp(r'\d').hasMatch(pfText) ? null : pfText,
      platformSure: pf is Map && pf['isProvisional'] == false,
      cancelled: cancelled,
      arrival: arrival,
      departure: departure,
    );
  }
}

class StationBoard {
  const StationBoard({required this.code, this.name, required this.trains, required this.hours});
  final String code;
  final String? name;
  final List<BoardTrain> trains;
  final int hours;

  factory StationBoard.fromJson(Map<String, dynamic> j) => StationBoard(
        code: _text(j['stationCode']) ?? '',
        name: _text(j['stationName']),
        hours: _int(j['hours']) ?? 2,
        trains: [
          for (final t in (j['trains'] as List? ?? const []))
            if (t is Map<String, dynamic>) BoardTrain.fromJson(t),
        ],
      );
}

// ---------------- Fares ----------------

class FarePart {
  const FarePart(this.key, this.amount);

  /// Text key for the part's name, e.g. 'fare_base'.
  final String key;
  final int amount;
}

class ClassFare {
  const ClassFare({required this.code, this.name, required this.total, required this.parts});
  final String code;
  final String? name;
  final int total;
  final List<FarePart> parts;

  static const _parts = {
    'baseFare': 'fare_base',
    'reservationCharge': 'fare_reservation',
    'superfastCharge': 'fare_superfast',
    'dynamicFare': 'fare_dynamic',
    'cateringCharge': 'fare_catering',
    'gst': 'fare_gst',
  };

  factory ClassFare.fromJson(Map<String, dynamic> j) {
    final b = j['breakup'] is Map ? j['breakup'] as Map : const {};
    return ClassFare(
      code: _text(j['class'] ?? j['classCode']) ?? '',
      name: _text(j['className']),
      total: _int(j['totalFare'] ?? j['total'] ?? j['fare']) ?? 0,
      parts: [
        for (final MapEntry(:key, :value) in _parts.entries)
          if ((_int(b[key]) ?? 0) > 0) FarePart(value, _int(b[key])!),
      ],
    );
  }
}

class FareQuote {
  const FareQuote({this.from, this.to, this.km, required this.classes});
  final String? from, to;
  final int? km;
  final List<ClassFare> classes;

  /// Classes in the usual order, dearest first.
  static const order = ['1A', 'EC', 'EV', '2A', 'FC', '3A', '3E', 'CC', 'SL', '2S'];

  factory FareQuote.fromJson(Map<String, dynamic> j) {
    final list = [
      for (final c in (j['fares'] ?? j['classes']) as List? ?? const [])
        if (c is Map<String, dynamic>) ClassFare.fromJson(c),
    ]..removeWhere((c) => c.code.isEmpty || c.total <= 0);
    int rank(ClassFare c) => order.contains(c.code) ? order.indexOf(c.code) : order.length;
    list.sort((a, b) => rank(a).compareTo(rank(b)));
    return FareQuote(from: _text(j['from']), to: _text(j['to']), km: _int(j['distanceKm']), classes: list);
  }
}
