import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/alarm_service.dart';
import '../services/live_estimator.dart';
import '../widgets/common.dart';
import '../widgets/journey_date.dart';

/// Set an alarm that rings before the train reaches a station, and see the
/// alarms already set. Opened from a train, or from More without one.
class AlarmScreen extends StatefulWidget {
  const AlarmScreen({super.key, this.train, this.journeyDate, this.delay = 0});
  final Train? train;
  final DateTime? journeyDate;
  final int delay;

  @override
  State<AlarmScreen> createState() => _AlarmScreenState();
}

class _AlarmScreenState extends State<AlarmScreen> {
  late Train? _train = widget.train;
  late DateTime _date = widget.journeyDate ?? DateTime.now();
  late int _delay = widget.delay;
  int _before = 15;
  Stop? _stop;
  bool _saving = false;

  DateTime _arrival(Stop s) =>
      DateTime(_date.year, _date.month, _date.day).add(Duration(minutes: s.arrAbs + _delay));

  /// Stops the train has not reached yet.
  List<Stop> get _stopsAhead {
    final now = DateTime.now();
    return [
      for (final s in _train!.stops.skip(1))
        if (_arrival(s).isAfter(now)) s,
    ];
  }

  String _time(DateTime d) => formatHm(d.hour * 60 + d.minute);

  Future<void> _chooseTrain() async {
    final t = await pickTrain(context, title: context.t('which_train'));
    if (t == null || !mounted) return;
    setState(() {
      _train = t;
      _date = LiveEstimator.activeJourneyDate(t, DateTime.now());
      _delay = 0;
      _stop = null;
    });
  }

  Future<void> _chooseDate() async {
    final origin = RepoScope.of(context).stationName(_train!.origin.code);
    final d = await pickJourneyDate(context, selected: _date, origin: origin);
    if (d == null || !mounted) return;
    setState(() {
      // A delay belongs to one run of the train only.
      if (!DateUtils.isSameDay(d, _date)) _delay = 0;
      _date = d;
      if (_stop != null && !_arrival(_stop!).isAfter(DateTime.now())) _stop = null;
    });
  }

  Future<void> _chooseStop() async {
    final repo = RepoScope.of(context);
    final stops = _stopsAhead;
    final s = await showModalBottomSheet<Stop>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        maxChildSize: .95,
        builder: (context, scroll) => Column(children: [
          Text(context.t('which_station'),
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              controller: scroll,
              itemCount: stops.length,
              itemBuilder: (context, i) => ListTile(
                leading: const Icon(Icons.place_outlined),
                title: Text(repo.stationName(stops[i].code)),
                subtitle: Text('${stops[i].code} · ${context.date(_arrival(stops[i]))}'),
                trailing: Text(_time(_arrival(stops[i])), style: Theme.of(context).textTheme.titleMedium),
                selected: stops[i].code == _stop?.code,
                onTap: () => Navigator.pop(context, stops[i]),
              ),
            ),
          ),
        ]),
      ),
    );
    if (s != null && mounted) setState(() => _stop = s);
  }

  Future<void> _set() async {
    if (_stop == null) {
      // Show the ring time first; the next tap sets the alarm.
      return _chooseStop();
    }
    final stop = _stop!, train = _train!;
    final messenger = ScaffoldMessenger.of(context);
    final repo = RepoScope.of(context);
    final lang = repo.language;
    setState(() => _saving = true);
    String message;
    try {
      final result = await AlarmService.instance.add(
        train: train,
        stop: stop,
        journeyDate: _date,
        minutesBefore: _before,
        delay: _delay,
        title: translate(lang, 'alarm_title', {'c': repo.stationName(stop.code)}),
        body: translate(lang, 'alarm_body', {'train': '${train.number} ${repo.trainName(train)}'}),
      );
      final key = switch (result) {
        AlarmResult.set => 'alarm_set',
        AlarmResult.inexact => 'alarm_inexact',
        AlarmResult.tooLate => 'alarm_past',
        AlarmResult.denied => 'alarm_denied',
      };
      message = translate(lang, key, {'n': _before});
    } catch (_) {
      message = translate(lang, 'alarm_failed');
    }
    if (mounted) setState(() => _saving = false);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final service = AlarmService.instance;
    return Scaffold(
      appBar: AppBar(title: Text(context.t('station_alarm'))),
      body: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final alarms = service.upcoming;
          return ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 32), children: [
            PageFrame(
              maxWidth: 640,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Card(clipBehavior: Clip.antiAlias, child: _form(context)),
                const SizedBox(height: 12),
                Text(context.t(service.ringsWhenClosed ? 'alarm_note' : 'alarm_note_web'),
                    style: Theme.of(context).textTheme.bodySmall),
                if (alarms.isNotEmpty) ...[
                  SectionTitle(context.t('your_alarms')),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [for (final a in alarms) _alarmTile(context, a)]),
                  ),
                ],
              ]),
            ),
          ]);
        },
      ),
    );
  }

  Widget _form(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final train = _train;
    Widget row(IconData icon, String label, String value, VoidCallback onTap) => ListTile(
          leading: Icon(icon, color: cs.primary),
          title: Text(label, style: tt.bodySmall),
          subtitle: Text(value, style: tt.titleMedium),
          trailing: const Icon(Icons.expand_more_rounded),
          onTap: onTap,
        );

    if (train == null) {
      return ListTile(
        leading: Icon(Icons.train_rounded, color: cs.primary),
        title: Text(context.t('which_train')),
        subtitle: Text(context.t('find_train_sub')),
        trailing: const Icon(Icons.chevron_right),
        onTap: _chooseTrain,
      );
    }
    final over = _stopsAhead.isEmpty, runs = train.runsOn(_date.weekday);
    final ringAt = _stop == null ? null : _arrival(_stop!).subtract(Duration(minutes: _before));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      row(Icons.train_rounded, train.number, repo.trainName(train), _chooseTrain),
      row(Icons.event_rounded, context.t('journey_started'), context.date(_date), _chooseDate),
      if (over || !runs)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Text(runs ? context.t('alarm_over') : context.t('not_run', {'day': context.weekday(_date)}),
              style: tt.bodyMedium?.copyWith(color: cs.error)),
        )
      else ...[
        row(Icons.place_rounded, context.t('alarm_station'),
            _stop == null ? context.t('which_station') : repo.stationName(_stop!.code), _chooseStop),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(children: [
            Icon(Icons.alarm_rounded, color: cs.primary),
            const SizedBox(width: 16),
            Expanded(child: Text(context.t('ring_before', {'n': _before}), style: tt.titleMedium)),
          ]),
        ),
        Slider(
          value: _before.toDouble(),
          min: 5,
          max: 60,
          divisions: 11,
          label: '$_before',
          onChanged: (v) => setState(() => _before = v.round()),
        ),
        if (ringAt != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(context.t('alarm_rings', {'time': _time(ringAt), 'date': context.date(ringAt)}),
                textAlign: TextAlign.center,
                style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _saving ? null : _set,
            icon: const Icon(Icons.alarm_add_rounded),
            label: Text(context.t('set_alarm')),
          ),
        ),
      ],
    ]);
  }

  Widget _alarmTile(BuildContext context, StationAlarm a) {
    final repo = RepoScope.of(context);
    final train = repo.train(a.train);
    return ListTile(
      leading: const Icon(Icons.alarm_on_rounded),
      title: Text('${_time(a.ringAt)} · ${repo.stationName(a.station)}'),
      subtitle: Text('${context.date(a.ringAt)}\n${a.train} ${train == null ? '' : repo.trainName(train)}'),
      isThreeLine: true,
      trailing: IconButton(
        tooltip: context.t('delete_alarm'),
        icon: const Icon(Icons.delete_outline_rounded),
        onPressed: () => AlarmService.instance.remove(a),
      ),
    );
  }
}
