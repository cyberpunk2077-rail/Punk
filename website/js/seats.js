// Typical seat and berth layouts of Indian Railways coaches, by class: the
// same rules as the app (rail_pulse/lib/services/seat_layout.dart). The
// railway does not publish a coach's own layout, so these are the usual ones.

/** Short labels painted on tickets, and the text key for each. */
export const KINDS = {
  LB: 'berth_lb', MB: 'berth_mb', UB: 'berth_ub', SL: 'berth_sl', SU: 'berth_su', W: 'seat_w', M: 'seat_m', A: 'seat_a',
};

const BAY8 = ['LB', 'MB', 'UB', 'LB', 'MB', 'UB'];

/**
 * The usual layout of a [cls] coach (3A, SL, CC...), [lhb] for the newer red
 * LHB coaches: { cls, berths, count, blocks: [{ main: [{ n, k }], side }] };
 * null for coaches with nothing to book (general, pantry...).
 */
export function seatLayout(cls, lhb = false) {
  const plan = {
    SL: [BAY8, ['SL', 'SU'], lhb ? 80 : 72, true],
    '3A': [BAY8, ['SL', 'SU'], lhb ? 72 : 64, true],
    '3E': [BAY8, ['SL', 'SU'], 80, true],
    '2A': [['LB', 'UB', 'LB', 'UB'], ['SL', 'SU'], lhb ? 54 : 48, true],
    '1A': [['LB', 'UB', 'LB', 'UB'], [], lhb ? 24 : 18, true],
    FC: [['LB', 'UB', 'LB', 'UB'], [], lhb ? 24 : 18, true],
    CC: [['W', 'M', 'A'], ['A', 'W'], lhb ? 78 : 73, false],
    EV: [['W', 'M', 'A'], ['A', 'W'], lhb ? 78 : 73, false],
    EC: [['W', 'A'], ['A', 'W'], 56, false],
    '2S': [['W', 'M', 'A'], ['A', 'M', 'W'], 108, false],
  }[cls];
  if (!plan) return null;
  const [main, side, count, berths] = plan, blocks = [];
  let n = 0;
  while (n < count) {
    const m = [], s = [];
    for (const k of main) if (n < count) m.push({ n: ++n, k });
    for (const k of side) if (n < count) s.push({ n: ++n, k });
    blocks.push({ main: m, side: s });
  }
  return { cls, berths, count, blocks };
}
