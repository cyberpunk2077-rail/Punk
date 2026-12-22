/// Core data models for RailMate.
library;

/// Parses "HH:mm" into minutes after midnight.
int? parseHm(String? s) {
  if (s == null || s.isEmpty) return null;
  final p = s.split(':');
  return int.parse(p[0]) * 60 + int.parse(p[1]);
}

/// Formats minutes after midnight (any day) as "HH:mm".
String formatHm(int minutes) {
  final m = minutes % 1440;
  return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
}

String formatDuration(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '${m}m';
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

class Station {
  final String code, name, state;
  final double? lat, lng;
  const Station(this.code, this.name, {this.state = '', this.lat, this.lng});

  bool get hasLocation => lat != null && lng != null;
}

/// One halt of a train. Times are minutes from midnight of the day the train
/// left its origin, so 1500 means 01:00 on day 2.
class Stop {
  final String code;

  /// Arrival (null at the origin) and departure (null at the destination).
  final int? arr, dep;
  final int km;
  final String? platform;
  const Stop(this.code, this.arr, this.dep, this.km, [this.platform]);

  bool get isOrigin => arr == null;
  bool get isDestination => dep == null;

  int get arrAbs => arr ?? dep!;
  int get depAbs => dep ?? arr!;

  /// Journey day the train reaches this stop (1 = day it left the origin).
  int get day => arrAbs ~/ 1440 + 1;
  int get haltMinutes => depAbs - arrAbs;
}

/// One leg (single train) inside a multi-train connecting journey.
class JourneyLeg {
  final Train train;
  final Stop from;
  final Stop to;

  /// Waiting time in minutes at [from] before boarding this leg (0 for the first leg).
  final int waitBefore;

  const JourneyLeg({
    required this.train,
    required this.from,
    required this.to,
    this.waitBefore = 0,
  });

  int get duration => to.arrAbs - from.depAbs;
  int get km => to.km - from.km;
}

/// A connecting journey consisting of 2 to 4 legs (1 to 3 train changes).
class ConnectingJourney {
  final List<JourneyLeg> legs;
  final int totalMinutes;
  final int totalWaitMinutes;
  final int totalKm;

  const ConnectingJourney({
    required this.legs,
    required this.totalMinutes,
    required this.totalWaitMinutes,
    required this.totalKm,
  });

  int get changes => legs.length - 1;
  Stop get origin => legs.first.from;
  Stop get destination => legs.last.to;
  int get departClock => origin.depAbs % 1440;
  int get arriveClock => (departClock + totalMinutes) % 1440;
  int get dayShift => (departClock + totalMinutes) ~/ 1440;
}

/// A non-stopping intermediate station (cabin, hut, yard, halt, small station)
/// that a train passes through between two scheduled stops.
class PassingStop {
  final String code;
  final String name;

  const PassingStop(this.code, this.name);

  /// Short category tag for small/operational stations (e.g. Cabin, Hut, Yard, Halt).
  String? get tag {
    final up = name.toUpperCase();
    if (up.contains('CABIN')) return 'Cabin';
    if (up.contains('HUT')) return 'Hut';
    if (up.contains('YARD')) return 'Yard';
    if (up.contains('BLOCK')) return 'Block';
    if (up.contains('HALT')) return 'Halt';
    return null;
  }
}

/// Indian Railways train numbers have five digits; some sources drop the
/// leading zeros (1011 for 01011). Returns the five-digit form.
String padTrainNumber(String number) {
  final n = number.trim();
  if (n.length >= 5 || n.isEmpty || n.codeUnits.any((c) => c < 0x30 || c > 0x39)) return n;
  return n.padLeft(5, '0');
}

class Train {
  final String number, name, type;

  /// ISO weekdays (1 = Monday … 7 = Sunday) the train leaves its origin.
  /// Empty means daily; null means the data does not say.
  final List<int>? days;

  /// When [days] is unknown: how many days a week it runs (e.g. 1 = weekly).
  final int? perWeek;
  final List<String> classes;

  /// True when [classes] are only the usual ones for this type of train.
  final bool classesTypical;

  /// Where running days or classes came from when not from the main data:
  /// 'wikipedia' or 'open' (the open dataset).
  final String? infoSource;
  final bool heritage;
  final String? about;
  final List<Stop> stops;

  const Train({
    required this.number,
    required this.name,
    required this.type,
    required this.stops,
    this.days,
    this.perWeek,
    this.classes = const [],
    this.classesTypical = false,
    this.infoSource,
    this.heritage = false,
    this.about,
  });

  Stop get origin => stops.first;

  /// Rajdhani trains, including those the source data lists as Superfast.
  bool get isRajdhani => type == 'Rajdhani' || name.toLowerCase().contains('rajdhani');
  Stop get destination => stops.last;
  int get totalKm => destination.km;
  int get durationMinutes => destination.arrAbs - origin.depAbs;

  bool get daysKnown => days != null;
  bool runsOn(int weekday) => days == null || days!.isEmpty || days!.contains(weekday);

  int indexOf(String code) => stops.indexWhere((s) => s.code == code);

  static const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  String get runDaysLabel {
    if (days == null) return 'Days n/a';
    if (days!.isEmpty || days!.length == 7) return 'Daily';
    return List.generate(7, (i) => days!.contains(i + 1) ? _dayLetters[i] : '·').join(' ');
  }
}

enum ExceptionKind { cancelled, rescheduled, diverted, shortTerminated }

extension ExceptionKindX on ExceptionKind {
  String get label => switch (this) {
        ExceptionKind.cancelled => 'Cancelled',
        ExceptionKind.rescheduled => 'Rescheduled',
        ExceptionKind.diverted => 'Diverted',
        ExceptionKind.shortTerminated => 'Short Terminated',
      };

  static ExceptionKind parse(String s) =>
      ExceptionKind.values.firstWhere((k) => k.label == s);
}

class TrainException {
  final String trainNumber;
  final ExceptionKind kind;
  final DateTime date;
  final String detail;
  final bool demo;
  const TrainException(this.trainNumber, this.kind, this.date, this.detail, this.demo);
}

/// A train that runs from one station to another, as found by a search.
class Connection {
  final Train train;
  final Stop from, to;
  const Connection(this.train, this.from, this.to);
  int get duration => to.arrAbs - from.depAbs;
  int get km => to.km - from.km;
}
