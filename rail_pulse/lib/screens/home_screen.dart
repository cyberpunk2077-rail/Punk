import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../widgets/common.dart';
import '../widgets/language_picker.dart';
import '../widgets/update_prompt.dart';
import 'between_screen.dart';
import 'pnr_screen.dart';
import '../services/live_api_service.dart';
import 'stations_screen.dart';

/// Search-first home: pick From and To, tap one big button.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Station? _from, _to;
  When _when = When.today;
  DateTime? _custom;

  @override
  void initState() {
    super.initState();
    // A newer Rail Mate on the website: offer it (Android only, says nothing otherwise).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) offerUpdate(context);
    });
  }

  Future<void> _chooseFrom() async {
    final s = await pickStation(context, title: context.t('where_start'));
    if (s != null) setState(() => _from = s);
  }

  Future<void> _chooseTo() async {
    final s = await pickStation(context, title: context.t('where_going'));
    if (s != null) setState(() => _to = s);
  }

  /// Never shows an error for a missing station: it simply asks for it.
  Future<void> _findTrains() async {
    HapticFeedback.lightImpact();
    if (_from == null) await _chooseFrom();
    if (!mounted || _from == null) return;
    if (_to == null) await _chooseTo();
    if (!mounted || _to == null) return;
    if (_from!.code == _to!.code) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.t('same_station'))));
      return;
    }
    RepoScope.of(context).addRecentRoute(_from!.code, _to!.code);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BetweenResultsScreen(from: _from!, to: _to!, when: _when, custom: _custom),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final dark = Theme.of(context).brightness == Brightness.dark;

    final routes = [
      for (final (a, b) in repo.recentRoutes)
        if (repo.station(a) case final sa?)
          if (repo.station(b) case final sb?) (sa, sb),
    ];
    final recentTrains = repo.recents.map(repo.train).whereType<Train>().toList();

    final journey = _JourneyCard(
      from: _from,
      to: _to,
      when: _when,
      custom: _custom,
      onFrom: _chooseFrom,
      onTo: _chooseTo,
      onClearFrom: () => setState(() => _from = null),
      onClearTo: () => setState(() => _to = null),
      onSwap: () => setState(() {
        HapticFeedback.selectionClick();
        final f = _from;
        _from = _to;
        _to = f;
      }),
      onDate: (w, c) => setState(() {
        _when = w;
        _custom = c;
      }),
      onFind: _findTrains,
    );
    final searches = [
      _BigSearchButton(
        icon: Icons.train_rounded,
        color: const Color(0xFF1565C0),
        title: context.t('find_train'),
        subtitle: context.t('find_train_sub'),
        onTap: () async {
          final t = await pickTrain(context, title: context.t('which_train'));
          if (t != null && context.mounted) openTrain(context, t);
        },
      ),
      const SizedBox(height: 12),
      _BigSearchButton(
        icon: Icons.departure_board_rounded,
        color: const Color(0xFFEF6C00),
        title: context.t('at_station'),
        subtitle: context.t('at_station_sub'),
        onTap: () async {
          final s = await pickStation(context, title: context.t('which_station'));
          if (s != null && context.mounted) {
            Navigator.push(context, MaterialPageRoute(builder: (_) => StationTimetableScreen(station: s)));
          }
        },
      ),
      const SizedBox(height: 12),
      // IRCTC's reservation charts, inside the app: berths still free.
      _BigSearchButton(
        key: const ValueKey('check_berths'),
        icon: Icons.airline_seat_individual_suite_rounded,
        color: const Color(0xFF6A1B9A),
        title: context.t('check_berths'),
        subtitle: context.t('check_berths_sub'),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ChartsScreen())),
      ),
      const SizedBox(height: 12),
      // Indian Railways' PNR page, opened inside the app without ads.
      _BigSearchButton(
        icon: Icons.confirmation_number_rounded,
        color: const Color(0xFF2E7D32),
        title: context.t('check_pnr'),
        subtitle: context.t('check_pnr_sub'),
        onTap: () => Navigator.push(
          context,
          // Without the live data server, straight to the official page.
          MaterialPageRoute(builder: (_) => LiveApi.instance.isSetUp ? const PnrScreen() : const OfficialPnrScreen()),
        ),
      ),
    ];
    final history = <Widget>[
      if (routes.isNotEmpty || recentTrains.isNotEmpty) ...[
        SectionTitle(
          context.t('recent'),
          trailing: TextButton(onPressed: repo.clearRecents, child: Text(context.t('clear'))),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, (a, b)) in routes.indexed) ...[
                if (i > 0) const Divider(height: 1, indent: 64),
                ListTile(
                  minTileHeight: 60,
                  leading: CircleAvatar(
                    backgroundColor: cs.primaryContainer,
                    child: Icon(Icons.alt_route_rounded, color: cs.onPrimaryContainer),
                  ),
                  title: Text('${a.code}  →  ${b.code}', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  subtitle: Text('${repo.stationTitle(a)} → ${repo.stationTitle(b)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    setState(() {
                      _from = a;
                      _to = b;
                    });
                    _findTrains();
                  },
                ),
              ],
              for (final (i, t) in recentTrains.indexed) ...[
                if (i > 0 || routes.isNotEmpty) const Divider(height: 1, indent: 64),
                ListTile(
                  minTileHeight: 60,
                  leading: CircleAvatar(
                    backgroundColor: tone(context, typeColor(t.type, cs)).withValues(alpha: .15),
                    child: Icon(Icons.train_rounded, color: tone(context, typeColor(t.type, cs))),
                  ),
                  title: Text('${t.number}  ${repo.trainName(t)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${t.origin.code} → ${t.destination.code}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openTrain(context, t),
                ),
              ],
            ],
          ),
        ),
      ] else ...[
        const SizedBox(height: 20),
        Text(
          context.t('tip'),
          textAlign: TextAlign.center,
          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    ];

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, c) {
          // Wide screens: journey card and the other searches side by side.
          final wide = c.maxWidth >= 1000;
          final maxW = wide ? 1400.0 : 1200.0;
          return ListView(
            padding: EdgeInsets.zero,
            children: [
              // ---------- Header + journey card ----------
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    // The colour picked on the More screen.
                    colors: repo.headerColour.colours(dark),
                  ),
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(8, 8, 8, wide ? 28 : 20),
                    child: PageFrame(
                      maxWidth: maxW,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: FittedBox(fit: BoxFit.scaleDown, child: _WhiteBrand()),
                                ),
                              ),
                              IconButton(
                                tooltip: context.t('language'),
                                color: Colors.white,
                                onPressed: () => showLanguagePicker(context),
                                icon: const Icon(Icons.translate_rounded),
                              ),
                              IconButton(
                                tooltip: context.t(dark ? 'light_theme' : 'dark_theme'),
                                color: Colors.white,
                                onPressed: () => repo.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark),
                                icon: Icon(dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            context.t('where_go'),
                            style: tt.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 16),
                          if (!wide)
                            journey
                          else
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(flex: 3, child: journey),
                                const SizedBox(width: 20),
                                Expanded(flex: 2, child: Column(children: searches)),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // ---------- Other searches + history ----------
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 32),
                child: PageFrame(
                  maxWidth: maxW,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [if (!wide) ...searches, ...history],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _WhiteBrand extends StatelessWidget {
  const _WhiteBrand();

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      // One tile with a white train, in a deeper shade of the header colour.
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: RepoScope.of(context).headerColour.logo(Theme.of(context).brightness == Brightness.dark),
          borderRadius: BorderRadius.circular(9.5),
        ),
        child: const Icon(Icons.train, color: Colors.white, size: 23),
      ),
      const SizedBox(width: 10),
      Text(
        'Rail Mate',
        style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
      ),
    ],
  );
}

class _JourneyCard extends StatelessWidget {
  const _JourneyCard({
    required this.from,
    required this.to,
    required this.when,
    required this.custom,
    required this.onFrom,
    required this.onTo,
    required this.onClearFrom,
    required this.onClearTo,
    required this.onSwap,
    required this.onDate,
    required this.onFind,
  });
  final Station? from, to;
  final When when;
  final DateTime? custom;
  final VoidCallback onFrom, onTo, onClearFrom, onClearTo, onSwap, onFind;
  final void Function(When, DateTime?) onDate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Theme.of(context).cardTheme.color,
      elevation: 6,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              alignment: Alignment.centerRight,
              children: [
                Column(
                  children: [
                    _StationRow(
                      label: context.t('from'),
                      hint: context.t('choose_start'),
                      icon: Icons.trip_origin_rounded,
                      station: from,
                      onTap: onFrom,
                      onClear: onClearFrom,
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 48, right: 56),
                      child: Divider(height: 1, color: cs.outlineVariant),
                    ),
                    _StationRow(
                      label: context.t('to'),
                      hint: context.t('choose_end'),
                      icon: Icons.location_on_rounded,
                      station: to,
                      onTap: onTo,
                      onClear: onClearTo,
                    ),
                  ],
                ),
                Positioned(
                  right: 4,
                  child: Tooltip(
                    message: context.t('swap'),
                    child: Material(
                      color: cs.primaryContainer,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onSwap,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Icon(Icons.swap_vert_rounded, color: cs.onPrimaryContainer, size: 26),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DateChips(when: when, custom: custom, onChanged: onDate),
            const SizedBox(height: 14),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                onPressed: onFind,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                icon: const Icon(Icons.search_rounded, size: 26),
                label: Text(context.t('find_trains')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StationRow extends StatelessWidget {
  const _StationRow({
    required this.label,
    required this.hint,
    required this.icon,
    required this.station,
    required this.onTap,
    required this.onClear,
  });
  final String label, hint;
  final IconData icon;
  final Station? station;
  final VoidCallback onTap, onClear;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final s = station;
    return Semantics(
      button: true,
      label: '$label: ${s == null ? hint : RepoScope.of(context).stationTitle(s)}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Row(
            children: [
              SizedBox(width: 40, child: Icon(icon, color: cs.primary, size: 24)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(label, style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 2),
                    Text(
                      s == null ? hint : RepoScope.of(context).stationTitle(s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleMedium?.copyWith(
                        fontWeight: s == null ? FontWeight.w400 : FontWeight.w700,
                        color: s == null ? cs.onSurfaceVariant : cs.onSurface,
                      ),
                    ),
                    if (s != null) Text(s.code, style: tt.labelMedium?.copyWith(color: cs.primary)),
                  ],
                ),
              ),
              if (s != null)
                IconButton(tooltip: context.t('clear'), onPressed: onClear, icon: const Icon(Icons.close, size: 20)),
              const SizedBox(width: 56), // room for the swap button
            ],
          ),
        ),
      ),
    );
  }
}

class _BigSearchButton extends StatelessWidget {
  const _BigSearchButton({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final Color color;
  final String title, subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final c = tone(context, color);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: c.withValues(alpha: .14), borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: c, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: tt.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.search_rounded, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
