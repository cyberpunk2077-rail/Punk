import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/live_estimator.dart';

// Layout of one row: [time column][gap][track][gap][station details].
const double _timeW = 62, _gap = 12, _trackW = 26;
const double _trackCenter = _timeW + _gap + _trackW / 2;
const double _dotY = 11; // vertical centre of a stop's dot

/// The stops of a train as a lazily built sliver, wrapped in a card.
/// With [live], passed stops are filled and a train marker moves along the
/// segment the train is on. [currentKey] is attached to the row the train is
/// at or has just left, so the page can scroll to it.
///
/// Between any two consecutive stops that have intermediate non-stopping
/// stations (cabins, huts, yards, halts, small stations), a compact toggle row
/// is shown. Tapping it expands those passing stations inline in a dark slate
/// band modeled after Where is My Train.
class RouteTimeline extends StatefulWidget {
  const RouteTimeline({super.key, required this.train, this.live, this.currentKey});
  final Train train;
  final LivePosition? live;
  final GlobalKey? currentKey;

  @override
  State<RouteTimeline> createState() => _RouteTimelineState();
}

class _RouteTimelineState extends State<RouteTimeline> {
  final Set<int> _expanded = {};

  void _toggle(int segmentIndex) {
    setState(() {
      if (!_expanded.add(segmentIndex)) {
        _expanded.remove(segmentIndex);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final repo = RepoScope.of(context);
    final train = widget.train;
    final live = widget.live;

    return DecoratedSliver(
      decoration: BoxDecoration(
        color: theme.cardTheme.color ?? cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: .5)),
      ),
      sliver: SliverPadding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        sliver: SliverList.builder(
          itemCount: train.stops.length,
          itemBuilder: (context, i) {
            final isLast = i == train.stops.length - 1;
            final passing = isLast
                ? const <PassingStop>[]
                : repo.passingBetween(train.stops[i].code, train.stops[i + 1].code);
            return _StopRow(
              key: live != null && i == live.lastIndex ? widget.currentKey : null,
              train: train,
              index: i,
              live: live,
              passing: passing,
              expanded: _expanded.contains(i),
              onToggle: passing.isEmpty ? null : () => _toggle(i),
            );
          },
        ),
      ),
    );
  }
}

class _StopRow extends StatelessWidget {
  const _StopRow({
    super.key,
    required this.train,
    required this.index,
    this.live,
    required this.passing,
    required this.expanded,
    this.onToggle,
  });

  final Train train;
  final int index;
  final LivePosition? live;
  final List<PassingStop> passing;
  final bool expanded;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final rtl = Directionality.of(context) == TextDirection.rtl;

    final i = index;
    final s = train.stops[i];
    final isLast = i == train.stops.length - 1;
    final p = live;

    final passed = p != null && (i < p.lastIndex || (i == p.lastIndex && p.state != LiveState.notStarted));
    final here = p != null && p.lastIndex == i && p.state == LiveState.atStation;
    final segmentActive = p != null && p.state == LiveState.running && p.lastIndex == i;
    final lineDone = p != null && (i < p.lastIndex || p.state == LiveState.arrived);
    final expected = p?.expectedArrivals[i];
    final muted = tt.labelMedium?.copyWith(color: cs.onSurfaceVariant);

    Widget time(String text, TextStyle? style) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerEnd,
          child: Text(text, style: style),
        );

    final mainStop = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 16, 0),
      child: CustomPaint(
        painter: _TrackPainter(
          rtl: rtl,
          isLast: isLast,
          filled: passed,
          here: here,
          lineFraction: segmentActive ? (expanded ? 1 : p.segmentProgress) : (lineDone ? 1 : 0),
          markerAt: segmentActive && !expanded ? p.segmentProgress : null,
          active: cs.primary,
          idle: cs.outlineVariant,
          surface: cs.surface,
        ),
        child: Padding(
          padding: EdgeInsets.only(bottom: isLast ? 4 : (passing.isEmpty ? 22 : 10)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: _timeW,
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                time(s.arr == null ? context.t('start') : formatHm(s.arrAbs),
                    tt.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                if (s.dep != null) time(formatHm(s.depAbs), tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                if (p != null && p.delay != 0 && expected != null)
                  time(
                    formatHm(expected.hour * 60 + expected.minute),
                    tt.labelSmall?.copyWith(
                      color: p.delay > 0 ? cs.error : tone(context, Colors.green.shade700),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ]),
            ),
            const SizedBox(width: _gap * 2 + _trackW),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  repo.stationName(s.code),
                  style: tt.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: passed && !here ? cs.onSurfaceVariant : cs.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(spacing: 10, children: [
                  Text(s.code, style: tt.labelMedium),
                  Text('${s.km} km', style: muted),
                  Text(context.t('day_n', {'n': s.day}), style: muted),
                  if (s.platform != null) Text(context.t('pf', {'n': s.platform}), style: muted),
                  if (s.haltMinutes > 0) Text(context.t('halt', {'n': s.haltMinutes}), style: muted),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );

    if (passing.isEmpty) return mainStop;

    final bandBg = isDark ? const Color(0xFF2B343E) : const Color(0xFF5C6773);
    final bandText = Colors.white;
    final bandMuted = Colors.white70;
    final activeColor = cs.primary;
    final idleColor = isDark ? Colors.white24 : Colors.white38;

    final toggleRow = InkWell(
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 16, 0),
        child: CustomPaint(
          painter: _RailOnlyPainter(
            rtl: rtl,
            color: (lineDone || (segmentActive && expanded)) ? activeColor : cs.outlineVariant,
            strokeWidth: 4,
          ),
          child: Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 14),
            child: Row(children: [
              const SizedBox(width: _timeW + _gap * 2 + _trackW),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: expanded ? bandBg : cs.surfaceContainerHighest.withValues(alpha: .75),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(
                      expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: expanded ? bandText : cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '${passing.length} non-stopping ${passing.length == 1 ? 'station' : 'stations'}',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: tt.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: expanded ? bandText : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );

    if (!expanded) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [mainStop, toggleRow]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      mainStop,
      toggleRow,
      // Dark slate expandable band matching Where is My Train (sub station.jpg)
      // using the EXACT same 4px live track line and train marker as stopping stations.
      InkWell(
        onTap: onToggle,
        child: Container(
          color: bandBg,
          padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 16, 4),
          child: Column(
            children: [
              for (var k = 0; k < passing.length; k++)
                Builder(builder: (context) {
                  final ps = passing[k];
                  final next = train.stops[i + 1];
                  final frac = (k + 1) / (passing.length + 1);
                  final baseMin = s.depAbs + ((next.arrAbs - s.depAbs) * frac).round();
                  final delayMin = p?.delay ?? 0;
                  final estKm = s.km + ((next.km - s.km) * frac).round();

                  final double subFraction;
                  final bool subPassed;
                  final double? subMarkerAt;
                  if (lineDone) {
                    subFraction = 1;
                    subPassed = true;
                    subMarkerAt = null;
                  } else if (segmentActive) {
                    final local = (p.segmentProgress * passing.length) - k;
                    if (local >= 1) {
                      subFraction = 1;
                      subPassed = true;
                      subMarkerAt = null;
                    } else if (local >= 0) {
                      subFraction = local;
                      subPassed = true;
                      subMarkerAt = local;
                    } else {
                      subFraction = 0;
                      subPassed = false;
                      subMarkerAt = null;
                    }
                  } else {
                    subFraction = 0;
                    subPassed = false;
                    subMarkerAt = null;
                  }
                  final isTrainHere = subMarkerAt != null;

                  return CustomPaint(
                    painter: _SubStationPainter(
                      rtl: rtl,
                      active: activeColor,
                      idle: idleColor,
                      surface: bandBg,
                      filled: subPassed,
                      lineFraction: subFraction,
                      markerAt: subMarkerAt,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                        SizedBox(
                          width: _timeW,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text(
                              formatHm(baseMin + delayMin),
                              style: tt.labelMedium?.copyWith(
                                color: isTrainHere ? Colors.white : (subPassed ? bandMuted : bandText),
                                fontWeight: isTrainHere ? FontWeight.w800 : FontWeight.w600,
                              ),
                            ),
                            Text('---', style: tt.labelSmall?.copyWith(color: bandMuted, height: 1.0)),
                          ]),
                        ),
                        const SizedBox(width: _gap * 2 + _trackW),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Flexible(
                                child: Text(
                                  ps.name,
                                  style: tt.bodyMedium?.copyWith(
                                    color: isTrainHere ? Colors.white : (subPassed ? bandMuted : bandText),
                                    fontWeight: isTrainHere ? FontWeight.w800 : FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (isTrainHere) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: activeColor,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'LIVE',
                                    style: tt.labelSmall?.copyWith(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                              if (ps.tag != null) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: .16),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    ps.tag!,
                                    style: tt.labelSmall?.copyWith(
                                      color: bandText,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ]),
                            const SizedBox(height: 1),
                            Text(
                              '$estKm km · ${ps.code}',
                              style: tt.labelSmall?.copyWith(color: bandMuted),
                            ),
                          ]),
                        ),
                      ]),
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
      // Short continuous 4px rail connector into the next stopping station.
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 16, 0),
        child: CustomPaint(
          painter: _RailOnlyPainter(
            rtl: rtl,
            color: lineDone ? activeColor : cs.outlineVariant,
            strokeWidth: 4,
          ),
          child: const SizedBox(height: 12),
        ),
      ),
    ]);
  }
}

/// Paints the track line, the stop's dot and (while running) the train marker.
/// The line runs past the row's bottom edge to the next stop's dot.
class _TrackPainter extends CustomPainter {
  _TrackPainter({
    required this.rtl,
    required this.isLast,
    required this.filled,
    required this.here,
    required this.lineFraction,
    required this.markerAt,
    required this.active,
    required this.idle,
    required this.surface,
  });

  final bool rtl, isLast, filled, here;
  final double lineFraction;
  final double? markerAt;
  final Color active, idle, surface;

  static final _glyph = String.fromCharCode(Icons.train_rounded.codePoint);

  @override
  void paint(Canvas canvas, Size size) {
    final x = rtl ? size.width - _trackCenter : _trackCenter;
    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    if (!isLast) {
      final top = _dotY, bottom = size.height + _dotY;
      canvas.drawLine(Offset(x, top), Offset(x, bottom), line..color = idle);
      if (lineFraction > 0) {
        canvas.drawLine(Offset(x, top), Offset(x, top + (bottom - top) * lineFraction), line..color = active);
      }
    }

    // Stop dot.
    final r = here ? 12.0 : 8.0;
    final c = Offset(x, _dotY + (here ? 1 : 0));
    canvas.drawCircle(c, r, Paint()..color = filled || here ? active : surface);
    canvas.drawCircle(
      c,
      r - 1.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = filled || here ? active : idle,
    );
    if (here) _drawGlyph(canvas, c, 14);

    // Moving train between this stop and the next.
    if (markerAt != null) {
      final m = Offset(x, _dotY + size.height * markerAt!);
      canvas.drawCircle(
        m,
        15,
        Paint()
          ..color = active.withValues(alpha: .35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawCircle(m, 13, Paint()..color = active);
      _drawGlyph(canvas, m, 16);
    }
  }

  void _drawGlyph(Canvas canvas, Offset center, double size) {
    final tp = TextPainter(
      text: TextSpan(
        text: _glyph,
        style: TextStyle(
          fontFamily: Icons.train_rounded.fontFamily,
          package: Icons.train_rounded.fontPackage,
          fontSize: size,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(_TrackPainter o) =>
      o.rtl != rtl ||
      o.isLast != isLast ||
      o.filled != filled ||
      o.here != here ||
      o.lineFraction != lineFraction ||
      o.markerAt != markerAt ||
      o.active != active ||
      o.idle != idle ||
      o.surface != surface;
}

class _RailOnlyPainter extends CustomPainter {
  _RailOnlyPainter({required this.rtl, required this.color, required this.strokeWidth});
  final bool rtl;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final x = rtl ? size.width - _trackCenter : _trackCenter;
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = color
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(_RailOnlyPainter o) => o.rtl != rtl || o.color != color || o.strokeWidth != strokeWidth;
}

class _SubStationPainter extends CustomPainter {
  _SubStationPainter({
    required this.rtl,
    required this.active,
    required this.idle,
    required this.surface,
    required this.filled,
    required this.lineFraction,
    required this.markerAt,
  });

  final bool rtl, filled;
  final Color active, idle, surface;
  final double lineFraction;
  final double? markerAt;

  static final _glyph = String.fromCharCode(Icons.train_rounded.codePoint);

  @override
  void paint(Canvas canvas, Size size) {
    final x = rtl ? size.width - _trackCenter : _trackCenter;
    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    // Exact same 4px continuous track line as stopping stations.
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), line..color = idle);
    if (lineFraction > 0) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height * lineFraction.clamp(0.0, 1.0)),
        line..color = active,
      );
    }

    // Small passing-station dot (filled when passed, hollow when upcoming).
    final c = Offset(x, size.height / 2);
    canvas.drawCircle(c, 5.5, Paint()..color = filled ? active : surface);
    canvas.drawCircle(
      c,
      4.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = filled ? active : idle,
    );

    // Live glowing train marker moving through the non-stopping station row.
    if (markerAt != null) {
      final m = Offset(x, (size.height * markerAt!).clamp(0.0, size.height));
      canvas.drawCircle(
        m,
        15,
        Paint()
          ..color = active.withValues(alpha: .35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawCircle(m, 13, Paint()..color = active);
      final tp = TextPainter(
        text: TextSpan(
          text: _glyph,
          style: TextStyle(
            fontFamily: Icons.train_rounded.fontFamily,
            package: Icons.train_rounded.fontPackage,
            fontSize: 16,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, m - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_SubStationPainter o) =>
      o.rtl != rtl ||
      o.active != active ||
      o.idle != idle ||
      o.surface != surface ||
      o.filled != filled ||
      o.lineFraction != lineFraction ||
      o.markerAt != markerAt;
}
