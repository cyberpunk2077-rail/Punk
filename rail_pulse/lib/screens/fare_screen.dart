import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/live_api_service.dart';
import '../widgets/common.dart';
import '../widgets/live_widgets.dart';

/// Fares for one train between two of its stops, class by class, with what
/// each price is made of. General or Tatkal.
class FareScreen extends StatefulWidget {
  const FareScreen({super.key, required this.train, this.from, this.to, this.api});
  final Train train;
  final String? from, to;
  final LiveApi? api;

  @override
  State<FareScreen> createState() => _FareScreenState();
}

class _FareScreenState extends State<FareScreen> {
  late int _from, _to;
  bool _tatkal = false;
  Future<FareQuote>? _answer;
  final _open = <String>{};

  List<Stop> get _stops => widget.train.stops;
  LiveApi get _api => widget.api ?? LiveApi.instance;

  @override
  void initState() {
    super.initState();
    final codes = _stops.map((s) => s.code).toList();
    _from = codes.indexOf(widget.from ?? '');
    if (_from < 0) _from = 0;
    _to = codes.indexOf(widget.to ?? '', _from + 1);
    if (_to < 0) _to = _stops.length - 1;
    _ask();
  }

  void _ask() {
    _open.clear();
    _answer = _api.fare(widget.train.number, _stops[_from].code, _stops[_to].code, tatkal: _tatkal);
  }

  void _change(VoidCallback f) => setState(() {
        f();
        _ask();
      });

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final t = widget.train;

    DropdownButtonFormField<int> stopPicker(String label, int value, Iterable<int> choices, ValueChanged<int> onPick) =>
        DropdownButtonFormField<int>(
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
          items: [
            for (final i in choices)
              DropdownMenuItem(
                value: i,
                child: Text('${repo.stationName(_stops[i].code)} (${_stops[i].code})', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (i) => i == null ? null : onPick(i),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text.rich(
          TextSpan(children: [
            TextSpan(text: '${context.t('fares')}  ', style: const TextStyle(fontWeight: FontWeight.w700)),
            TextSpan(text: '${t.number} ${repo.trainName(t)}', style: tt.bodyMedium),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
          children: [
            PageFrame(
              maxWidth: 720,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      stopPicker(context.t('from'), _from, [for (var i = 0; i < _stops.length - 1; i++) i], (i) => _change(() {
                            _from = i;
                            if (_to <= i) _to = _stops.length - 1;
                          })),
                      const SizedBox(height: 12),
                      stopPicker(context.t('to'), _to, [for (var i = _from + 1; i < _stops.length; i++) i], (i) => _change(() => _to = i)),
                      const SizedBox(height: 12),
                      SegmentedButton<bool>(
                        segments: [
                          ButtonSegment(value: false, label: Text(context.t('fare_general'))),
                          ButtonSegment(value: true, label: Text(context.t('fare_tatkal'))),
                        ],
                        selected: {_tatkal},
                        onSelectionChanged: (s) => _change(() => _tatkal = s.first),
                      ),
                    ]),
                  ),
                ),
                FutureBuilder<FareQuote>(
                  future: _answer,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
                    }
                    if (snap.hasError) return LiveProblemView(error: snap.error!, onRetry: () => setState(_ask));
                    final q = snap.data!;
                    if (q.classes.isEmpty) return EmptyState(icon: Icons.currency_rupee_rounded, title: context.t('fare_none'));
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SectionTitle(
                        q.km == null ? context.t('fares') : '${context.t('fares')} · ${q.km} km',
                      ),
                      for (final c in q.classes) _classCard(context, c, cs, tt),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                        child: Text(context.t('fare_note'), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      ),
                    ]);
                  },
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _classCard(BuildContext context, ClassFare c, ColorScheme cs, TextTheme tt) {
    final open = _open.contains(c.code);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: c.parts.isEmpty ? null : () => setState(() => open ? _open.remove(c.code) : _open.add(c.code)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Column(children: [
            Row(children: [
              Container(
                width: 48,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(10)),
                child: Text(c.code,
                    textAlign: TextAlign.center,
                    style: tt.titleSmall?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 14),
              Expanded(child: Text(c.name ?? c.code, style: tt.titleSmall)),
              Text('₹${rupees(c.total)}', style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              if (c.parts.isNotEmpty)
                Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: cs.onSurfaceVariant),
            ]),
            if (open) ...[
              const Divider(height: 22),
              for (final p in c.parts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(child: Text(context.t(p.key), style: tt.bodyMedium)),
                    Text('₹${rupees(p.amount)}', style: tt.bodyMedium),
                    const SizedBox(width: 24),
                  ]),
                ),
              const Divider(height: 16),
              Row(children: [
                Expanded(child: Text(context.t('fare_total'), style: tt.titleSmall)),
                Text('₹${rupees(c.total)}', style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(width: 24),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

/// 5335 -> "5,335"; 123456 -> "1,23,456" (Indian grouping).
String rupees(int n) {
  final s = '$n';
  if (s.length <= 3) return s;
  final last = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final groups = <String>[];
  while (rest.length > 2) {
    groups.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) groups.insert(0, rest);
  return '${groups.join(',')},$last';
}
