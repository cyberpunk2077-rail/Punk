import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/live_api_service.dart';
import '../services/seat_layout.dart';
import '../widgets/coach_strip.dart';
import '../widgets/common.dart';

/// A train's coaches in order from the engine; tap one to see where its
/// seats and berths are. [rake] when the train page already has it. [about]
/// is shown below: the train's own facts.
class CoachScreen extends StatefulWidget {
  const CoachScreen({super.key, required this.train, this.rake, this.about});
  final Train train;
  final Rake? rake;
  final Widget? about;

  @override
  State<CoachScreen> createState() => _CoachScreenState();
}

class _CoachScreenState extends State<CoachScreen> {
  Rake? _rake;
  bool _loading = false;
  int? _selected;

  @override
  void initState() {
    super.initState();
    _rake = widget.rake;
    if (_rake == null && LiveApi.instance.isSetUp) {
      _loading = true;
      LiveApi.instance.coach(widget.train.number).then((r) {
        if (mounted) setState(() => _rake = r.coaches.isEmpty ? null : r);
      }, onError: (_) {}).whenComplete(() {
        if (mounted) setState(() => _loading = false);
      });
    }
  }

  /// The first coach with seats to book, to show something straight away.
  int? _first(Rake r) {
    final i = r.coaches.indexWhere((c) => seatLayout(c.cls, lhb: r.lhb) != null);
    return i < 0 ? null : i;
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final tt = Theme.of(context).textTheme;
    final rake = _rake;
    final sel = rake == null ? null : _selected ?? _first(rake);
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.train.number}  ${context.t('coaches')}', maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            Text(repo.trainName(widget.train), style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else if (rake == null)
              Text(context.t('coach_none'), key: const ValueKey('coach_none'), style: tt.bodyMedium)
            else ...[
              CoachStrip(rake: rake, selected: sel, onSelect: (i) => setState(() => _selected = i)),
              const SizedBox(height: 6),
              Text(context.t('coach_tap'), style: tt.bodySmall),
              const SizedBox(height: 14),
              if (sel != null) SeatMap(coach: rake.coaches[sel], lhb: rake.lhb),
            ],
            if (widget.about case final about?) ...[
              SectionTitle(context.t('about_train')),
              about,
            ],
          ]),
        ),
      ),
    );
  }
}

/// Where the seats or berths are in [coach], bay by bay or row by row.
class SeatMap extends StatelessWidget {
  const SeatMap({super.key, required this.coach, this.lhb = false});
  final Coach coach;
  final bool lhb;

  static Color colour(BuildContext context, SeatKind k) => tone(
        context,
        switch (k) {
          SeatKind.lower => Colors.green.shade700,
          SeatKind.middle => Colors.amber.shade800,
          SeatKind.upper => Colors.blue.shade700,
          SeatKind.sideLower => Colors.teal.shade600,
          SeatKind.sideUpper => Colors.purple.shade500,
          SeatKind.window => Colors.green.shade700,
          SeatKind.centre => Colors.amber.shade800,
          SeatKind.aisle => Colors.blue.shade700,
        },
      );

  static String word(BuildContext context, SeatKind k) => context.t(switch (k) {
        SeatKind.lower => 'berth_lb',
        SeatKind.middle => 'berth_mb',
        SeatKind.upper => 'berth_ub',
        SeatKind.sideLower => 'berth_sl',
        SeatKind.sideUpper => 'berth_su',
        SeatKind.window => 'seat_w',
        SeatKind.centre => 'seat_m',
        SeatKind.aisle => 'seat_a',
      });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final layout = seatLayout(coach.cls, lhb: lhb);
    final title = Row(children: [
      Text(coach.name, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
      if (coach.cls != null && coach.cls != coach.name) ...[
        const SizedBox(width: 8),
        Text(coach.cls!, style: tt.titleSmall?.copyWith(color: cs.onSurfaceVariant)),
      ],
      const Spacer(),
      if (layout != null)
        Text(context.t(layout.berths ? 'n_berths' : 'n_seats', {'n': layout.count}), style: tt.labelLarge),
    ]);

    return Container(
      key: ValueKey('seat_map_${coach.name}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: .6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title,
        const SizedBox(height: 10),
        if (layout == null)
          Text(context.t(coach.kind == CoachKind.general ? 'coach_general' : 'coach_no_seats'), style: tt.bodyMedium)
        else ...[
          // Legend: the kinds of seat in this coach.
          Wrap(spacing: 12, runSpacing: 6, children: [
            for (final k in SeatKind.values.where(layout.kinds.contains))
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(color: colour(context, k), borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(width: 5),
                Text(word(context, k), style: tt.labelMedium),
              ]),
          ]),
          const SizedBox(height: 12),
          for (final (i, b) in layout.blocks.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _Block(block: b, berths: layout.berths, even: i.isEven),
            ),
          const SizedBox(height: 4),
          Text(context.t('seat_typical'), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ]),
    );
  }
}

/// One bay or row: the main seats, the aisle, the side seats.
class _Block extends StatelessWidget {
  const _Block({required this.block, required this.berths, required this.even});
  final SeatBlock block;
  final bool berths;
  final bool even;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // A berth bay faces itself: two rows of three (or two) across the bay.
    final half = berths && block.main.length > 3 ? (block.main.length / 2).ceil() : block.main.length;
    final rows = [
      for (var i = 0; i < block.main.length; i += half) block.main.sublist(i, (i + half).clamp(0, block.main.length)),
    ];
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: even ? cs.surfaceContainerHighest.withValues(alpha: .5) : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          flex: 3,
          child: Column(children: [
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [for (final s in r) Expanded(child: _SeatChip(seat: s))]),
              ),
          ]),
        ),
        // The aisle.
        Container(width: 2, height: berths ? 64 : 30, margin: const EdgeInsets.symmetric(horizontal: 8), color: cs.outlineVariant),
        Expanded(
          flex: berths ? 1 : 2,
          child: berths
              ? Column(children: [for (final s in block.side) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: _SeatChip(seat: s))])
              : Row(children: [for (final s in block.side) Expanded(child: _SeatChip(seat: s))]),
        ),
      ]),
    );
  }
}

class _SeatChip extends StatelessWidget {
  const _SeatChip({required this.seat});
  final Seat seat;

  @override
  Widget build(BuildContext context) {
    final c = SeatMap.colour(context, seat.kind);
    return Tooltip(
      message: '${seat.number} · ${SeatMap.word(context, seat.kind)}',
      child: Container(
        key: ValueKey('seat_${seat.number}'),
        height: 28,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: c.withValues(alpha: .15),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: c.withValues(alpha: .7)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '${seat.number}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              TextSpan(text: ' ${seat.code}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 10, color: c)),
            ])),
          ),
        ),
      ),
    );
  }
}
