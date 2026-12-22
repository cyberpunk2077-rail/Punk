import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../app.dart';
import '../models/models.dart';
import '../services/live_estimator.dart';
import '../widgets/common.dart';

enum _RailLayer { off, standard, maxspeed, signals }

/// Lazily loads `assets/data/india_boundary.json` (Survey of India complete
/// outer boundary from datameet/maps, 94 KB) once on first map open.
class _IndiaBoundaryCache {
  static List<List<LatLng>>? _rings;
  static Future<List<List<LatLng>>>? _loading;

  static Future<List<List<LatLng>>> load() {
    if (_rings != null) return Future.value(_rings!);
    return _loading ??= _fetch();
  }

  static Future<List<List<LatLng>>> _fetch() async {
    try {
      final raw = await rootBundle.loadString('assets/data/india_boundary.json');
      _rings = await compute(_decodeRings, raw);
    } catch (_) {
      _rings = const [];
    }
    return _rings!;
  }
}

List<List<LatLng>> _decodeRings(String raw) {
  final list = jsonDecode(raw) as List;
  return [
    for (final ring in list)
      [
        for (var i = 0; i < (ring as List).length; i += 2)
          LatLng((ring[i] as num).toDouble(), (ring[i + 1] as num).toDouble()),
      ],
  ];
}

/// Lazily loads `assets/data/tracks.json` (built by tool/import_osm_tracks.py)
/// once on first map open, keeping app startup instant.
class _TrackCache {
  static Map<String, List<double>>? _data;
  static Future<Map<String, List<double>>>? _loading;

  static Future<Map<String, List<double>>> load() {
    if (_data != null) return Future.value(_data!);
    return _loading ??= _fetch();
  }

  static Future<Map<String, List<double>>> _fetch() async {
    try {
      final raw = await rootBundle.loadString('assets/data/tracks.json');
      _data = await compute(_decodeTracks, raw);
    } catch (_) {
      _data = const {};
    }
    return _data!;
  }

  static List<LatLng>? segment(Map<String, List<double>> tracks, String from, String to) {
    final a = from.toUpperCase();
    final b = to.toUpperCase();
    if (a == b) return null;
    final forward = a.compareTo(b) < 0;
    final key = forward ? '$a>$b' : '$b>$a';
    final flat = tracks[key];
    if (flat == null || flat.length < 4) return null;
    final n = flat.length ~/ 2;
    if (forward) {
      return [for (var i = 0; i < n; i++) LatLng(flat[i * 2], flat[i * 2 + 1])];
    }
    return [for (var i = n - 1; i >= 0; i--) LatLng(flat[i * 2], flat[i * 2 + 1])];
  }
}

Map<String, List<double>> _decodeTracks(String raw) {
  final m = jsonDecode(raw) as Map<String, dynamic>;
  return {
    for (final e in m.entries) e.key: [for (final v in (e.value as List)) (v as num).toDouble()],
  };
}

/// Interactive live map showing a train's real curved OSM railway track route,
/// OpenRailwayMap overlay, stopping stations, and the live estimated train marker.
class TrainMapScreen extends StatefulWidget {
  const TrainMapScreen({
    super.key,
    required this.train,
    required this.journeyDate,
    required this.pos,
  });

  final Train train;
  final DateTime journeyDate;
  final LivePosition pos;

  @override
  State<TrainMapScreen> createState() => _TrainMapScreenState();
}

class _TrainMapScreenState extends State<TrainMapScreen> {
  final MapController _map = MapController();
  _RailLayer _layer = _RailLayer.standard;
  int? _selectedStopIdx;
  Map<String, List<double>> _tracks = const {};
  List<List<LatLng>> _indiaRings = const [];
  bool _tracksLoaded = false;
  bool _satellite = false;

  @override
  void initState() {
    super.initState();
    _TrackCache.load().then((data) {
      if (!mounted) return;
      setState(() {
        _tracks = data;
        _tracksLoaded = true;
      });
    });
    _IndiaBoundaryCache.load().then((rings) {
      if (!mounted) return;
      setState(() => _indiaRings = rings);
    });
  }

  String? get _railUrl => switch (_layer) {
        _RailLayer.off => null,
        _RailLayer.standard => 'https://tiles.openrailwaymap.org/standard/{z}/{x}/{y}.png',
        _RailLayer.maxspeed => 'https://tiles.openrailwaymap.org/maxspeed/{z}/{x}/{y}.png',
        _RailLayer.signals => 'https://tiles.openrailwaymap.org/signals/{z}/{x}/{y}.png',
      };

  /// Returns (stopIndex, LatLng) for every stop that has coordinates.
  List<(int, LatLng)> _geocodedStops(BuildContext context) {
    final repo = RepoScope.of(context);
    final out = <(int, LatLng)>[];
    for (var i = 0; i < widget.train.stops.length; i++) {
      final st = repo.station(widget.train.stops[i].code);
      if (st != null && st.lat != null && st.lng != null) {
        out.add((i, LatLng(st.lat!, st.lng!)));
      }
    }
    return out;
  }

  /// Looks up the real curved track polyline between two consecutive stops.
  /// Checks both original codes and common renamed IR aliases.
  List<LatLng> _segmentPoints(String codeA, String codeB, LatLng ptA, LatLng ptB) {
    if (_tracks.isNotEmpty) {
      final direct = _TrackCache.segment(_tracks, codeA, codeB);
      if (direct != null) return direct;
      const alt = {
        'ALD': 'PRYJ', 'PRYJ': 'ALD',
        'MGS': 'DDU', 'DDU': 'MGS',
        'BCT': 'MMCT', 'MMCT': 'BCT',
        'JHS': 'VGLJ', 'VGLJ': 'JHS',
        'HBJ': 'RKMP', 'RKMP': 'HBJ',
      };
      final a2 = alt[codeA] ?? codeA;
      final b2 = alt[codeB] ?? codeB;
      final aliased = _TrackCache.segment(_tracks, a2, b2);
      if (aliased != null) return aliased;
    }
    return [ptA, ptB];
  }

  /// Walks along a polyline by normalized fraction [t] in [0, 1] using length.
  LatLng _pointAlong(List<LatLng> pts, double t) {
    if (pts.isEmpty) return const LatLng(23.26, 77.41);
    if (pts.length == 1 || t <= 0) return pts.first;
    if (t >= 1) return pts.last;

    var total = 0.0;
    final lens = <double>[];
    for (var i = 1; i < pts.length; i++) {
      final dy = pts[i].latitude - pts[i - 1].latitude;
      final dx = pts[i].longitude - pts[i - 1].longitude;
      final d = math.sqrt(dx * dx + dy * dy);
      lens.add(d);
      total += d;
    }
    if (total <= 0) return pts.first;
    var target = total * t;
    for (var i = 0; i < lens.length; i++) {
      if (target <= lens[i]) {
        final f = lens[i] > 0 ? target / lens[i] : 0.0;
        return LatLng(
          pts[i].latitude + (pts[i + 1].latitude - pts[i].latitude) * f,
          pts[i].longitude + (pts[i + 1].longitude - pts[i].longitude) * f,
        );
      }
      target -= lens[i];
    }
    return pts.last;
  }

  void _splitAlong(List<LatLng> pts, double t, List<LatLng> passed, List<LatLng> upcoming) {
    if (pts.length < 2) return;
    var total = 0.0;
    final lens = <double>[];
    for (var i = 1; i < pts.length; i++) {
      final dy = pts[i].latitude - pts[i - 1].latitude;
      final dx = pts[i].longitude - pts[i - 1].longitude;
      final d = math.sqrt(dx * dx + dy * dy);
      lens.add(d);
      total += d;
    }
    var target = total * t.clamp(0.0, 1.0);
    passed.add(pts.first);
    for (var i = 0; i < lens.length; i++) {
      if (target >= lens[i]) {
        passed.add(pts[i + 1]);
        target -= lens[i];
      } else {
        final f = lens[i] > 0 ? target / lens[i] : 0.0;
        final mid = LatLng(
          pts[i].latitude + (pts[i + 1].latitude - pts[i].latitude) * f,
          pts[i].longitude + (pts[i + 1].longitude - pts[i].longitude) * f,
        );
        passed.add(mid);
        upcoming.add(mid);
        for (var j = i + 1; j < pts.length; j++) {
          upcoming.add(pts[j]);
        }
        return;
      }
    }
  }

  void _fitRoute(List<(int, LatLng)> geo) {
    if (geo.length < 2) return;
    final bounds = LatLngBounds.fromPoints(geo.map((e) => e.$2).toList());
    _map.fitCamera(CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.fromLTRB(40, 80, 40, 140)));
  }

  void _centerTrain(LatLng? pt) {
    if (pt == null) return;
    _map.move(pt, _map.camera.zoom < 8 ? 9 : _map.camera.zoom);
  }

  String _statusHeadline(BuildContext context) {
    final repo = RepoScope.of(context);
    final p = widget.pos;
    final t = widget.train;
    return switch (p.state) {
      LiveState.notStarted => 'Starts at ${repo.stationName(t.origin.code)}',
      LiveState.arrived => 'Arrived at ${repo.stationName(t.destination.code)}',
      LiveState.atStation => 'At ${repo.stationName(t.stops[p.lastIndex].code)}',
      LiveState.running =>
        'Between ${repo.stationName(t.stops[p.lastIndex].code)} & ${repo.stationName(t.stops[(p.lastIndex + 1).clamp(0, t.stops.length - 1)].code)}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final t = widget.train;
    final p = widget.pos;
    final isVb = t.type == 'Vande Bharat';
    final activeColor = isVb ? tone(context, const Color(0xFFE65100)) : cs.primary;
    const upcomingColor = Color(0xFF7B1FA2);

    final geo = _geocodedStops(context);
    if (geo.length < 2) {
      return Scaffold(
        appBar: AppBar(title: Text('${t.number} · Live Map')),
        body: const Center(
          child: EmptyState(
            icon: Icons.map_outlined,
            title: 'Map unavailable',
            message: 'Not enough stations on this route have GPS coordinates yet.',
          ),
        ),
      );
    }

    // Build curved OSM polylines segment by segment and place the live train marker along the real track.
    final passedPts = <LatLng>[];
    final upcomingPts = <LatLng>[];
    LatLng? trainPt;

    if (p.state == LiveState.notStarted) {
      trainPt = geo.first.$2;
    } else if (p.state == LiveState.arrived) {
      trainPt = geo.last.$2;
    }

    var curvedHits = 0;
    for (var g = 0; g < geo.length - 1; g++) {
      final (idxA, ptA) = geo[g];
      final (idxB, ptB) = geo[g + 1];
      final seg = _segmentPoints(t.stops[idxA].code, t.stops[idxB].code, ptA, ptB);
      if (seg.length > 2) curvedHits++;

      if (p.state == LiveState.notStarted) {
        upcomingPts.addAll(g == 0 ? seg : seg.skip(1));
      } else if (p.state == LiveState.arrived || idxB <= p.lastIndex) {
        passedPts.addAll(passedPts.isEmpty ? seg : seg.skip(1));
      } else if (idxA >= p.lastIndex && p.state == LiveState.atStation) {
        if (idxA == p.lastIndex) trainPt = ptA;
        upcomingPts.addAll(upcomingPts.isEmpty ? seg : seg.skip(1));
      } else if (idxA <= p.lastIndex && p.lastIndex < idxB && p.state == LiveState.running) {
        final span = (idxB - idxA).clamp(1, 999);
        final frac = (((p.lastIndex - idxA) + p.segmentProgress) / span).clamp(0.0, 1.0);
        trainPt = _pointAlong(seg, frac);
        _splitAlong(seg, frac, passedPts, upcomingPts);
      } else {
        upcomingPts.addAll(upcomingPts.isEmpty ? seg : seg.skip(1));
      }
    }
    trainPt ??= geo.last.$2;

    final bounds = LatLngBounds.fromPoints(geo.map((e) => e.$2).toList());
    final selectedStop = _selectedStopIdx != null ? t.stops[_selectedStopIdx!] : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${t.number} · Live Map',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCameraFit: CameraFit.bounds(
                bounds: bounds,
                padding: const EdgeInsets.fromLTRB(40, 80, 40, 140),
              ),
              minZoom: 4,
              maxZoom: 18,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onTap: (_, _) {
                if (_selectedStopIdx != null) setState(() => _selectedStopIdx = null);
              },
            ),
            children: [
              // Border-free terrain or satellite base map (no disputed OSM borders).
              TileLayer(
                urlTemplate: _satellite
                    ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                    : 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Terrain_Base/MapServer/tile/{z}/{y}/{x}',
                userAgentPackageName: 'in.railmate.app',
              ),
              // Official complete Survey of India outer boundary.
              if (_indiaRings.isNotEmpty)
                PolygonLayer(
                  polygons: [
                    for (final ring in _indiaRings)
                      Polygon(
                        points: ring,
                        color: _satellite
                            ? Colors.transparent
                            : const Color(0xFF1565C0).withValues(alpha: 0.04),
                        borderColor: _satellite ? Colors.white : const Color(0xFF263238),
                        borderStrokeWidth: 2.0,
                      ),
                  ],
                ),
              if (_railUrl != null)
                TileLayer(
                  urlTemplate: _railUrl!,
                  userAgentPackageName: 'in.railmate.app',
                  tileBuilder: (context, child, tile) => Opacity(opacity: 0.9, child: child),
                ),
              PolylineLayer(
                polylines: [
                  if (upcomingPts.length >= 2)
                    Polyline(
                      points: upcomingPts,
                      strokeWidth: 4.2,
                      color: upcomingColor.withValues(alpha: 0.85),
                    ),
                  if (passedPts.length >= 2)
                    Polyline(
                      points: passedPts,
                      strokeWidth: 5.2,
                      color: activeColor,
                    ),
                ],
              ),
              MarkerLayer(
                markers: [
                  for (final (idx, pt) in geo)
                    Marker(
                      point: pt,
                      width: (idx == 0 || idx == t.stops.length - 1) ? 20 : 14,
                      height: (idx == 0 || idx == t.stops.length - 1) ? 20 : 14,
                      child: GestureDetector(
                        onTap: () => setState(() => _selectedStopIdx = idx),
                        child: Container(
                          decoration: BoxDecoration(
                            color: (idx <= p.lastIndex && p.state != LiveState.notStarted)
                                ? activeColor
                                : Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: (idx <= p.lastIndex && p.state != LiveState.notStarted)
                                  ? Colors.white
                                  : upcomingColor,
                              width: (idx == 0 || idx == t.stops.length - 1) ? 3 : 2.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.2),
                                blurRadius: 3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Marker(
                    point: trainPt,
                    width: 44,
                    height: 44,
                    child: GestureDetector(
                      onTap: () => _centerTrain(trainPt),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: activeColor.withValues(alpha: 0.28),
                              shape: BoxShape.circle,
                            ),
                          ),
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: activeColor,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2.5),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.3),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                            child: const Icon(Icons.train_rounded, color: Colors.white, size: 17),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),

          // Top layer toggle chips (OpenRailwayMap overlay + Satellite toggle)
          Positioned(
            top: 10,
            left: 10,
            right: 10,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      avatar: const Icon(Icons.satellite_alt_rounded, size: 16),
                      label: const Text('Satellite'),
                      selected: _satellite,
                      onSelected: (v) => setState(() => _satellite = v),
                    ),
                  ),
                  for (final (mode, label, icon) in const [
                    (_RailLayer.standard, 'Rail Tracks', Icons.train_outlined),
                    (_RailLayer.maxspeed, 'Max Speed', Icons.speed_rounded),
                    (_RailLayer.signals, 'Signals', Icons.traffic_outlined),
                    (_RailLayer.off, 'Base Map', Icons.map_outlined),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        avatar: Icon(icon, size: 16),
                        label: Text(label),
                        selected: _layer == mode,
                        onSelected: (_) => setState(() => _layer = mode),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // Bottom status card (+ optional tapped stop details)
          Positioned(
            left: 10,
            right: 10,
            bottom: 12,
            child: SafeArea(
              top: false,
              child: Card(
                elevation: 4,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (selectedStop != null) ...[
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${repo.stationName(selectedStop.code)} (${selectedStop.code})',
                                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () => setState(() => _selectedStopIdx = null),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Arr ${selectedStop.arr == null ? 'Start' : formatHm(selectedStop.arrAbs)}  ·  '
                          'Dep ${selectedStop.dep == null ? 'End' : formatHm(selectedStop.depAbs)}  ·  '
                          '${selectedStop.km} km'
                          '${selectedStop.haltMinutes > 0 ? '  ·  ${selectedStop.haltMinutes}m halt' : ''}',
                          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        const Divider(height: 16),
                      ],
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(color: activeColor, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _statusHeadline(context),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: p.delay > 0
                                  ? cs.errorContainer
                                  : Colors.green.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              p.delay == 0
                                  ? 'On time'
                                  : (p.delay > 0 ? '+${p.delay}m late' : '${p.delay.abs()}m early'),
                              style: tt.labelSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: p.delay > 0
                                    ? cs.onErrorContainer
                                    : tone(context, Colors.green.shade800),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              !_tracksLoaded
                                  ? 'Loading real OSM track geometry…'
                                  : curvedHits > 0
                                      ? 'Survey of India boundary · Real track ($curvedHits/${geo.length - 1})'
                                      : 'Survey of India boundary · Estimated position',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontSize: 10),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Right-side map controls: Center on Train & Fit Route
          Positioned(
            right: 12,
            bottom: selectedStop != null ? 155 : 102,
            child: Column(
              children: [
                FloatingActionButton.small(
                  heroTag: 'center_train_fab',
                  tooltip: 'Center on train',
                  onPressed: () => _centerTrain(trainPt),
                  child: const Icon(Icons.my_location_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'fit_route_fab',
                  tooltip: 'Fit full route',
                  onPressed: () => _fitRoute(geo),
                  child: const Icon(Icons.fit_screen_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
