import 'dart:async';

import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/live_estimator.dart';
import '../widgets/common.dart';

/// Lists trains that are on the move right now, with a search box on top.
class LiveHubScreen extends StatefulWidget {
  const LiveHubScreen({super.key});

  @override
  State<LiveHubScreen> createState() => _LiveHubScreenState();
}

class _LiveHubScreenState extends State<LiveHubScreen> with SingleTickerProviderStateMixin {
  Timer? _ticker;
  String _q = '';
  // One shared animation drives every pulsing dot, instead of one per tile.
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final now = DateTime.now();
    const featured = {'Rajdhani', 'Shatabdi', 'Duronto', 'Gatimaan', 'Heritage', 'Garib Rath'};
    final source = _q.trim().isNotEmpty
        ? repo.searchTrains(_q, limit: 40)
        : <Train>{
            ...[...repo.favourites, ...repo.recents].map(repo.train).whereType<Train>(),
            ...repo.trains.where((t) => featured.contains(t.type)),
          }.take(40).toList();
    final list = source.map((t) {
      final d = LiveEstimator.activeJourneyDate(t, now);
      return (t, LiveEstimator.estimate(t, d, now));
    }).toList()..sort((a, b) => _rank(a.$2).compareTo(_rank(b.$2)));

    return TabPage(
      title: context.t('live_title'),
      maxColumns: 2,
      header: [
        TextField(
          decoration: InputDecoration(hintText: context.t('live_hint'), prefixIcon: const Icon(Icons.search)),
          onChanged: (v) => setState(() => _q = v),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
          child: Text(
            _q.trim().isEmpty
                ? context.t('live_featured', {'n': repo.trains.length})
                : context.t('n_matching', {'n': list.length}),
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        if (list.isEmpty) EmptyState(icon: Icons.train_outlined, title: context.t('no_trains')),
      ],
      itemCount: list.length,
      itemBuilder: (_, i) =>
          _LiveTile(key: ValueKey(list[i].$1.number), train: list[i].$1, pos: list[i].$2, pulse: _pulse),
    );
  }

  int _rank(LivePosition p) => switch (p.state) {
    LiveState.running => 0,
    LiveState.atStation => 1,
    LiveState.notStarted => 2,
    LiveState.arrived => 3,
  };
}

class _LiveTile extends StatelessWidget {
  const _LiveTile({super.key, required this.train, required this.pos, required this.pulse});
  final Train train;
  final LivePosition pos;
  final Animation<double> pulse;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final last = train.stops[pos.lastIndex];
    final next = pos.nextIndex == null ? null : train.stops[pos.nextIndex!];
    final moving = pos.state == LiveState.running || pos.state == LiveState.atStation;

    final status = switch (pos.state) {
      LiveState.running =>
        '${last.code} → ${next!.code} · ${context.t('st_reaching', {'c': repo.stationName(next.code), 't': formatDuration(pos.minutesToNext!)})}',
      LiveState.atStation => context.t('st_at', {'c': repo.stationName(last.code)}),
      LiveState.notStarted => context.t('st_starts', {
        'c': repo.stationName(train.origin.code),
        'time': formatHm(train.origin.depAbs),
      }),
      LiveState.arrived => context.t('st_reached', {'c': repo.stationName(train.destination.code)}),
    };

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openTrain(context, train),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              _Pulse(active: moving, color: moving ? cs.primary : cs.outline, animation: pulse),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(train.number, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(repo.trainName(train), maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodyMedium),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(status, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: (pos.km / train.totalKm).clamp(0, 1),
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, color: cs.outline),
            ],
          ),
        ),
      ),
    );
  }
}

/// A softly pulsing dot for trains that are running. Repaints on its own
/// layer so the animation never rebuilds or repaints the card around it.
class _Pulse extends StatelessWidget {
  const _Pulse({required this.active, required this.color, required this.animation});
  final bool active;
  final Color color;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: const Icon(Icons.train_rounded, size: 18, color: Colors.white),
    );
    return SizedBox(
      width: 40,
      height: 40,
      child: !active
          ? Center(child: dot)
          : RepaintBoundary(
              child: CustomPaint(
                painter: _RingPainter(animation, color),
                child: Center(child: dot),
              ),
            ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    canvas.drawCircle(
      size.center(Offset.zero),
      (16 + 24 * v) / 2,
      Paint()..color = color.withValues(alpha: .35 * (1 - v)),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.t != t;
}
