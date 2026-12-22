import 'dart:async';

import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/live_api_service.dart';
import 'common.dart';
import 'live_widgets.dart';

/// A station's live arrivals and departures for the next [hours]: expected
/// times, delays and platforms. Refreshes every minute while it is shown.
class LiveBoard extends StatefulWidget {
  const LiveBoard({super.key, required this.code, required this.hours, this.api});
  final String code;
  final int hours;
  final LiveApi? api;

  @override
  State<LiveBoard> createState() => _LiveBoardState();
}

class _LiveBoardState extends State<LiveBoard> {
  StationBoard? _board;
  Object? _error;
  DateTime? _updated;
  bool _loading = false;
  Timer? _timer;

  LiveApi get _api => widget.api ?? LiveApi.instance;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final board = await _api.station(widget.code, widget.hours);
      if (!mounted) return;
      setState(() {
        _board = board;
        _error = null;
        _updated = DateTime.now();
      });
    } catch (e) {
      // Keep showing the last board if a refresh fails.
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final board = _board;
    if (board == null) {
      if (_error != null) return LiveProblemView(error: _error!, onRetry: _load);
      return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    }
    final updated = _updated;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 10),
      Row(children: [
        Icon(_error == null ? Icons.sensors_rounded : Icons.sync_problem_rounded,
            size: 16, color: _error == null ? tone(context, const Color(0xFF2E7D32)) : cs.error),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            _error == null
                ? context.t('updated_at', {'t': updated == null ? '' : formatHm(updated.hour * 60 + updated.minute)})
                : context.t((_error is LiveApiError ? _error as LiveApiError : const LiveApiError(LiveApiProblem.unavailable)).textKey),
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
        IconButton(
          tooltip: context.t('reload'),
          onPressed: _loading ? null : _load,
          icon: _loading
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh_rounded),
        ),
      ]),
      if (board.trains.isEmpty)
        EmptyState(icon: Icons.schedule, title: context.t('no_window'))
      else
        DecoratedBox(
          decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(16)),
          child: Column(children: [
            for (final (i, t) in _inOrder(board.trains).indexed) ...[
              if (i > 0) const Divider(height: 1),
              _BoardRow(t: t),
            ],
          ]),
        ),
      if (board.trains.any((t) => t.platform != null && !t.platformSure))
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Text(context.t('pf_note'), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ),
    ]);
  }
}

/// Soonest first, counting from an hour ago so a train due a little while
/// back (and still late) stays at the top rather than after midnight.
List<BoardTrain> _inOrder(List<BoardTrain> trains) {
  final now = DateTime.now();
  final from = now.hour * 60 + now.minute - 60;
  int minutes(BoardTrain t) {
    final time = (t.arrival.scheduled ?? t.departure.scheduled ?? '').split(':');
    final m = time.length == 2 ? (int.tryParse(time[0]) ?? 0) * 60 + (int.tryParse(time[1]) ?? 0) : 0;
    return (m - from) % 1440;
  }

  return [...trains]..sort((a, b) => minutes(a).compareTo(minutes(b)));
}

class _BoardRow extends StatelessWidget {
  const _BoardRow({required this.t});
  final BoardTrain t;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final train = repo.train(t.number);
    final starts = t.arrival.state == BoardState.starts || (t.arrival.scheduled == null && t.departure.scheduled != null);
    final ends = t.departure.state == BoardState.ends;
    // Arrival first, as in the timetable; departure below.
    final main = starts ? t.departure : t.arrival;
    final second = starts || ends ? null : t.departure;
    final colour = delayColour(context, t.delay, cancelled: t.cancelled);

    final route = t.route?.split('-').where((s) => s.isNotEmpty).toList() ?? const <String>[];
    final where = ends
        ? (route.isNotEmpty ? context.t('from_c', {'c': repo.stationName(route.first)}) : null)
        : (route.length > 1 ? context.t('to_c', {'c': repo.stationName(route.last)}) : null);

    final String label;
    if (t.cancelled) {
      label = context.t('cancelled');
    } else if (t.delay > 0) {
      label = context.t('late', {'t': formatDuration(t.delay)});
    } else {
      label = context.t('on_time');
    }
    final shown = t.worst;
    final expected = !t.cancelled && t.delay > 0 && shown.expected != null && shown.expected != shown.scheduled
        ? shown.expected
        : null;

    return InkWell(
      onTap: train == null ? null : () => openTrain(context, train),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          SizedBox(
            width: 56,
            child: Column(children: [
              Text(main.scheduled ?? '--', style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (second != null)
                Text(second.scheduled ?? '--', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: '${t.number}  ',
                    style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w800),
                  ),
                  TextSpan(text: train != null ? repo.trainName(train) : t.name),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cancelled ? const TextStyle(decoration: TextDecoration.lineThrough) : null,
              ),
              const SizedBox(height: 2),
              Text(
                [
                  ?where,
                  if (starts) context.t('starts'),
                  if (ends) context.t('ends'),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (t.platform != null)
              Text(
                context.t('pf', {'n': t.platform}),
                style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
            const SizedBox(height: 4),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 120), child: Tag(label, colour: colour)),
            if (expected != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(context.t('expected_at', {'t': expected}),
                    style: tt.labelSmall?.copyWith(color: colour, fontWeight: FontWeight.w600)),
              ),
          ]),
        ]),
      ),
    );
  }
}
