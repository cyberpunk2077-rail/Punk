import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../header_colours.dart';
import '../l10n/l10n.dart' show languageFromDevice;
import '../models/models.dart';
import '../services/delay_feed_service.dart';

/// Where train data comes from. [AssetRailDataSource] reads the bundled files;
/// a network implementation backed by a licensed API can replace it.
abstract class RailDataSource {
  Future<RailDataset> load();
}

class RailDataset {
  final Map<String, dynamic> meta;
  final List<Station> stations;
  final List<Train> trains;
  final List<TrainException> exceptions;

  /// Current station code → code used in the data (e.g. PRYJ → ALD).
  final Map<String, String> aliases;

  /// Non-stopping intermediate stations indexed by canonical unordered pair
  /// "A>B" (where A < B). Reverse pairs are read in reverse order.
  final Map<String, List<PassingStop>> passingCorridors;

  const RailDataset(
    this.meta,
    this.stations,
    this.trains,
    this.exceptions,
    this.aliases, {
    this.passingCorridors = const {},
  });
}

/// Loads `trains.json` (made by tool/convert_csv.py) plus `overlay.json`
/// (coordinates, nicer names, heritage notes, notices) and optional
/// `passing_stops.json` (non-stopping intermediate cabins/huts/yards/halts).
class AssetRailDataSource implements RailDataSource {
  const AssetRailDataSource({
    this.trainsPath = 'assets/data/trains.json',
    this.overlayPath = 'assets/data/overlay.json',
    this.passingPath = 'assets/data/passing_stops.json',
    this.infoPath = 'assets/data/train_info.json',
  });
  final String trainsPath, overlayPath, passingPath, infoPath;

  @override
  Future<RailDataset> load() async {
    final trains = await rootBundle.loadString(trainsPath);
    final overlay = await rootBundle.loadString(overlayPath);
    String passing = '';
    try {
      passing = await rootBundle.loadString(passingPath);
    } catch (_) {
      // Optional asset; app continues cleanly if not present.
    }
    String info = '';
    try {
      info = await rootBundle.loadString(infoPath); // made by tool/build_train_info.py
    } catch (_) {
      // Optional: running days and classes then come from overlay.json only.
    }
    final today = DateTime.now();
    // Decoding JSON is done off the UI thread where supported.
    return compute(_parse, (trains, overlay, passing, info, DateTime(today.year, today.month, today.day)));
  }
}

RailDataset _parse((String, String, String, String, DateTime) input) {
  final (trainsJson, overlayJson, passingJson, infoJson, today) = input;
  // Fills running days and classes the overlay lacks (overlay always wins).
  final infoTrains = infoJson.isEmpty
      ? const <String, dynamic>{}
      : <String, dynamic>{
          for (final e in ((jsonDecode(infoJson) as Map<String, dynamic>)['trains'] as Map).entries)
            padTrainNumber(e.key as String): e.value,
        };
  final raw = jsonDecode(trainsJson) as Map<String, dynamic>;
  final ov = jsonDecode(overlayJson) as Map<String, dynamic>;
  final ovStations = (ov['stations'] as Map?)?.cast<String, dynamic>() ?? const {};
  final ovTrains = <String, dynamic>{
    for (final e in ((ov['trains'] as Map?)?.cast<String, dynamic>() ?? const {}).entries)
      padTrainNumber(e.key): e.value,
  };

  final stations = <Station>[];
  for (final s in raw['stations'] as List) {
    final code = s[0] as String;
    final extra = ovStations[code] as Map<String, dynamic>?;
    stations.add(Station(
      code,
      (extra?['name'] as String?) ?? s[1] as String,
      state: (extra?['state'] as String?) ?? '',
      lat: (extra?['lat'] as num?)?.toDouble(),
      lng: (extra?['lng'] as num?)?.toDouble(),
    ));
  }

  final trains = <Train>[];
  for (final t in raw['trains'] as List) {
    final number = padTrainNumber(t[0] as String);
    final flat = (t[3] as List).cast<int>();
    final stops = <Stop>[
      for (var i = 0; i < flat.length; i += 4)
        Stop(
          stations[flat[i]].code,
          flat[i + 1] < 0 ? null : flat[i + 1],
          flat[i + 2] < 0 ? null : flat[i + 2],
          flat[i + 3],
        ),
    ];
    final extra = ovTrains[number] as Map<String, dynamic>?;
    final info = infoTrains[number] as Map<String, dynamic>?;
    final ovDays = (extra?['days'] as List?)?.cast<int>();
    final ovClasses = (extra?['classes'] as List?)?.cast<String>();
    final useInfoClasses = (ovClasses == null || ovClasses.isEmpty) && info?['c'] != null;
    trains.add(Train(
      number: number,
      name: (extra?['name'] as String?) ?? t[1] as String,
      type: (extra?['type'] as String?) ?? t[2] as String,
      stops: stops,
      days: ovDays ?? (info?['d'] as List?)?.cast<int>(),
      perWeek: ovDays == null ? (info?['w'] as int?) : null,
      classes: useInfoClasses ? (info!['c'] as List).cast<String>() : ovClasses ?? const [],
      classesTypical: useInfoClasses && info!['ct'] == 1,
      infoSource: info?['src'] as String?,
      heritage: extra?['heritage'] as bool? ?? false,
      about: extra?['about'] as String?,
    ));
  }

  final exceptions = [
    for (final e in (ov['exceptions'] as List? ?? const []))
      TrainException(
        padTrainNumber(e['train'] as String),
        ExceptionKindX.parse(e['kind'] as String),
        today.add(Duration(days: e['dayOffset'] as int)),
        e['detail'] as String,
        e['demo'] as bool? ?? false,
      ),
  ];

  final passingCorridors = <String, List<PassingStop>>{};
  if (passingJson.isNotEmpty) {
    final pRaw = jsonDecode(passingJson) as Map<String, dynamic>;
    final pStations = <PassingStop>[
      for (final s in (pRaw['stations'] as List))
        PassingStop((s as List)[0] as String, s[1] as String),
    ];
    final pCorridors = (pRaw['corridors'] as Map).cast<String, dynamic>();
    for (final entry in pCorridors.entries) {
      final rawIds = entry.value as List;
      passingCorridors[entry.key] = [
        for (final id in rawIds) pStations[(id as num).toInt()],
      ];
    }
  }

  return RailDataset(
    raw['meta'] as Map<String, dynamic>,
    stations,
    trains,
    exceptions,
    (ov['aliases'] as Map?)?.cast<String, String>() ?? const {},
    passingCorridors: passingCorridors,
  );
}

class RailRepository extends ChangeNotifier {
  RailRepository(this.source);
  final RailDataSource source;

  static const searchLimit = 80;

  late RailDataset _data;
  final Map<String, Station> _stationByCode = {};
  final Map<String, Train> _trainByNumber = {};

  /// Station code → every (train, stop index) calling there.
  final Map<String, List<(Train, int)>> _calls = {};

  /// Station code → how many long-distance trains (200 km or more) stop there.
  final Map<String, int> _longCalls = {};
  final Map<String, List<(Station, int)>> _nearbyCache = {};
  late SharedPreferences _prefs;

  // Search keys, lower-cased once at start-up so typing stays instant.
  late final List<String> _trainNameKeys;
  late final List<String> _stationCodeKeys, _stationNameKeys, _stationStateKeys;
  late final List<int> _stationBusy;
  late final List<Station> _busiest;

  // Names in the app language (none for English), and their search keys.
  Map<String, String> _locStation = const {}, _locTrain = const {};
  List<String>? _stationLocKeys, _trainLocKeys;
  String _namesLang = 'en', _wantNames = 'en';

  /// Fires only when the theme or language changes. The app shell listens to
  /// this instead of the repository, so saving a recent search or a favourite
  /// does not rebuild the whole MaterialApp.
  Listenable get settings => _settings;
  final _settings = _Signal();

  Map<String, dynamic> get meta => _data.meta;
  List<Station> get stations => _data.stations;
  List<Train> get trains => _data.trains;
  List<TrainException> get exceptions => _data.exceptions;
  List<Train> get heritageTrains => trains.where((t) => t.heritage).toList();

  /// Optional live delay & cancellation feed (hosted on Supabase Storage / Render).
  /// Enabled automatically when `--dart-define=DELAYS_URL=...` is passed.
  final DelayFeedService delayFeed = DelayFeedService();

  int? liveDelayFor(String number) => delayFeed.delayFor(number);
  bool isLiveCancelled(String number) => delayFeed.isCancelled(number);

  Future<void> init() async {
    _data = await source.load();
    for (final s in _data.stations) {
      _stationByCode[s.code] = s;
    }
    for (final t in _data.trains) {
      _trainByNumber[t.number] = t;
      final long = t.totalKm >= 200;
      for (var i = 0; i < t.stops.length; i++) {
        final code = t.stops[i].code;
        (_calls[code] ??= []).add((t, i));
        if (long) _longCalls[code] = (_longCalls[code] ?? 0) + 1;
      }
    }
    _trainNameKeys = [for (final t in trains) normalizeName(t.name)];
    _stationCodeKeys = [for (final s in stations) s.code.toLowerCase()];
    _stationNameKeys = [for (final s in stations) normalizeName(s.name)];
    _stationStateKeys = [for (final s in stations) s.state.toLowerCase()];
    _stationBusy = [for (final s in stations) _calls[s.code]?.length ?? 0];
    final order = List<int>.generate(stations.length, (i) => i)
      ..sort((a, b) => _stationBusy[b].compareTo(_stationBusy[a]));
    _busiest = [for (final i in order) stations[i]];
    _prefs = await SharedPreferences.getInstance();
    await _padSavedNumbers();
    await _loadNames(language);
    // Fetch live delays in the background without blocking startup.
    if (delayFeed.isConfigured) {
      delayFeed.refresh().then((ok) {
        if (ok) notifyListeners();
      });
    }
  }

  /// Loads station and train names in [lang] (built by tool/build_names.py).
  Future<void> _loadNames(String lang) async {
    _wantNames = lang;
    if (lang == _namesLang) return;
    Map<String, String> st = const {}, tr = const {};
    if (lang != 'en') {
      try {
        final raw = await rootBundle.loadString('assets/data/names/$lang.json', cache: false);
        (st, tr) = await compute(_parseNames, raw);
      } catch (_) {
        // No names for this language: English names are shown instead.
      }
    }
    if (_wantNames != lang) return; // the user already picked another language
    _namesLang = lang;
    _locStation = st;
    _locTrain = tr;
    _stationLocKeys = st.isEmpty ? null : [for (final s in stations) normalizeName(st[s.code] ?? '')];
    _trainLocKeys = tr.isEmpty ? null : [for (final t in trains) normalizeName(tr[t.number] ?? '')];
  }

  String _resolve(String code) => _data.aliases[code.toUpperCase()] ?? code.toUpperCase();

  Station? station(String code) => _stationByCode[_resolve(code)];
  /// Station name in the app language.
  String stationName(String code) {
    final s = station(code);
    return s == null ? code : stationTitle(s);
  }

  String stationTitle(Station s) => _locStation[s.code] ?? s.name;

  /// Train name in the app language.
  String trainName(Train t) => _locTrain[t.number] ?? t.name;

  /// True when names are shown in a language other than English.
  bool get localNames => _locStation.isNotEmpty;
  /// Accepts the number with or without leading zeros (1011 or 01011).
  Train? train(String number) => _trainByNumber[padTrainNumber(number)];
  int trainCountAt(String code) => _calls[_resolve(code)]?.length ?? 0;

  /// Non-stopping intermediate stations (cabins, huts, yards, halts) between
  /// two consecutive stops [fromCode] and [toCode]. Supports both directions.
  List<PassingStop> passingBetween(String fromCode, String toCode) {
    final a = fromCode.toUpperCase();
    final b = toCode.toUpperCase();
    if (a == b) return const [];
    final forward = a.compareTo(b) < 0;
    final key = forward ? '$a>$b' : '$b>$a';
    final list = _data.passingCorridors[key];
    if (list == null || list.isEmpty) return const [];
    return forward ? list : list.reversed.toList(growable: false);
  }

  // ---------- Search ----------

  /// Stations by code (current or old), name or state; busiest first within each rank.
  List<Station> searchStations(String query, {int limit = searchLimit}) {
    final q = normalizeName(query);
    if (q.isEmpty) return _busiest.take(limit).toList();
    final alias = _data.aliases[q.toUpperCase()]?.toLowerCase();
    final loc = _stationLocKeys;
    final exact = <int>[], starts = <int>[], contains = <int>[];
    for (var i = 0; i < stations.length; i++) {
      final code = _stationCodeKeys[i], name = _stationNameKeys[i];
      final local = loc?[i] ?? '';
      if (code == q || code == alias || local == q) {
        exact.add(i);
      } else if (code.startsWith(q) || name.startsWith(q) || local.startsWith(q)) {
        starts.add(i);
      } else if (name.contains(q) || local.contains(q) || _stationStateKeys[i].contains(q)) {
        contains.add(i);
      }
    }
    int busy(int a, int b) => _stationBusy[b].compareTo(_stationBusy[a]);
    starts.sort(busy);
    contains.sort(busy);
    return [for (final i in [...exact, ...starts, ...contains].take(limit)) stations[i]];
  }

  static final _digits = RegExp(r'^\d+$');
  static String _withoutZeros(String n) => n.replaceFirst(RegExp(r'^0+'), '');

  /// Saved trains from before numbers were padded (1011) become 01011.
  Future<void> _padSavedNumbers() async {
    for (final key in const [_favKey, _recentKey]) {
      final list = _prefs.getStringList(key);
      if (list == null) continue;
      final padded = [for (final n in list) padTrainNumber(n)];
      final unique = padded.toSet().toList();
      if (unique.length != list.length || unique.indexed.any((e) => e.$2 != list[e.$1])) {
        await _prefs.setStringList(key, unique);
      }
    }
  }

  /// Trains by number, name, or a station on the route (3+ letters).
  List<Train> searchTrains(String query, {int limit = searchLimit}) {
    final q = normalizeName(query);
    if (q.isEmpty) return trains.take(limit).toList();
    final byNumber = <Train>[], byName = <Train>[];
    final numeric = _digits.hasMatch(q);
    final loc = _trainLocKeys;
    for (var i = 0; i < trains.length; i++) {
      final t = trains[i];
      // "1011" finds 01011: also match the number without its leading zeros.
      if (t.number.startsWith(q) || (t.number.startsWith('0') && _withoutZeros(t.number).startsWith(q))) {
        byNumber.add(t);
        if (numeric && byNumber.length >= limit) break;
      } else if (!numeric && (_trainNameKeys[i].contains(q) || (loc != null && loc[i].contains(q)))) {
        byName.add(t);
      }
    }
    final out = [...byNumber, ...byName];
    // Indic letters are about one sound each, so two already narrow it down.
    final minLen = q.codeUnits.any((c) => c > 0x7f) ? 2 : 3;
    if (out.length < limit && q.length >= minLen && !numeric) {
      final seen = out.toSet();
      for (final s in searchStations(q, limit: 3)) {
        for (final (t, _) in _calls[s.code] ?? const <(Train, int)>[]) {
          if (seen.add(t)) out.add(t);
        }
      }
    }
    return out.take(limit).toList();
  }

  // ---------- Nearby stations ----------

  /// How far around a station to look for other main stations of the city.
  static const nearbyKm = 25;

  /// A nearby station must be a stop for at least this many long-distance
  /// trains, so suburban halts and small stops are left out.
  static const nearbyMinTrains = 30;

  /// Main stations within [nearbyKm] of [code], nearest first, with distance
  /// in km. Empty when the station's position is unknown.
  List<(Station, int)> nearbyStations(String code) {
    final s = station(code);
    if (s == null || s.lat == null || s.lng == null) return const [];
    return _nearbyCache[s.code] ??= () {
      final out = <(Station, double)>[];
      for (final o in stations) {
        if (o.code == s.code || o.lat == null || o.lng == null) continue;
        if ((_longCalls[o.code] ?? 0) < nearbyMinTrains) continue;
        final d = distanceKm(s, o);
        if (d <= nearbyKm) out.add((o, d));
      }
      out.sort((a, b) => a.$2.compareTo(b.$2));
      return [for (final (o, d) in out) (o, d.round())];
    }();
  }

  /// Straight-line distance in km between two stations that both have positions.
  static double distanceKm(Station a, Station b) {
    const r = 6371.0, rad = math.pi / 180;
    final dLat = (b.lat! - a.lat!) * rad, dLng = (b.lng! - a.lng!) * rad;
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(a.lat! * rad) * math.cos(b.lat! * rad) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Like [trainsBetween], but also from stations near [fromCode] and to
  /// stations near [toCode] (e.g. Hazrat Nizamuddin for New Delhi). Each train
  /// appears once, preferring the stations the user picked, then the nearest.
  /// When the two picked stations are themselves close, only they are used.
  List<Connection> trainsBetweenNearby(String fromCode, String toCode, {DateTime? date}) {
    final from = station(fromCode), to = station(toCode);
    if (from == null || to == null) return trainsBetween(fromCode, toCode, date: date);
    if (from.lat != null && to.lat != null && from.lng != null && to.lng != null &&
        distanceKm(from, to) <= nearbyKm) {
      return trainsBetween(fromCode, toCode, date: date);
    }
    final fromCodes = [from.code, for (final (s, _) in nearbyStations(from.code)) s.code];
    final toCodes = [to.code, for (final (s, _) in nearbyStations(to.code)) s.code];
    // A station near both ends would turn a city into its own neighbour.
    fromCodes.removeWhere((c) => c != from.code && toCodes.contains(c));
    toCodes.removeWhere((c) => c != to.code && fromCodes.contains(c));

    final seen = <Train>{};
    final out = <Connection>[];
    for (final f in fromCodes) {
      for (final (t, i) in _calls[f] ?? const <(Train, int)>[]) {
        if (seen.contains(t)) continue;
        final stop = t.stops[i];
        if (date != null && !_runsFrom(t, stop, date)) continue;
        for (final c in toCodes) {
          final j = t.indexOf(c);
          if (j > i) {
            seen.add(t);
            out.add(Connection(t, stop, t.stops[j]));
            break;
          }
        }
      }
    }
    out.sort((a, b) => (a.from.depAbs % 1440).compareTo(b.from.depAbs % 1440));
    return out;
  }

  /// Whether [t] leaves [stop] on [date] (its origin may be a day or more earlier).
  bool _runsFrom(Train t, Stop stop, DateTime date) {
    final originDate = date.subtract(Duration(days: stop.depAbs ~/ 1440));
    return t.runsOn(originDate.weekday);
  }

  /// Trains that stop at [fromCode] and later at [toCode].
  /// With [date], drops trains whose known run days exclude that date.
  List<Connection> trainsBetween(String fromCode, String toCode, {DateTime? date}) {
    final from = _resolve(fromCode), to = _resolve(toCode);
    final out = <Connection>[];
    for (final (t, i) in _calls[from] ?? const <(Train, int)>[]) {
      final j = t.indexOf(to);
      if (j <= i) continue;
      final stop = t.stops[i];
      if (date != null && !_runsFrom(t, stop, date)) continue;
      out.add(Connection(t, stop, t.stops[j]));
    }
    out.sort((a, b) => (a.from.depAbs % 1440).compareTo(b.from.depAbs % 1440));
    return out;
  }

  /// Multi-train connecting journeys from [fromCode] to [toCode] allowing up to
  /// [maxChanges] transfers (default 3 = up to 4 trains).
  ///
  /// Uses a pruned priority-queue (Dijkstra) search ordered by total journey
  /// time (travel + all waiting times), returning the fastest [limit] unique
  /// journeys strictly sorted by [ConnectingJourney.totalMinutes] ascending.
  List<ConnectingJourney> connectingTrains(
    String fromCode,
    String toCode, {
    DateTime? date,
    bool includeNearby = true,
    int maxChanges = 3,
    int limit = 15,
    int minWait = 30,
    int maxWait = 360,
  }) {
    final fromSt = station(fromCode);
    final toSt = station(toCode);
    if (fromSt == null || toSt == null || fromSt.code == toSt.code) return const [];

    final fromCodes = includeNearby
        ? [fromSt.code, for (final (s, _) in nearbyStations(fromSt.code)) s.code]
        : [fromSt.code];
    final toCodes = includeNearby
        ? [toSt.code, for (final (s, _) in nearbyStations(toSt.code)) s.code]
        : [toSt.code];
    if (includeNearby) {
      fromCodes.removeWhere((c) => c != fromSt.code && toCodes.contains(c));
      toCodes.removeWhere((c) => c != toSt.code && fromCodes.contains(c));
    }
    final toSet = toCodes.toSet();

    final double? straightKm = (fromSt.hasLocation && toSt.hasLocation)
        ? distanceKm(fromSt, toSt)
        : null;
    final int maxTotalKm = straightKm != null
        ? (straightKm * 2.2).round().clamp(300, 4500)
        : 4500;

    int busyness(String code) => _calls[code]?.length ?? 0;

    final heap = <_PathState>[];
    void push(_PathState s) {
      heap.add(s);
      var i = heap.length - 1;
      while (i > 0) {
        final p = (i - 1) >> 1;
        if (heap[p].totalMin <= heap[i].totalMin) break;
        final tmp = heap[p];
        heap[p] = heap[i];
        heap[i] = tmp;
        i = p;
      }
    }

    _PathState pop() {
      final top = heap.first;
      final last = heap.removeLast();
      if (heap.isNotEmpty) {
        heap[0] = last;
        var i = 0;
        while (true) {
          final l = i * 2 + 1, r = l + 1;
          var best = i;
          if (l < heap.length && heap[l].totalMin < heap[best].totalMin) best = l;
          if (r < heap.length && heap[r].totalMin < heap[best].totalMin) best = r;
          if (best == i) break;
          final tmp = heap[i];
          heap[i] = heap[best];
          heap[best] = tmp;
          i = best;
        }
      }
      return top;
    }

    final results = <ConnectingJourney>[];
    final seenSignatures = <String>{};
    final visits = <String, int>{};

    // Seed initial legs from origin station(s).
    for (final f in fromCodes) {
      final calls = _calls[f];
      if (calls == null) continue;
      for (final (t, i) in calls) {
        final stop = t.stops[i];
        if (stop.dep == null) continue;
        if (date != null && !_runsFrom(t, stop, date)) continue;

        var reachesDest = false;
        for (var j = i + 1; j < t.stops.length; j++) {
          if (toSet.contains(t.stops[j].code)) {
            reachesDest = true;
            break;
          }
        }
        if (reachesDest) continue;

        final hubs = <int>[];
        for (var j = i + 1; j < t.stops.length; j++) {
          final hs = t.stops[j];
          final legKm = hs.km - stop.km;
          if (legKm <= 0 || legKm > maxTotalKm) continue;
          if (busyness(hs.code) >= 8 || j == t.stops.length - 1) {
            hubs.add(j);
          }
        }
        hubs.sort((a, b) => busyness(t.stops[b].code).compareTo(busyness(t.stops[a].code)));
        for (final j in hubs.take(12)) {
          final hs = t.stops[j];
          final legDur = hs.arrAbs - stop.depAbs;
          if (legDur <= 0) continue;
          push(_PathState(
            station: hs.code,
            arrClock: hs.arrAbs % 1440,
            totalMin: legDur,
            totalWait: 0,
            totalKm: hs.km - stop.km,
            legs: [JourneyLeg(train: t, from: stop, to: hs)],
            usedTrains: {t.number},
            visited: {f, hs.code},
          ));
        }
      }
    }

    var expansions = 0;
    const maxExpansions = 1800;
    final poolLimit = limit * 2;
    var worstInPool = 1 << 30;

    while (heap.isNotEmpty && expansions < maxExpansions) {
      final cur = pop();
      if (results.length >= poolLimit && cur.totalMin >= worstInPool) break;
      final changesUsed = cur.legs.length;
      if (changesUsed > maxChanges) continue;

      final vKey = '${cur.station}|$changesUsed';
      final vCount = visits[vKey] ?? 0;
      if (vCount >= 3) continue;
      visits[vKey] = vCount + 1;
      expansions++;

      final calls = _calls[cur.station];
      if (calls == null) continue;

      final validNext = <(Train, int, int)>[];
      for (final (t, i) in calls) {
        if (cur.usedTrains.contains(t.number)) continue;
        final stop = t.stops[i];
        if (stop.dep == null) continue;
        final depClock = stop.depAbs % 1440;
        final wait = (depClock - cur.arrClock + 1440) % 1440;
        if (wait < minWait || wait > maxWait) continue;
        if (date != null) {
          final totalElapsed = cur.legs.first.from.depAbs % 1440 + cur.totalMin + wait;
          final transferDate = date.add(Duration(days: totalElapsed ~/ 1440));
          if (!_runsFrom(t, stop, transferDate)) continue;
        }
        validNext.add((t, i, wait));
      }
      validNext.sort((a, b) => a.$3.compareTo(b.$3));

      final takeCount = validNext.length < 40 ? validNext.length : 40;
      for (var vi = 0; vi < takeCount; vi++) {
        final (t, i, wait) = validNext[vi];
        final board = t.stops[i];

        for (var j = i + 1; j < t.stops.length; j++) {
          final dst = t.stops[j];
          if (!toSet.contains(dst.code)) continue;
          final legDur = dst.arrAbs - board.depAbs;
          final legKm = dst.km - board.km;
          final totalKm = cur.totalKm + legKm;
          if (legDur <= 0 || legKm < 0 || totalKm > maxTotalKm) break;

          final totalMin = cur.totalMin + wait + legDur;
          if (results.length >= poolLimit && totalMin >= worstInPool) break;

          final newLegs = [...cur.legs, JourneyLeg(train: t, from: board, to: dst, waitBefore: wait)];
          final sig = newLegs.map((l) => l.train.number).join('>');
          if (seenSignatures.add(sig)) {
            results.add(ConnectingJourney(
              legs: newLegs,
              totalMinutes: totalMin,
              totalWaitMinutes: cur.totalWait + wait,
              totalKm: totalKm,
            ));
            if (results.length >= poolLimit) {
              results.sort((a, b) => a.totalMinutes.compareTo(b.totalMinutes));
              worstInPool = results[poolLimit - 1].totalMinutes;
            }
          }
          break;
        }

        if (changesUsed < maxChanges) {
          final nextHubs = <int>[];
          for (var j = i + 1; j < t.stops.length; j++) {
            final hs = t.stops[j];
            if (cur.visited.contains(hs.code) || toSet.contains(hs.code)) continue;
            final legKm = hs.km - board.km;
            if (legKm <= 0 || cur.totalKm + legKm > maxTotalKm) continue;
            if (busyness(hs.code) >= 20) nextHubs.add(j);
          }
          nextHubs.sort((a, b) => busyness(t.stops[b].code).compareTo(busyness(t.stops[a].code)));
          for (final j in nextHubs.take(6)) {
            final hs = t.stops[j];
            final legDur = hs.arrAbs - board.depAbs;
            if (legDur <= 0) continue;
            final totalMin = cur.totalMin + wait + legDur;
            if (results.length >= poolLimit && totalMin >= worstInPool) continue;
            push(_PathState(
              station: hs.code,
              arrClock: hs.arrAbs % 1440,
              totalMin: totalMin,
              totalWait: cur.totalWait + wait,
              totalKm: cur.totalKm + (hs.km - board.km),
              legs: [...cur.legs, JourneyLeg(train: t, from: board, to: hs, waitBefore: wait)],
              usedTrains: {...cur.usedTrains, t.number},
              visited: {...cur.visited, hs.code},
            ));
          }
        }
      }
    }

    results.sort((a, b) => a.totalMinutes.compareTo(b.totalMinutes));
    return results.take(limit).toList();
  }

  /// Every train calling at [code], with its stop there, sorted by clock time.
  List<(Train, Stop)> stationTimetable(String code) {
    final out = [
      for (final (t, i) in _calls[_resolve(code)] ?? const <(Train, int)>[]) (t, t.stops[i]),
    ];
    out.sort((a, b) => (a.$2.arrAbs % 1440).compareTo(b.$2.arrAbs % 1440));
    return out;
  }

  List<TrainException> exceptionsFor(String number) =>
      exceptions.where((e) => e.trainNumber == number).toList();

  // ---------- Language ----------

  static const _langKey = 'language';

  /// True once the user has explicitly selected a language in the app.
  bool get hasChosenLanguage => _prefs.containsKey(_langKey);

  /// App language code, e.g. 'hi'. Until the user picks one, follows the device.
  String get language =>
      _prefs.getString(_langKey) ??
      languageFromDevice(WidgetsBinding.instance.platformDispatcher.locale);

  /// Switches the app text at once; station and train names follow as soon
  /// as their file is read.
  Future<void> setLanguage(String code) async {
    await _prefs.setString(_langKey, code);
    _settings.ping();
    notifyListeners();
    await _loadNames(code);
    if (language == code) notifyListeners();
  }

  // ---------- Appearance ----------

  static const _themeKey = 'theme_mode';

  ThemeMode get themeMode => ThemeMode.values.firstWhere(
        (m) => m.name == _prefs.getString(_themeKey),
        orElse: () => ThemeMode.system,
      );

  Future<void> setThemeMode(ThemeMode mode) async {
    await _prefs.setString(_themeKey, mode.name);
    _settings.ping();
    notifyListeners();
  }

  static const _headerKey = 'header_colour';

  /// The home page's top tile colour, picked on the More screen.
  HeaderColour get headerColour => headerColours.firstWhere(
        (c) => c.id == _prefs.getString(_headerKey),
        orElse: () => headerColours.first,
      );

  Future<void> setHeaderColour(HeaderColour c) async {
    await _prefs.setString(_headerKey, c.id);
    notifyListeners();
  }

  // ---------- PNR ----------

  static const _pnrKey = 'recent_pnrs';

  /// PNRs checked on this phone, newest first (kept only here).
  List<String> get recentPnrs => _prefs.getStringList(_pnrKey) ?? const [];

  Future<void> addRecentPnr(String pnr) async {
    await _prefs.setStringList(_pnrKey, [pnr, ...recentPnrs.where((p) => p != pnr)].take(5).toList());
    notifyListeners();
  }

  Future<void> clearRecentPnrs() async {
    await _prefs.remove(_pnrKey);
    notifyListeners();
  }

  // ---------- Train search ----------

  static const _nearbyKey = 'include_nearby';

  /// Whether train searches also use other main stations nearby (default on).
  bool get includeNearby => _prefs.getBool(_nearbyKey) ?? true;

  Future<void> setIncludeNearby(bool on) async {
    await _prefs.setBool(_nearbyKey, on);
    notifyListeners();
  }

  // ---------- Favourites & recents ----------

  static const _favKey = 'favourites', _recentKey = 'recent_trains';

  List<String> get favourites => _prefs.getStringList(_favKey) ?? const [];
  bool isFavourite(String number) => favourites.contains(padTrainNumber(number));

  Future<void> toggleFavourite(String number) async {
    number = padTrainNumber(number);
    final f = [...favourites];
    f.contains(number) ? f.remove(number) : f.insert(0, number);
    await _prefs.setStringList(_favKey, f);
    notifyListeners();
  }

  List<String> get recents => _prefs.getStringList(_recentKey) ?? const [];

  Future<void> addRecent(String number) async {
    number = padTrainNumber(number);
    final r = [number, ...recents.where((n) => n != number)].take(8).toList();
    await _prefs.setStringList(_recentKey, r);
    notifyListeners();
  }

  // ---------- Recent journeys (from → to) ----------

  static const _routeKey = 'recent_routes';

  /// Most recent first, as (fromCode, toCode).
  List<(String, String)> get recentRoutes => [
        for (final r in _prefs.getStringList(_routeKey) ?? const <String>[])
          if (r.split('>') case [final a, final b]) (a, b),
      ];

  Future<void> addRecentRoute(String from, String to) async {
    final key = '$from>$to';
    final r = [key, ...(_prefs.getStringList(_routeKey) ?? const <String>[]).where((x) => x != key)]
        .take(6)
        .toList();
    await _prefs.setStringList(_routeKey, r);
    notifyListeners();
  }

  Future<void> clearRecents() async {
    await _prefs.remove(_routeKey);
    await _prefs.remove(_recentKey);
    notifyListeners();
  }
}

class _Signal extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// Decodes a names file off the UI thread: (stations, trains).
(Map<String, String>, Map<String, String>) _parseNames(String raw) {
  final j = jsonDecode(raw) as Map<String, dynamic>;
  return (
    (j['s'] as Map).cast<String, String>(),
    {for (final e in (j['t'] as Map).entries) padTrainNumber(e.key as String): e.value as String},
  );
}

// Letters that keyboards type in more than one way.
final _sameLetter = <int, String>{
  // Devanagari letters with nukta -> base letter
  0x958: '\u0915', 0x959: '\u0916', 0x95A: '\u0917', 0x95B: '\u091C',
  0x95C: '\u0921', 0x95D: '\u0922', 0x95E: '\u092B', 0x95F: '\u092F',
  0x901: '\u0902', // candrabindu -> anusvara
  0x9DC: '\u09A1', 0x9DD: '\u09A2', 0x9DF: '\u09AF', // Bengali ড় ঢ় য়
  0x981: '\u0982',
  0xA59: '\u0A16', 0xA5A: '\u0A17', 0xA5B: '\u0A1C', 0xA5E: '\u0A2B', 0xA70: '\u0A02', // Gurmukhi
  0xB5C: '\u0B21', 0xB5D: '\u0B22', 0xB01: '\u0B02', // Odia
  0x64A: '\u06CC', 0x649: '\u06CC', 0x643: '\u06A9', 0x647: '\u06C1', 0x629: '\u06C1', // Urdu forms
};
// Marks that change little when searching: nukta, joiners, Urdu short vowels.
final _ignored = <int>{
  0x93C, 0x9BC, 0xA3C, 0xABC, 0xB3C, 0xC3C, 0xCBC, 0x200C, 0x200D,
  0x64B, 0x64C, 0x64D, 0x64E, 0x64F, 0x650, 0x651, 0x652, 0x670,
};

/// Lower-cases and evens out spelling variants so typed text matches names.
@visibleForTesting
String normalizeName(String text) {
  final b = StringBuffer();
  for (final c in text.trim().toLowerCase().runes) {
    if (_ignored.contains(c)) continue;
    final same = _sameLetter[c];
    if (same != null) {
      b.write(same);
    } else {
      b.writeCharCode(c);
    }
  }
  return b.toString();
}

class _PathState {
  final String station;
  final int arrClock;
  final int totalMin;
  final int totalWait;
  final int totalKm;
  final List<JourneyLeg> legs;
  final Set<String> usedTrains;
  final Set<String> visited;

  const _PathState({
    required this.station,
    required this.arrClock,
    required this.totalMin,
    required this.totalWait,
    required this.totalKm,
    required this.legs,
    required this.usedTrains,
    required this.visited,
  });
}
