import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../data/rail_repository.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../services/alarm_service.dart';
import '../services/live_api_service.dart';
import '../services/gps_locator.dart';
import '../services/live_estimator.dart';
import '../services/route_points.dart';
import '../widgets/common.dart';
import '../widgets/journey_date.dart';
import '../widgets/live_footer.dart';
import '../widgets/route_timeline.dart';
import 'alarm_screen.dart';
import 'coach_screen.dart';
import 'fare_screen.dart';
import 'train_map_screen.dart';

class TrainDetailScreen extends StatefulWidget {
  const TrainDetailScreen({super.key, required this.train});
  final Train train;

  @override
  State<TrainDetailScreen> createState() => _TrainDetailScreenState();
}

class _TrainDetailScreenState extends State<TrainDetailScreen> {
  late DateTime _journeyDate;
  int _delay = 0;
  bool _delaySeededFromFeed = false;
  bool _delayFromGps = false;
  GpsFix? _fix;
  bool _locating = false;
  Timer? _ticker;
  // Live running status from irctc.dev, through Rail Mate's server.
  TrainRun? _run;
  RunPlace? _place;
  Map<int, RunStop> _runStops = const {}; // the run's entry for each of our stops
  String? _runNote; // text key, when live status could not be shown
  bool _runBusy = false;
  bool _delayByHand = false; // the user set the delay: live data leaves it alone
  Timer? _runTimer;
  // Coach order and booked platforms, from RailCore through the same server.
  Rake? _rake;
  Map<String, String> _platforms = const {};
  // RailCore's line: the stations the train runs through, with booked times.
  List<LinePoint>? _line;
  final _liveScroll = ScrollController();
  final _currentStop = GlobalKey();

  Train get t => widget.train;

  @override
  void initState() {
    super.initState();
    _journeyDate = LiveEstimator.activeJourneyDate(t, DateTime.now());
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToCurrent();
      _loadRun();
      _loadExtras();
    });
    _runTimer = Timer.periodic(const Duration(minutes: 2), (_) => _loadRun());
  }

  /// Asks where this run is now, for a run that is on the move or about to
  /// start; other days have nothing live to show and cost nothing.
  Future<void> _loadRun() async {
    final api = LiveApi.instance;
    if (!api.isSetUp || _runBusy || !mounted) return;
    final now = DateTime.now();
    final date = _journeyDate;
    final daysAgo = DateUtils.dateOnly(now).difference(DateUtils.dateOnly(date)).inDays;
    final start = DateUtils.dateOnly(date);
    final startsIn = start.add(Duration(minutes: t.origin.depAbs)).difference(now).inMinutes;
    final endedAgo = now.difference(start.add(Duration(minutes: t.destination.arrAbs + _delay))).inMinutes;
    if (daysAgo < 0 || daysAgo > 4 || startsIn > 180 || endedAgo > 360 || (_run?.finished ?? false)) return;
    _runBusy = true;
    try {
      final run = await api.train(t.number, date);
      if (!mounted || date != _journeyDate) return;
      final repo = RepoScope.of(context);
      String nameOf(String c) => repo.station(c)?.name ?? c;
      final place = placeOnRoute(run, t, nameOf);
      final stops = matchStops(run, t, nameOf);
      setState(() {
        _run = run;
        _place = place;
        _runStops = stops;
        _runNote = null;
        if (!_delayByHand) {
          _delay = fitDelay(run, place, t, date, DateTime.now());
          _fix = null;
          _delayFromGps = false;
        }
      });
      if (!_delayByHand) _moveAlarms();
    } on LiveApiError catch (e) {
      if (!mounted || date != _journeyDate) return;
      setState(() => _runNote = e.problem == LiveApiProblem.notFound ? 'run_none' : e.textKey);
    } finally {
      _runBusy = false;
    }
  }

  /// Coach order and platforms: the same for every run, so asked once.
  /// Without them the page simply shows the app's own timetable.
  void _loadExtras() {
    final api = LiveApi.instance;
    if (!api.isSetUp) return;
    api.coach(t.number).then((r) {
      if (mounted && r.coaches.isNotEmpty) setState(() => _rake = r);
    }, onError: (_) {});
    api.platforms(t.number).then((p) {
      if (mounted && p.isNotEmpty) setState(() => _platforms = p);
    }, onError: (_) {});
    api.line(t.number).then((l) {
      if (mounted && l != null) setState(() => _line = l);
    }, onError: (_) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_delaySeededFromFeed) {
      _delaySeededFromFeed = true;
      final live = RepoScope.of(context).liveDelayFor(t.number);
      if (live != null && live > 0) _delay = live;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _runTimer?.cancel();
    _liveScroll.dispose();
    super.dispose();
  }

  /// Brings the stop the train is at (or just left) into view. Rows are built
  /// lazily, so step down until the row exists, then glide to it.
  Future<void> _scrollToCurrent() async {
    final pos = LiveEstimator.estimate(t, _journeyDate, DateTime.now(), delay: _delay);
    if (pos.state == LiveState.notStarted || pos.lastIndex < 2) return;
    for (var step = 0; step < 40 && mounted; step++) {
      final ctx = _currentStop.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx,
            alignment: .3, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
        return;
      }
      if (!_liveScroll.hasClients) return;
      final max = _liveScroll.position.maxScrollExtent;
      if (_liveScroll.offset >= max) return;
      _liveScroll.jumpTo(math.min(max, _liveScroll.offset + 500));
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    final messenger = ScaffoldMessenger.of(context);
    final repo = RepoScope.of(context);
    final lang = repo.language;
    try {
      final p = await GpsLocator.currentPosition();
      final fix = GpsLocator.locate(repo, t, _journeyDate, p.latitude, p.longitude, DateTime.now());
      if (!mounted) return;
      if (fix == null || fix.offRouteKm > 25) {
        messenger.showSnackBar(SnackBar(
          content: Text(fix == null
              ? translate(lang, 'gps_nomatch')
              : translate(lang, 'gps_far', {'km': fix.offRouteKm.round()})),
        ));
      } else {
        setState(() {
          _fix = fix;
          _delay = fix.delay;
          _delayFromGps = true;
          _delayByHand = true;
        });
        _moveAlarms();
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(translate(lang, '$e'))));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// The stations around a moving train: exact from the live run when it has
  /// a position, else worked out from the timetable estimate.
  RouteNearby? _near(LivePosition pos, RailRepository repo) {
    final at = _liveRun?.position;
    if (at?.km case final km?) {
      RoutePoint? point(RunPoint? p, int side) => p?.away == null
          ? null
          : RoutePoint(code: p!.code, name: p.name, km: km + side * p.away!, stops: p.stops);
      return RouteNearby(last: point(at!.last, -1), next: point(at.next, 1), nextStop: point(at.nextStop, 1), km: km);
    }
    return pos.state == LiveState.running ? nearbyOnRoute(routePoints(t, repo), pos.km) : null;
  }

  /// Booked platforms, with the live run's expected ones on top.
  Map<String, String> get _allPlatforms {
    final live = {
      for (final s in (_liveRun?.stops ?? const <RunStop>[]))
        if (s.code != null && s.platform != null) s.code!: s.platform!,
    };
    return live.isEmpty ? _platforms : {..._platforms, ...live};
  }

  /// Live data, while it is what the page shows (not a delay set by hand).
  TrainRun? get _liveRun => _delayByHand ? null : _run;
  RunPlace? get _livePlace => _delayByHand ? null : _place;

  /// Keeps alarms for this run in step with the delay shown here.
  void _moveAlarms() => unawaited(AlarmService.instance.updateDelay(t.number, _journeyDate, _delay));

  Future<void> _changeDate() async {
    final d = await pickJourneyDate(context,
        selected: _journeyDate, origin: RepoScope.of(context).stationName(t.origin.code));
    if (d == null || !mounted || DateUtils.isSameDay(d, _journeyDate)) return;
    setState(() {
      _journeyDate = d;
      // The delay and GPS fix belonged to the other run.
      _fix = null;
      _delay = 0;
      _delayFromGps = false;
      _delayByHand = false;
      _run = null;
      _place = null;
      _runStops = const {};
      _runNote = null;
    });
    _loadRun();
  }

  void _openAlarm() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AlarmScreen(train: t, journeyDate: _journeyDate, delay: _delay),
      ));

  Future<void> _share() async {
    final repo = RepoScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final copied = context.t('copied');
    final pos = LiveEstimator.estimate(t, _journeyDate, DateTime.now(), delay: _delay);
    final (headline, sub) = _statusText(context, t, pos, _livePlace);
    final text = [
      '${t.number} ${repo.trainName(t)}',
      '${repo.stationName(t.origin.code)} → ${repo.stationName(t.destination.code)}',
      '${context.t('journey_started')}: ${context.date(_journeyDate)}',
      '$headline${sub.isEmpty ? '' : ' · $sub'} (${_delayText(context, pos.delay)})',
      '${context.t(_liveRun != null ? 'run_live' : _fix != null ? 'gps_estimate' : 'tt_estimate')} · Rail Mate',
    ].join('\n');
    final box = context.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(ShareParams(
        text: text,
        mailToFallbackEnabled: false,
        // Tablets anchor the share sheet to a point on screen.
        sharePositionOrigin:
            box == null ? null : box.localToGlobal(Offset(box.size.width / 2, 100)) & const Size(1, 1),
      ));
    } catch (_) {
      // Browsers without a share sheet: copy instead.
      await Clipboard.setData(ClipboardData(text: text));
      messenger.showSnackBar(SnackBar(content: Text(copied)));
    }
  }

  /// Coach order and seat layouts, with the train's facts below.
  void _openCoaches() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CoachScreen(train: t, rake: _rake, about: _TrainInfo(train: t, embedded: true)),
      ));

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fav = repo.isFavourite(t.number);
    // Same colours as the home page header.
    final colors = dark
        ? [cs.primaryContainer, cs.surfaceContainerHigh]
        : [cs.primary, Color.lerp(cs.primary, cs.tertiary, .55)!];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        foregroundColor: Colors.white,
        // The status bar sits above this header, on the page background.
        systemOverlayStyle: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        flexibleSpace: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
          ),
          child: const SizedBox.expand(),
        ),
        title: Text.rich(
          TextSpan(children: [
            TextSpan(text: t.number, style: const TextStyle(fontWeight: FontWeight.w800)),
            TextSpan(text: '  ${repo.trainName(t)}', style: const TextStyle(fontWeight: FontWeight.w500)),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 19, color: Colors.white),
        ),
        actions: [
          if (LiveApi.instance.isSetUp)
            IconButton(
              tooltip: context.t('fares'),
              icon: const Icon(Icons.currency_rupee_rounded),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FareScreen(train: t))),
            ),
          IconButton(
            tooltip: 'Locate train on map',
            icon: const Icon(Icons.map_outlined),
            onPressed: () {
              final pos = LiveEstimator.estimate(t, _journeyDate, DateTime.now(), delay: _delay);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => TrainMapScreen(train: t, journeyDate: _journeyDate, pos: pos),
                ),
              );
            },
          ),
          IconButton(
            tooltip: context.t(fav ? 'unsave_train' : 'save_train'),
            icon: Icon(fav ? Icons.bookmark_rounded : Icons.bookmark_add_outlined),
            onPressed: () => repo.toggleFavourite(t.number),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
                child: Row(children: [
                  Expanded(
                    flex: 5,
                    child: _HeaderButton(
                      icon: Icons.arrow_drop_down_rounded,
                      iconLast: true,
                      filled: true,
                      label: journeyDayLabel(context, _journeyDate),
                      onTap: _changeDate,
                    ),
                  ),
                  for (final (icon, label, onTap) in [
                    (Icons.alarm_rounded, 'alarm', _openAlarm),
                    (Icons.event_seat_rounded, 'coaches', _openCoaches),
                    (Icons.share_rounded, 'share', _share),
                  ]) ...[
                    const SizedBox(width: 6),
                    Expanded(flex: 4, child: _HeaderButton(icon: icon, label: context.t(label), onTap: onTap)),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
      body: _live(context),
      // Always in view: where the train last left, and the delay.
      bottomNavigationBar: Builder(builder: (context) {
        final pos = LiveEstimator.estimate(t, _journeyDate, DateTime.now(), delay: _delay);
        return LiveFooter(
          train: t,
          journeyDate: _journeyDate,
          pos: pos,
          place: _livePlace,
          near: _near(pos, repo),
        );
      }),
    );
  }

  Widget _live(BuildContext context) {
    final now = DateTime.now();
    final pos = LiveEstimator.estimate(t, _journeyDate, now, delay: _delay);
    final repo = RepoScope.of(context);
    final exc = repo
        .exceptionsFor(t.number)
        .where((e) => DateUtils.isSameDay(e.date, _journeyDate))
        .toList();
    final liveCancelled = repo.isLiveCancelled(t.number);

    final controls = <Widget>[
      if (liveCancelled)
        _Banner(
          icon: Icons.cancel_rounded,
          color: Theme.of(context).colorScheme.error,
          text: 'Cancelled in live delay feed.',
        ),
      if (!t.runsOn(_journeyDate.weekday))
        _Banner(
          icon: Icons.event_busy,
          color: Theme.of(context).colorScheme.error,
          text: context.t('not_run', {'day': context.weekday(_journeyDate)}),
        ),
      for (final e in exc)
        _Banner(
          icon: Icons.warning_amber_rounded,
          color: tone(context, Colors.orange.shade800),
          text: '${context.exceptionLabel(e.kind)}: ${e.detail}${e.demo ? '  ${context.t('demo_tag')}' : ''}',
        ),
      _StatusCard(
        train: t,
        pos: pos,
        fix: _fix,
        run: _liveRun,
        place: _livePlace,
        near: _near(pos, repo),
      ),
      if (_runNote != null && !_delayByHand)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Icon(Icons.cloud_off_rounded, size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(child: Text(context.t(_runNote!), style: Theme.of(context).textTheme.bodySmall)),
          ]),
        ),
      const SizedBox(height: 12),
      _DelayControl(
        delay: _delay,
        fromGps: _delayFromGps,
        fromLive: _liveRun != null,
        locating: _locating,
        onChanged: (v) {
          setState(() {
            _delay = v;
            _delayFromGps = false;
            _delayByHand = true;
          });
          _moveAlarms();
        },
        onLocate: _locate,
      ),
      const SizedBox(height: 10),
      FilledButton.tonalIcon(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TrainMapScreen(train: t, journeyDate: _journeyDate, pos: pos),
          ),
        ),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(46),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        icon: const Icon(Icons.map_rounded),
        label: const Text(
          'Locate train on map',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    ];
    final note = Text(context.t('estimate_note'), style: Theme.of(context).textTheme.bodySmall);
    final timeline = RouteTimeline(
      train: t,
      live: pos,
      currentKey: _currentStop,
      platforms: _allPlatforms,
      runStops: _liveRun == null ? const {} : _runStops,
      line: _line,
      run: _liveRun,
    );

    return _TwoPane(
      controller: _liveScroll,
      side: [...controls, const SizedBox(height: 12), note],
      header: [...controls, SectionTitle(context.t('route'))],
      timeline: timeline,
      footer: Padding(padding: const EdgeInsets.only(top: 12), child: note),
    );
  }
}

/// Train page layout. Phones and tablets: one scrolling column of [header]
/// then the [timeline]. Wide screens: [side] in a fixed left panel and the
/// timeline scrolling on its own on the right.
class _TwoPane extends StatelessWidget {
  const _TwoPane({required this.side, required this.header, required this.timeline, this.footer, this.controller});
  final List<Widget> side, header;
  final Widget timeline;
  final Widget? footer;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    if (context.isExpanded) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 420,
          child: ListView(padding: const EdgeInsets.fromLTRB(24, 20, 16, 32), children: side),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: LayoutBuilder(builder: (context, c) {
            final pad = framePad(c.maxWidth, 1200);
            return CustomScrollView(controller: controller, slivers: [
              SliverPadding(padding: EdgeInsets.fromLTRB(pad, 20, pad, 32), sliver: timeline),
            ]);
          }),
        ),
      ]);
    }
    return LayoutBuilder(builder: (context, c) {
      final pad = framePad(c.maxWidth);
      return CustomScrollView(controller: controller, slivers: [
        SliverPadding(padding: EdgeInsets.fromLTRB(pad, 16, pad, 0), sliver: SliverList.list(children: header)),
        SliverPadding(padding: EdgeInsets.symmetric(horizontal: pad), sliver: timeline),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, 32),
          sliver: SliverToBoxAdapter(child: footer ?? const SizedBox()),
        ),
      ]);
    });
  }
}

String _delayText(BuildContext context, int delay) => delay == 0
    ? context.t('on_time')
    : context.t(delay > 0 ? 'late' : 'early', {'t': formatDuration(delay.abs())});

/// Where the train is, in words: a headline and what comes next.
(String, String) _statusText(BuildContext context, Train train, LivePosition pos, [RunPlace? place]) {
  final repo = RepoScope.of(context);
  // Live data named a station the train does not stop at: say that instead.
  final between = place?.state == RunPlaceState.left ? place?.between : null;
  if (between != null && pos.state == LiveState.running && pos.nextIndex != null) {
    final next = train.stops[pos.nextIndex!];
    return (
      context.t('run_left', {'c': _titleCase(between)}),
      context.t('st_reaching', {'c': repo.stationName(next.code), 't': formatDuration(pos.minutesToNext ?? 0)})
    );
  }
  final last = train.stops[pos.lastIndex];
  final next = pos.nextIndex == null ? null : train.stops[pos.nextIndex!];
  return switch (pos.state) {
    LiveState.notStarted => (
        context.t('st_yet'),
        context.t('st_departs',
            {'c': repo.stationName(train.origin.code), 'time': formatHm(train.origin.depAbs + pos.delay)})
      ),
    LiveState.atStation => (
        context.t('st_at', {'c': repo.stationName(last.code)}),
        next == null
            ? ''
            : context.t('st_next', {'c': repo.stationName(next.code), 't': formatDuration(pos.minutesToNext ?? 0)})
      ),
    LiveState.running => (
        context.t('st_between', {'a': last.code, 'b': next!.code}),
        context.t('st_reaching', {'c': repo.stationName(next.code), 't': formatDuration(pos.minutesToNext ?? 0)})
      ),
    LiveState.arrived => (
        context.t('st_reached', {'c': repo.stationName(train.destination.code)}),
        context.t('st_done')
      ),
  };
}

/// "BARBATPUR" or "barbatpur" as "Barbatpur".
String _titleCase(String s) => s
    .toLowerCase()
    .split(' ')
    .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
    .join(' ');

/// Rounded button in the coloured header. Its label shrinks to fit.
class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filled = false,
    this.iconLast = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool filled, iconLast;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF0A5A4A); // dark brand green, readable on white
    final fg = filled ? ink : Colors.white;
    final parts = [
      Icon(icon, size: 19, color: fg),
      const SizedBox(width: 5),
      Text(label,
          maxLines: 1,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w600)),
    ];
    return Semantics(
      button: true,
      child: Material(
        color: filled ? Colors.white : Colors.white.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: iconLast ? parts.reversed.toList() : parts),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Classes, running days, distance and time for the whole journey.
class _TrainInfo extends StatelessWidget {
  const _TrainInfo({required this.train, this.embedded = false});
  final Train train;

  /// Inside another scrolling page, rather than on its own.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final t = train;
    final tt = Theme.of(context).textTheme;
    final small = tt.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final hours = t.durationMinutes / 60;
    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        TrainCard(train: t, onTap: () => Navigator.pop(context)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (icon, text) in [
            (Icons.timer_outlined, formatDuration(t.durationMinutes)),
            (Icons.straighten, '${t.totalKm} km'),
            if (hours > 0) (Icons.speed, context.t('avg_speed', {'n': (t.totalKm / hours).round()})),
            (Icons.pin_drop_outlined, context.t('n_stops', {'n': t.stops.length})),
          ])
            Chip(avatar: Icon(icon, size: 18), label: Text(text), visualDensity: VisualDensity.compact),
        ]),
        if (t.classesTypical) ...[const SizedBox(height: 10), Text(context.t('classes_usual'), style: small)],
        if (t.infoSource != null) ...[
          const SizedBox(height: 4),
          Text(context.t(t.infoSource == 'wikipedia' ? 'info_wiki' : 'info_open'), style: small),
        ],
        if (t.about != null) ...[SectionTitle(context.t('about')), Text(t.about!, style: tt.bodyMedium)],
      ]);
    return embedded
        ? body
        : SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), child: body);
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.train, required this.pos, this.fix, this.run, this.place, this.near});
  final Train train;
  final LivePosition pos;
  final GpsFix? fix;
  final TrainRun? run;
  final RunPlace? place;

  /// The stations around a moving train, for how far it is from each.
  final RouteNearby? near;

  static String _km(double km) => kmText(km);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final (headline, sub) = _statusText(context, train, pos, place);
    final delayText = _delayText(context, pos.delay);
    final updated = run?.updatedText(DateTime.now());
    final label = run != null
        ? [context.t('run_live'), if (updated != null) context.t('updated_at', {'t': updated})].join(' · ')
        : context.t(fix != null ? 'gps_estimate' : 'tt_estimate');
    // Exact from the live run when it has it, else the estimate.
    final km = run?.position?.km ?? pos.km;
    final progress = (km / train.totalKm).clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primary, Color.lerp(cs.primary, cs.tertiary, .7)!],
        ),
      ),
      child: DefaultTextStyle(
        style: TextStyle(color: cs.onPrimary),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // The delay badge moves to its own line when both don't fit.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(run != null ? Icons.sensors_rounded : fix != null ? Icons.gps_fixed : Icons.schedule,
                  size: 16, color: cs.onPrimary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelMedium?.copyWith(color: cs.onPrimary)),
              ),
            ]),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .18),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(delayText,
                  style: tt.labelMedium?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.w700)),
            ),
          ]),
          ),
          const SizedBox(height: 14),
          Text(headline, style: tt.headlineSmall?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.w800)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(sub, style: tt.bodyMedium?.copyWith(color: cs.onPrimary.withValues(alpha: .9))),
          ],
          if (near case final n?) _Distances(near: n, km: _km),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => LinearProgressIndicator(
                value: v,
                minHeight: 8,
                color: Colors.white,
                backgroundColor: Colors.white.withValues(alpha: .25),
              ),
            ),
          ),
          const SizedBox(height: 8),
          DefaultTextStyle.merge(
            style: tt.labelMedium?.copyWith(color: cs.onPrimary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: Row(children: [
              Expanded(child: Text(train.origin.code)),
              Text('${km.round()} / ${train.totalKm} km'),
              Expanded(child: Text(train.destination.code, textAlign: TextAlign.end)),
            ]),
          ),
          if (fix != null) ...[
            const SizedBox(height: 8),
            Text(context.t('matched', {'km': fix!.offRouteKm.toStringAsFixed(1)}),
                style: tt.labelSmall?.copyWith(color: cs.onPrimary.withValues(alpha: .85))),
          ],
        ]),
      ),
    );
  }
}

/// How far a moving train is from the stations around it.
class _Distances extends StatelessWidget {
  const _Distances({required this.near, required this.km});
  final RouteNearby near;
  final String Function(double) km;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final repo = RepoScope.of(context);
    String plain(RoutePoint p) => routePointName(repo, p);
    String name(RoutePoint p) => p.stops ? plain(p) : '${plain(p)} (${context.t('non_stop')})';
    Widget line(String key, IconData icon, String text, {bool strong = false}) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 16, color: cs.onPrimary.withValues(alpha: .85)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                key: ValueKey(key),
                style: tt.bodyMedium?.copyWith(
                  color: cs.onPrimary.withValues(alpha: strong ? 1 : .9),
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ]),
        );
    final n = near;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (n.last case final last? when n.sinceLast! >= .05)
          line('dist_past', Icons.history_rounded, context.t('dist_past', {'km': km(n.sinceLast!), 'st': name(last)})),
        if (n.next case final next? when next.code != n.nextStop?.code)
          line('dist_to', Icons.near_me_rounded, context.t('dist_to', {'km': km(n.toNext!), 'st': name(next)})),
        if (n.nextStop case final stop?)
          line('dist_stop', Icons.place_rounded,
              context.t('dist_stop', {'km': km(n.toNextStop!), 'st': plain(stop)}),
              strong: true),
      ]),
    );
  }
}

class _DelayControl extends StatelessWidget {
  const _DelayControl({
    required this.delay,
    required this.fromGps,
    this.fromLive = false,
    required this.locating,
    required this.onChanged,
    required this.onLocate,
  });
  final int delay;
  final bool fromGps, fromLive, locating;
  final ValueChanged<int> onChanged;
  final VoidCallback onLocate;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          runSpacing: 8,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text(context.t('delay'), maxLines: 2, overflow: TextOverflow.ellipsis, style: tt.titleSmall),
              ),
              IconButton(
                  onPressed: () => onChanged(delay - 5), icon: const Icon(Icons.remove_circle_outline)),
              SizedBox(
                width: 64,
                child: Text('${delay >= 0 ? '+' : ''}$delay min',
                    textAlign: TextAlign.center, style: tt.titleSmall),
              ),
              IconButton(
                  onPressed: () => onChanged(delay + 5), icon: const Icon(Icons.add_circle_outline)),
              if (fromGps) const Chip(label: Text('GPS'), visualDensity: VisualDensity.compact),
              if (fromLive && !fromGps)
                Chip(label: Text(context.t('live_board')), visualDensity: VisualDensity.compact),
            ]),
            FilledButton.tonalIcon(
              onPressed: locating ? null : onLocate,
              icon: locating
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.gps_fixed),
              label: Text(context.t('on_train')),
            ),
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: .3)),
        ),
        child: Row(children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color))),
        ]),
      );
}
