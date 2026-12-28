/// A train's coaches in order from the engine, as Rail Mate's server gives
/// them (from RailCore): { coaches: [{name, cls, type}], reversals: [code] }.
class Rake {
  const Rake({required this.coaches, this.reversals = const [], this.build});

  final List<Coach> coaches;

  /// LHB, ICF or TRAINSET, when known.
  final String? build;

  /// The newer coaches (LHB, or a self-propelled set), which have more berths.
  bool get lhb => build == 'LHB' || build == 'TRAINSET';

  /// Stations where the engine changes ends, so the order runs the other way.
  final List<String> reversals;

  factory Rake.fromJson(Map<String, dynamic> j) => Rake(
        coaches: [
          for (final c in j['coaches'] as List? ?? const [])
            if (c is Map && '${c['name'] ?? ''}'.trim().isNotEmpty) Coach.fromJson(c),
        ],
        reversals: [for (final r in j['reversals'] as List? ?? const []) if (r is String && r.isNotEmpty) r],
        build: j['rake'] is String ? j['rake'] as String : null,
      );
}

/// What a coach is, for its colour.
enum CoachKind { engine, ac, sleeper, chair, general, pantry, other }

class Coach {
  const Coach({required this.name, this.cls, this.type = 'OTHER'});

  /// Label painted on the coach, such as B1. ENG for the engine.
  final String name;

  /// Travel class such as 3A or SL; LOCO for the engine.
  final String? cls;

  /// RailCore's coach type: LOCOMOTIVE, RESERVED, UNRESERVED, PANTRY, ...
  final String type;

  factory Coach.fromJson(Map j) => Coach(
        name: '${j['name']}'.trim(),
        cls: j['cls'] is String ? j['cls'] as String : null,
        type: j['type'] is String ? j['type'] as String : 'OTHER',
      );

  CoachKind get kind {
    if (type == 'LOCOMOTIVE' || cls == 'LOCO') return CoachKind.engine;
    if (type == 'PANTRY' || cls == 'PC') return CoachKind.pantry;
    if (type == 'UNRESERVED' || cls == 'GS' || cls == '2S') return CoachKind.general;
    return switch (cls) {
      '1A' || '2A' || '3A' || '3E' || 'FC' => CoachKind.ac,
      'CC' || 'EC' || 'EV' => CoachKind.chair,
      'SL' => CoachKind.sleeper,
      _ => CoachKind.other,
    };
  }
}

/// Booked platform at each stop, by station code.
Map<String, String> platformsFromJson(Map<String, dynamic> j) => {
      for (final MapEntry(:key, :value) in (j['stops'] as Map? ?? const {}).entries)
        if (value is String && value.isNotEmpty) '$key': value,
    };
