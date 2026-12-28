import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../widgets/common.dart';
import 'alarm_screen.dart';
import 'exceptions_screen.dart';
import 'heritage_screen.dart';
import 'stations_screen.dart';
import '../widgets/language_picker.dart';
import '../widgets/update_prompt.dart';
import '../services/app_update.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final tt = Theme.of(context).textTheme;

    Widget tile(IconData icon, String title, String sub, VoidCallback onTap) => ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(sub),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );

    return TabPage(title: context.t('more'), header: [
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          tile(Icons.route_rounded, context.t('route_schedule'), context.t('route_schedule_sub'), () async {
            final t = await pickTrain(context, title: context.t('search_route'));
            if (t != null && context.mounted) openTrain(context, t);
          }),
          const Divider(height: 1),
          tile(Icons.alarm_rounded, context.t('station_alarm'), context.t('station_alarm_sub'),
              () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AlarmScreen()))),
          const Divider(height: 1),
          tile(Icons.apartment_rounded, context.t('all_stations'), context.t('all_stations_sub'),
              () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StationsScreen()))),
          const Divider(height: 1),
          tile(Icons.report_gmailerrorred_rounded, context.t('exceptions'), context.t('exceptions_sub'),
              () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ExceptionsScreen()))),
          const Divider(height: 1),
          tile(Icons.landscape_rounded, context.t('heritage'), context.t('heritage_sub'),
              () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HeritageScreen()))),
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.near_me_rounded),
            title: Text(context.t('nearby_toggle')),
            subtitle: Text(context.t('nearby_toggle_sub')),
            value: repo.includeNearby,
            onChanged: repo.setIncludeNearby,
          ),
        ]),
      ),
      SectionTitle(context.t('appearance')),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.t('theme'), style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                segments: [
                  ButtonSegment(value: ThemeMode.system, icon: const Icon(Icons.brightness_auto_outlined), label: Text(context.t('system'))),
                  ButtonSegment(value: ThemeMode.light, icon: const Icon(Icons.light_mode_outlined), label: Text(context.t('light'))),
                  ButtonSegment(value: ThemeMode.dark, icon: const Icon(Icons.dark_mode_outlined), label: Text(context.t('dark'))),
                ],
                selected: {repo.themeMode},
                onSelectionChanged: (m) => repo.setThemeMode(m.first),
              ),
            ),
            const SizedBox(height: 8),
            Text(context.t('system_note'), style: tt.bodySmall),
            const Divider(height: 28),
            Text(context.t('header_colour'), style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            const _ColourBar(),
            const Divider(height: 28),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.translate_rounded),
              title: Text(context.t('language'), style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              subtitle: Text(languageFor(repo.language).native),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showLanguagePicker(context),
            ),
          ]),
        ),
      ),
      SectionTitle(context.t('about')),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const BrandMark(),
            const SizedBox(height: 10),
            Text(
              context.t('about_app'),
              style: tt.bodyMedium,
            ),
          ]),
        ),
      ),
      if (AppUpdater.instance.supported)
        Card(
          child: ListTile(
            key: const ValueKey('check_update'),
            leading: const Icon(Icons.system_update_rounded),
            title: Text(context.t('upd_check')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => offerUpdate(context, manual: true),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
        child: Text(
          '${context.t('app_version')} $appVersion',
          textAlign: TextAlign.center,
          style: tt.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
    ]);
  }
}

/// A row of round colour buttons for the home page's top tile. Each shows the
/// tile's gradient; the chosen one has a tick and a ring around it.
class _ColourBar extends StatelessWidget {
  const _ColourBar();

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ring = Theme.of(context).colorScheme.onSurface;
    final chosen = repo.headerColour;
    return Wrap(spacing: 10, runSpacing: 10, children: [
      for (final (i, c) in headerColours.indexed)
        Semantics(
          key: ValueKey('header_colour_${c.id}'),
          button: true,
          selected: c == chosen,
          label: '${context.t('header_colour')} ${i + 1}',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => repo.setHeaderColour(c),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: c == chosen ? ring : Colors.transparent, width: 2),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // A faint edge so the darkest colours still show on a dark card.
                  border: dark ? Border.all(color: Colors.white24) : null,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: c.colours(dark),
                  ),
                ),
                child: c == chosen ? const Icon(Icons.check_rounded, color: Colors.white, size: 20) : null,
              ),
            ),
          ),
        ),
    ]);
  }
}
