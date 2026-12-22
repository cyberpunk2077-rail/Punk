import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../widgets/common.dart';

/// Quick date choices used on Home and on the results page.
enum When { today, tomorrow, any, custom }

DateTime? dateFor(When w, DateTime? custom) {
  final n = DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  return switch (w) {
    When.today => today,
    When.tomorrow => today.add(const Duration(days: 1)),
    When.any => null,
    When.custom => custom,
  };
}

/// Today / Tomorrow / Pick date chips. Calls [onChanged] with the new choice.
class DateChips extends StatelessWidget {
  const DateChips({super.key, required this.when, required this.custom, required this.onChanged, this.showAny = false});
  final When when;
  final DateTime? custom;
  final bool showAny;
  final void Function(When when, DateTime? custom) onChanged;

  @override
  Widget build(BuildContext context) {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);

    Future<void> pick() async {
      final d = await showDatePicker(
        context: context,
        firstDate: today,
        lastDate: today.add(const Duration(days: 120)),
        initialDate: custom ?? today.add(const Duration(days: 2)),
        helpText: context.t('journey_date'),
      );
      if (d != null) onChanged(When.custom, d);
    }

    // Always one row: equal-width options whose text shrinks to fit.
    final options = [
      DateOption(
          label: context.t('today'), selected: when == When.today, onTap: () => onChanged(When.today, custom)),
      DateOption(
          label: context.t('tomorrow'),
          selected: when == When.tomorrow,
          onTap: () => onChanged(When.tomorrow, custom)),
      if (showAny)
        DateOption(
            label: context.t('any_day'), selected: when == When.any, onTap: () => onChanged(When.any, custom)),
      DateOption(
        icon: Icons.calendar_month_rounded,
        label: when == When.custom && custom != null ? context.date(custom!) : context.t('pick_date'),
        selected: when == When.custom,
        onTap: pick,
      ),
    ];
    return DateOptionRow(options);
  }
}

enum _Sort { departure, duration, arrival }

/// Trains running from one station to another.
class BetweenResultsScreen extends StatefulWidget {
  const BetweenResultsScreen({super.key, required this.from, required this.to, this.when = When.today, this.custom});
  final Station from, to;
  final When when;
  final DateTime? custom;

  @override
  State<BetweenResultsScreen> createState() => _BetweenResultsScreenState();
}

class _BetweenResultsScreenState extends State<BetweenResultsScreen> {
  late When _when = widget.when;
  late DateTime? _custom = widget.custom;
  _Sort _sort = _Sort.departure;
  String? _cacheKey;
  List<Connection> _cache = const [];
  List<ConnectingJourney> _chains = const [];
  String? _fromSt, _toSt; // station filters, null = all

  /// A horizontally scrolling row of station filter chips: All + each code.
  Widget _stationFilter(BuildContext context, String label, List<String> codes, String? selected,
      ValueChanged<String?> onSelected) {
    final repo = RepoScope.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          Text('$label:', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(width: 8),
          for (final code in [null, ...codes])
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: ChoiceChip(
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    code == null ? context.t('st_all') : repo.stationName(code),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                selected: selected == code,
                onSelected: (_) => onSelected(code),
              ),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final date = dateFor(_when, _custom);

    // Also trains from/to other main stations of the city; set on the More screen.
    final nearby = repo.includeNearby;
    final key = '${date?.millisecondsSinceEpoch}|$nearby';
    if (_cacheKey != key) {
      _cacheKey = key;
      _cache = nearby
          ? repo.trainsBetweenNearby(widget.from.code, widget.to.code, date: date)
          : repo.trainsBetween(widget.from.code, widget.to.code, date: date);
      _chains = repo.connectingTrains(
        widget.from.code,
        widget.to.code,
        date: date,
        includeNearby: nearby,
        maxChanges: 3,
        limit: 15,
      );
    }
    final all = _cache;
    final chains = _chains;
    final fromCode = widget.from.code, toCode = widget.to.code;

    // Stations the results actually use, the picked one first.
    List<String> used(Iterable<String> codes, String picked) {
      final set = codes.toSet();
      return [if (set.remove(picked)) picked, ...set];
    }

    final fromCodes = used(all.map((c) => c.from.code), fromCode);
    final toCodes = used(all.map((c) => c.to.code), toCode);
    final fromSt = fromCodes.contains(_fromSt) ? _fromSt : null;
    final toSt = toCodes.contains(_toSt) ? _toSt : null;
    final fromKm = {for (final (st, km) in repo.nearbyStations(fromCode)) st.code: km};
    final toKm = {for (final (st, km) in repo.nearbyStations(toCode)) st.code: km};

    final results = all
        .where((c) =>
            (fromSt == null || c.from.code == fromSt) &&
            (toSt == null || c.to.code == toSt))
        .toList();
    switch (_sort) {
      case _Sort.duration:
        results.sort((a, b) => a.duration.compareTo(b.duration));
      case _Sort.arrival:
        results.sort((a, b) => (a.to.arrAbs % 1440).compareTo(b.to.arrAbs % 1440));
      case _Sort.departure:
        break;
    }

    final n = results.length;
    final nNearby = results.where((c) => c.from.code != fromCode || c.to.code != toCode).length;
    final countText = switch (_when) {
          When.today => context.t('n_today', {'n': n}),
          When.tomorrow => context.t('n_tomorrow', {'n': n}),
          When.any => context.t('n_any', {'n': n}),
          When.custom => context.t('n_on', {'n': n, 'date': context.date(_custom!)}),
        } +
        (nNearby > 0 ? ' · ${context.t('n_nearby', {'n': nNearby})}' : '');

    List<String> notesFor(Connection c) => [
          if (c.from.code != fromCode)
            context.t('from_near', {
              'c': repo.stationName(c.from.code),
              'km': fromKm[c.from.code] ?? '?',
              'b': repo.stationTitle(widget.from),
            }),
          if (c.to.code != toCode)
            context.t('to_near', {
              'c': repo.stationName(c.to.code),
              'km': toKm[c.to.code] ?? '?',
              'b': repo.stationTitle(widget.to),
            }),
        ];

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            Flexible(child: Text(widget.from.code, overflow: TextOverflow.ellipsis)),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Icon(Icons.arrow_forward_rounded, size: 20),
            ),
            Flexible(child: Text(widget.to.code, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: context.t('return_journey'),
            icon: const Icon(Icons.swap_horiz_rounded),
            onPressed: () => Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                builder: (_) => BetweenResultsScreen(from: widget.to, to: widget.from, when: _when, custom: _custom),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 900 ? 2 : 1;
            final pad = framePad(c.maxWidth, cols > 1 ? 1400 : 1200);
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 4, pad, 0),
                  sliver: SliverList.list(
                    children: [
                      Text(
                        '${repo.stationTitle(widget.from)}  →  ${repo.stationTitle(widget.to)}',
                        style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      DateChips(
                        when: _when,
                        custom: _custom,
                        showAny: true,
                        onChanged: (w, c) => setState(() {
                          _when = w;
                          _custom = c;
                        }),
                      ),
                      if (fromCodes.length > 1)
                        _stationFilter(context, context.t('from'), fromCodes, fromSt, (c) => setState(() => _fromSt = c)),
                      if (toCodes.length > 1)
                        _stationFilter(context, context.t('to'), toCodes, toSt, (c) => setState(() => _toSt = c)),
                      SectionTitle(
                        countText,
                        trailing: PopupMenuButton<_Sort>(
                          initialValue: _sort,
                          onSelected: (s) => setState(() => _sort = s),
                          itemBuilder: (_) => [
                            PopupMenuItem(value: _Sort.departure, child: Text(context.t('leaves_first'))),
                            PopupMenuItem(value: _Sort.arrival, child: Text(context.t('arrives_first'))),
                            PopupMenuItem(value: _Sort.duration, child: Text(context.t('fastest_first'))),
                          ],
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.sort, size: 18, color: cs.primary),
                              const SizedBox(width: 4),
                              Text(context.t('sort'), style: tt.labelLarge?.copyWith(color: cs.primary)),
                            ],
                          ),
                        ),
                      ),
                      if (date != null && results.any((c) => !c.train.daysKnown))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            context.t('days_note'),
                            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      if (results.isEmpty)
                        EmptyState(
                          icon: Icons.search_off,
                          title: context.t('no_direct'),
                          message: context.t('no_direct_msg'),
                        ),
                    ],
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 0, pad, chains.isEmpty ? 32 : 12),
                  sliver: LazyColumns(
                    itemCount: results.length,
                    columns: cols,
                    itemBuilder: (_, i) {
                      final r = results[i];
                      return TrainCard(
                        key: ValueKey(r.train.number),
                        train: r.train,
                        from: r.from,
                        to: r.to,
                        notes: notesFor(r),
                      );
                    },
                  ),
                ),
                if (chains.isNotEmpty) ...[
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 4, pad, 0),
                    sliver: SliverToBoxAdapter(
                      child: SectionTitle(
                        'Connecting trains (up to 3 changes)',
                        trailing: Text(
                          '${chains.length} · fastest first',
                          style: tt.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 32),
                    sliver: LazyColumns(
                      itemCount: chains.length,
                      columns: cols,
                      gap: 12,
                      itemBuilder: (_, i) => _ConnectingJourneyCard(
                        journey: chains[i],
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ConnectingJourneyCard extends StatelessWidget {
  const _ConnectingJourneyCard({required this.journey});
  final ConnectingJourney journey;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final j = journey;
    final changeText = j.changes == 1 ? '1 change' : '${j.changes} changes';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Summary header: total time (journey + waiting), wait time, change count.
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    changeText,
                    style: tt.labelSmall?.copyWith(
                      color: cs.onPrimaryContainer,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Total ${formatDuration(j.totalMinutes)}  ·  Wait ${formatDuration(j.totalWaitMinutes)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelMedium?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${j.totalKm} km',
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${formatHm(j.departClock)} → ${formatHm(j.arriveClock)}${j.dayShift > 0 ? ' +${j.dayShift}' : ''}',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const Divider(height: 18),
            // Legs + transfer bars.
            for (var k = 0; k < j.legs.length; k++) ...[
              if (k > 0) _TransferBar(hubCode: j.legs[k].from.code, waitMinutes: j.legs[k].waitBefore),
              _LegTile(leg: j.legs[k], stationName: repo.stationName),
            ],
          ],
        ),
      ),
    );
  }
}

class _TransferBar extends StatelessWidget {
  const _TransferBar({required this.hubCode, required this.waitMinutes});
  final String hubCode;
  final int waitMinutes;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: .7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.transfer_within_a_station_rounded, size: 16, color: cs.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Change at ${repo.stationName(hubCode)} ($hubCode)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '${formatDuration(waitMinutes)} wait',
            style: tt.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _LegTile extends StatelessWidget {
  const _LegTile({required this.leg, required this.stationName});
  final JourneyLeg leg;
  final String Function(String code) stationName;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isVb = leg.train.type == 'Vande Bharat';
    final accent = isVb ? tone(context, const Color(0xFFE65100)) : cs.primary;

    return Material(
      color: isVb
          ? (isDark ? const Color(0xFF3A2410) : const Color(0xFFFFF3E0))
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => openTrain(context, leg.train),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: isVb ? 8 : 2, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    leg.train.number,
                    style: tt.labelLarge?.copyWith(color: accent, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      repo.trainName(leg.train),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 108),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerEnd,
                      child: TypeBadge(leg.train.type),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Text(
                    '${formatHm(leg.from.depAbs)} ${leg.from.code}',
                    style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.arrow_forward_rounded, size: 13, color: cs.onSurfaceVariant),
                  ),
                  Text(
                    '${formatHm(leg.to.arrAbs)} ${leg.to.code}',
                    style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Text(
                    '${formatDuration(leg.duration)} · ${leg.km} km',
                    style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
