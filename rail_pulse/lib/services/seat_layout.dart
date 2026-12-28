/// Typical seat and berth layouts of Indian Railways coaches, by class.
/// The railway does not publish a coach's own layout, so these are the usual
/// ones; a coach can differ. The website builds the same (website/js/seats.js).
library;

/// Where a berth or seat is.
enum SeatKind { lower, middle, upper, sideLower, sideUpper, window, centre, aisle }

class Seat {
  const Seat(this.number, this.kind);
  final int number;
  final SeatKind kind;

  /// Short label painted on Indian tickets: LB, MB, UB, SL, SU; W, M, A.
  String get code => switch (kind) {
        SeatKind.lower => 'LB',
        SeatKind.middle => 'MB',
        SeatKind.upper => 'UB',
        SeatKind.sideLower => 'SL',
        SeatKind.sideUpper => 'SU',
        SeatKind.window => 'W',
        SeatKind.centre => 'M',
        SeatKind.aisle => 'A',
      };
}

/// One bay (berths) or row (seats): the [main] part, the aisle, then the [side].
class SeatBlock {
  const SeatBlock(this.main, this.side);
  final List<Seat> main, side;
}

class SeatLayout {
  const SeatLayout({required this.cls, required this.berths, required this.blocks});
  final String cls;

  /// Berths to sleep on, rather than seats.
  final bool berths;
  final List<SeatBlock> blocks;

  int get count => blocks.fold(0, (n, b) => n + b.main.length + b.side.length);
  Set<SeatKind> get kinds => {for (final b in blocks) ...[for (final s in [...b.main, ...b.side]) s.kind]};
}

const _l = SeatKind.lower, _m = SeatKind.middle, _u = SeatKind.upper, _sl = SeatKind.sideLower, _su = SeatKind.sideUpper;
const _w = SeatKind.window, _c = SeatKind.centre, _a = SeatKind.aisle;

/// The typical layout of a [cls] coach (3A, SL, CC...), [lhb] for the newer
/// red LHB coaches; null for coaches with nothing to book (general, pantry...).
SeatLayout? seatLayout(String? cls, {bool lhb = false}) {
  // Each: the pattern of one bay or row (main part, side part) and the coach's usual count.
  final (main, side, count, berths) = switch (cls) {
    'SL' => ([_l, _m, _u, _l, _m, _u], [_sl, _su], lhb ? 80 : 72, true),
    '3A' => ([_l, _m, _u, _l, _m, _u], [_sl, _su], lhb ? 72 : 64, true),
    '3E' => ([_l, _m, _u, _l, _m, _u], [_sl, _su], 80, true),
    '2A' => ([_l, _u, _l, _u], [_sl, _su], lhb ? 54 : 48, true),
    '1A' || 'FC' => ([_l, _u, _l, _u], <SeatKind>[], lhb ? 24 : 18, true),
    'CC' || 'EV' => ([_w, _c, _a], [_a, _w], lhb ? 78 : 73, false),
    'EC' => ([_w, _a], [_a, _w], 56, false),
    '2S' => ([_w, _c, _a], [_a, _c, _w], 108, false),
    _ => (null, null, 0, false),
  };
  if (main == null || side == null) return null;
  final blocks = <SeatBlock>[];
  var n = 0;
  while (n < count) {
    final m = <Seat>[], s = <Seat>[];
    for (final k in main) {
      if (n < count) m.add(Seat(++n, k));
    }
    for (final k in side) {
      if (n < count) s.add(Seat(++n, k));
    }
    blocks.add(SeatBlock(m, s));
  }
  return SeatLayout(cls: cls!, berths: berths, blocks: blocks);
}
