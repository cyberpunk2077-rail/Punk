import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/live_api_service.dart';
import '../services/live_estimator.dart';
import '../services/route_points.dart';

/// Red when late, green when on time or early: the same everywhere.
Color delayTone(BuildContext context, int delay) =>
    tone(context, delay > 0 ? const Color(0xFFC62828) : const Color(0xFF2E7D32));

String delayWords(BuildContext context, int delay) => delay == 0
    ? context.t('on_time')
    : context.t(delay > 0 ? 'late' : 'early', {'t': formatDuration(delay.abs())});

/// Fixed footer of the train status screen: while the train is on its way,
/// the next station (halt or not) and how far it is; otherwise the station it
/// is at, starts from or reached, with its time. The delay in red or green.
/// Tapping it opens it upwards: next stop and destination, with the times
/// expected there.
class LiveFooter extends StatefulWidget {
  const LiveFooter({
    super.key,
    required this.train,
    required this.journeyDate,
    required this.pos,
    this.place,
    this.near,
    this.now,
  });

  final Train train;
  final DateTime journeyDate;
  final LivePosition pos;

  /// Where live data puts the train, for the actual departure time.
  final RunPlace? place;

  /// The stations around the train, for how far the next one is.
  final RouteNearby? near;

  /// For tests; the clock otherwise.
  final DateTime? now;

  @override
  State<LiveFooter> createState() => _LiveFooterState();
}

class _LiveFooterState extends State<LiveFooter> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final repo = RepoScope.of(context);
    final t = widget.train, pos = widget.pos, delay = pos.delay;
    final now = widget.now ?? DateTime.now();
    final start = DateUtils.dateOnly(widget.journeyDate);
    final colour = delayTone(context, delay);
    DateTime at(int minutes) => start.add(Duration(minutes: minutes));

    // The station the train last left, is at, or starts from.
    final last = t.stops[pos.lastIndex];
    final live = widget.place;
    final actual = live?.halt == pos.lastIndex ? live?.stop : null;
    final (label, station, time) = switch (pos.state) {
      LiveState.notStarted => (context.t('ft_starts'), t.origin, formatHm(t.origin.depAbs + delay)),
      LiveState.atStation => (
          context.t('ft_at'),
          last,
          last.isDestination ? formatHm(last.arrAbs + delay) : context.t('ft_leaves', {'time': formatHm(last.depAbs + delay)})
        ),
      LiveState.running => (context.t('ft_departed'), last, actual?.departs ?? formatHm(last.depAbs + delay)),
      LiveState.arrived => (context.t('ft_reached'), t.destination, actual?.arrives ?? formatHm(t.destination.arrAbs + delay)),
    };
    // On its way: how far the next station on the line is, stopping or not
    // ("5 km to Laban"), instead of where it left.
    final ahead = pos.state == LiveState.running ? widget.near?.next : null;
    final (label2, name2, String? time2) = switch (ahead) {
      final a? => (
          context.t('ft_next_st'),
          context.t('dist_to', {'km': _kmAway(a.km - widget.near!.km), 'st': routePointName(repo, a)}),
          null,
        ),
      null => (label, repo.stationName(station.code), time),
    };

    final next = pos.state == LiveState.arrived || pos.nextIndex == null ? null : t.stops[pos.nextIndex!];
    final dest = t.destination;

    Widget pill() => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: colour.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colour.withValues(alpha: .5)),
          ),
          child: Text(delayWords(context, delay),
              key: const ValueKey('footer_delay'),
              style: tt.labelMedium?.copyWith(color: colour, fontWeight: FontWeight.w800)),
        );

    final head = Row(children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: colour.withValues(alpha: .14), shape: BoxShape.circle),
        child: Icon(pos.state == LiveState.arrived ? Icons.flag_rounded : Icons.train_rounded, color: colour, size: 22),
      ),
      const SizedBox(width: 12),
      Expanded(
        flex: 3,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label2, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: name2, style: const TextStyle(fontWeight: FontWeight.w800)),
              if (time2 != null) TextSpan(text: '  ·  $time2', style: TextStyle(fontWeight: FontWeight.w700, color: colour)),
            ]),
            key: const ValueKey('footer_station'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.titleSmall,
          ),
        ]),
      ),
      const SizedBox(width: 8),
      // Long words in some languages on small phones: the badge shrinks, never overflows.
      Flexible(flex: 2, child: Align(alignment: Alignment.centerRight, child: FittedBox(fit: BoxFit.scaleDown, child: pill()))),
      AnimatedRotation(
        turns: _open ? .5 : 0,
        duration: const Duration(milliseconds: 220),
        child: Icon(Icons.keyboard_arrow_up_rounded, color: cs.onSurfaceVariant),
      ),
    ]);

    Widget row(IconData icon, String title, Stop stop, String key) {
      final mins = stop.arrAbs;
      final expected = at(mins + delay);
      final until = expected.difference(now).inMinutes;
      final otherDay = !DateUtils.isSameDay(expected, now);
      return Padding(
        key: ValueKey(key),
        padding: const EdgeInsets.only(top: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 40, child: Icon(icon, color: cs.primary, size: 22)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
              Text(repo.stationName(stop.code),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (until > 0 && until < 1440)
                Text(context.t('ft_in', {'t': formatDuration(until)}),
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(formatHm(mins + delay), style: tt.titleMedium?.copyWith(color: colour, fontWeight: FontWeight.w800)),
            if (otherDay) Text(context.date(expected), style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            if (delay != 0)
              Text(context.t('ft_sched', {'time': formatHm(mins)}),
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ]),
      );
    }

    Widget details() => Column(mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 4),
      Divider(height: 16, color: cs.outlineVariant),
      if (next != null && next != dest) row(Icons.near_me_rounded, context.t('ft_next'), next, 'footer_next'),
      row(Icons.flag_rounded, context.t('ft_dest'), dest, 'footer_dest'),
    ]);

    return Material(
      color: cs.surfaceContainerLow,
      elevation: 3,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: .6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Semantics(
          button: true,
          expanded: _open,
          hint: context.t(_open ? 'ft_less' : 'ft_more'),
          child: InkWell(
            key: const ValueKey('live_footer'),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
              // As tall as its content: a footer, not the whole screen.
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
                    ),
                    head,
                    AnimatedSize(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: _open ? details() : const SizedBox(width: double.infinity),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "5", or "<1" when nearly there.
String _kmAway(double km) => km < 1 ? '<1' : '${km.round()}';
