import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../data/rail_repository.dart';
import '../models/models.dart';
import '../services/live_api_service.dart';
import '../widgets/common.dart';
import '../widgets/live_board.dart';

class StationsScreen extends StatefulWidget {
  const StationsScreen({super.key});

  @override
  State<StationsScreen> createState() => _StationsScreenState();
}

class _StationsScreenState extends State<StationsScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final list = repo.searchStations(_q);
    return TabPage(
      title: context.t('station_tt'),
      header: [
        TextField(
          decoration: InputDecoration(hintText: context.t('station_hint'), prefixIcon: const Icon(Icons.search)),
          onChanged: (v) => setState(() => _q = v),
        ),
        const SizedBox(height: 12),
        if (_q.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(
              context.t('busiest', {'n': repo.stations.length}),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
        if (list.isEmpty) EmptyState(icon: Icons.search_off, title: context.t('no_stations')),
      ],
      maxColumns: 2,
      itemCount: list.length,
      itemBuilder: (context, i) {
        final st = list[i];
        return Card(
          key: ValueKey(st.code),
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: CircleAvatar(
              child: FittedBox(
                child: Padding(padding: const EdgeInsets.all(4), child: Text(st.code)),
              ),
            ),
            title: Text(repo.stationTitle(st), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              [
                if (st.state.isNotEmpty) st.state,
                context.t('n_trains', {'n': repo.trainCountAt(st.code)}),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => StationTimetableScreen(station: st))),
          ),
        );
      },
    );
  }
}

class StationTimetableScreen extends StatefulWidget {
  const StationTimetableScreen({super.key, required this.station});
  final Station station;

  @override
  State<StationTimetableScreen> createState() => _StationTimetableScreenState();
}

class _StationTimetableScreenState extends State<StationTimetableScreen> {
  int? _windowHours = 8; // null = whole day

  /// Live arrivals and departures (when the live data server is set up), or
  /// the timetable.
  bool _live = LiveApi.instance.isSetUp;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final now = DateTime.now();
    final nowMin = now.hour * 60 + now.minute;

    var rows = repo.stationTimetable(widget.station.code);
    if (_windowHours != null) {
      rows =
          rows.where((r) {
            final m = r.$2.arrAbs % 1440;
            final diff = (m - nowMin + 1440) % 1440;
            return diff <= _windowHours! * 60;
          }).toList()..sort(
            (a, b) =>
                ((a.$2.arrAbs % 1440 - nowMin + 1440) % 1440).compareTo((b.$2.arrAbs % 1440 - nowMin + 1440) % 1440),
          );
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(RepoScope.of(context).stationTitle(widget.station)),
            Text(
              [widget.station.code, if (widget.station.state.isNotEmpty) widget.station.state].join(' · '),
              style: tt.bodySmall,
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, c) {
            final pad = framePad(c.maxWidth, 1280);
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 12),
                  sliver: SliverList.list(
                    children: [
                      if (LiveApi.instance.isSetUp) ...[
                        SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(value: true, icon: const Icon(Icons.sensors_rounded), label: Text(context.t('live_board'))),
                            ButtonSegment(value: false, icon: const Icon(Icons.schedule_rounded), label: Text(context.t('timetable'))),
                          ],
                          selected: {_live},
                          onSelectionChanged: (s) => setState(() {
                            _live = s.first;
                            if (_live && _windowHours == null) _windowHours = 8;
                          }),
                        ),
                        const SizedBox(height: 10),
                      ],
                      SegmentedButton<int?>(
                        segments: [
                          for (final h in const [2, 4, 8])
                            ButtonSegment(value: h, label: Text(context.t('hours', {'n': h}))),
                          if (!_live) ButtonSegment(value: null, label: Text(context.t('all_day'))),
                        ],
                        selected: {_windowHours},
                        onSelectionChanged: (s) => setState(() => _windowHours = s.first),
                      ),
                      if (_live)
                        LiveBoard(key: ValueKey('${widget.station.code}-$_windowHours'), code: widget.station.code, hours: _windowHours ?? 8)
                      else if (rows.isEmpty) ...[
                        const SizedBox(height: 12),
                        EmptyState(
                          icon: Icons.schedule,
                          title: context.t('no_window'),
                          message: _windowHours == null ? null : context.t('longer_window'),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!_live && rows.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 32),
                    sliver: DecoratedSliver(
                      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(16)),
                      sliver: SliverList.separated(
                        itemCount: rows.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) => _row(context, rows[i].$1, rows[i].$2, repo, cs, tt),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _row(BuildContext context, Train t, Stop s, RailRepository repo, ColorScheme cs, TextTheme tt) {
    final role = s.isOrigin
        ? context.t('starts')
        : s.isDestination
        ? context.t('ends')
        : null;
    final toward = s.isDestination
        ? context.t('from_c', {'c': repo.stationName(t.origin.code)})
        : context.t('to_c', {'c': repo.stationName(t.destination.code)});
    return InkWell(
      onTap: () => openTrain(context, t),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              child: Column(
                children: [
                  Text(
                    s.arr == null ? '--' : formatHm(s.arrAbs),
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    s.dep == null ? '--' : formatHm(s.depAbs),
                    style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(
                        text: '${t.number}  ',
                        style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w800),
                      ),
                      TextSpan(text: repo.trainName(t)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$toward · ${context.runDays(t)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (s.platform != null) Text(context.t('pf', {'n': s.platform}), style: tt.labelLarge),
                if (role != null)
                  Text(
                    role,
                    style: tt.labelSmall?.copyWith(color: cs.tertiary, fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
