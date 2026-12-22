import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/rail_repository.dart';
import 'header_colours.dart';

export 'header_colours.dart';
import 'l10n/l10n.dart';
import 'screens/home_screen.dart';
import 'screens/language_onboarding_screen.dart';
import 'screens/live_hub_screen.dart';
import 'screens/more_screen.dart';
import 'services/alarm_service.dart';
import 'services/start_link.dart';
import 'services/beep_stub.dart' if (dart.library.js_interop) 'services/beep_web.dart';

/// Gives every widget access to the repository and rebuilds on changes.
class RepoScope extends InheritedNotifier<RailRepository> {
  const RepoScope({super.key, required RailRepository repo, required super.child})
      : super(notifier: repo);

  static RailRepository of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RepoScope>()!.notifier!;
}

const brandSeed = Color(0xFF1565C0);

/// The Rail Mate logo's green, the same on the website and the app icon.
const logoGreen = Color(0xFF11695A);

/// The app version, shown at the bottom of the More screen. A test checks it
/// matches pubspec.yaml.
const appVersion = '1.0.8';

/// Adjusts a fixed accent colour so it stays readable on the current theme:
/// lighter and a little softer on dark backgrounds.
Color tone(BuildContext context, Color c) {
  if (Theme.of(context).brightness == Brightness.light) return c;
  final hsl = HSLColor.fromColor(c);
  return hsl.withLightness(0.72).withSaturation((hsl.saturation * .85).clamp(0, 1)).toColor();
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: brandSeed, brightness: b);
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    visualDensity: VisualDensity.standard,
    scaffoldBackgroundColor: dark ? scheme.surface : const Color(0xFFF5F7FA),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: dark ? .6 : 1)),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? scheme.surfaceContainer : Colors.white,
      indicatorColor: scheme.primaryContainer,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: dark ? scheme.surfaceContainerLow : Colors.white,
      indicatorColor: scheme.primaryContainer,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? scheme.surfaceContainerLow : Colors.white,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
          fontSize: 22, fontWeight: FontWeight.w700, color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: dark ? scheme.surfaceContainer : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: dark ? .35 : .5)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: .5),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    // Selected chips are shown by their colour alone, without a tick mark.
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      showCheckmark: false,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}

final _light = buildTheme(Brightness.light), _dark = buildTheme(Brightness.dark);

class RailMateApp extends StatelessWidget {
  const RailMateApp({super.key, required this.repo});
  final RailRepository repo;

  @override
  Widget build(BuildContext context) {
    return RepoScope(
      repo: repo,
      child: ListenableBuilder(
        listenable: repo.settings,
        builder: (context, _) => MaterialApp(
          title: 'Rail Mate',
          debugShowCheckedModeBanner: false,
          theme: _light,
          darkTheme: _dark,
          themeMode: repo.themeMode,
          themeAnimationDuration: const Duration(milliseconds: 300),
          locale: materialLocaleFor(repo.language),
          supportedLocales: [for (final l in appLanguages) Locale(l.code)],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          // A language marked rtl would read right to left even where Flutter
          // has no translations of its own for them.
          // Respect the user's font size, within limits every layout is
          // tested against.
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: .9,
            maxScaleFactor: 1.3,
            child: Directionality(
              textDirection: languageFor(repo.language).rtl ? TextDirection.rtl : TextDirection.ltr,
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: SafeArea(
                  top: true,
                  bottom: false,
                  child: child!,
                ),
              ),
            ),
          ),
          home: repo.hasChosenLanguage ? const AppShell() : const LanguageOnboardingScreen(),
        ),
      ),
    );
  }
}

class _Dest {
  final IconData icon, selected;
  final String label;
  const _Dest(this.icon, this.selected, this.label);
}

// Kept to three tabs so the app stays easy to find your way around.
const _dests = [
  _Dest(Icons.home_outlined, Icons.home_rounded, 'nav_home'),
  _Dest(Icons.my_location_outlined, Icons.my_location, 'nav_live'),
  _Dest(Icons.menu_rounded, Icons.menu_open_rounded, 'nav_more'),
];

/// Responsive shell: bottom bar on phones, navigation rail on tablets/desktop.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static void goTo(BuildContext context, int tab) =>
      context.findAncestorStateOfType<_AppShellState>()?._select(tab);

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  void _select(int i) => setState(() => _index = i);

  // Browser and desktop alarms ring here, over whichever page is open.
  late final StreamSubscription<StationAlarm> _alarms;

  @override
  void initState() {
    super.initState();
    _alarms = AlarmService.instance.ringing.listen(_ring);
    if (kIsWeb && !_linkOpened) {
      _linkOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final page = pageForLink(RepoScope.of(context), Uri.base);
        if (page != null) Navigator.push(context, MaterialPageRoute(builder: (_) => page));
      });
    }
  }

  /// The page asked for in the web address is opened only once.
  static bool _linkOpened = false;

  @override
  void dispose() {
    _alarms.cancel();
    super.dispose();
  }

  Future<void> _ring(StationAlarm alarm) async {
    if (!mounted) return;
    playBeep();
    final beep = Timer.periodic(const Duration(milliseconds: 1500), (_) => playBeep());
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: Icon(Icons.alarm_on_rounded, size: 48, color: Theme.of(context).colorScheme.primary),
        title: Text(alarm.title, textAlign: TextAlign.center),
        content: Text(alarm.body, textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(context.t('alarm_stop'))),
        ],
      ),
    );
    beep.cancel();
  }

  @override
  Widget build(BuildContext context) {
    const pages = [HomeScreen(), LiveHubScreen(), MoreScreen()];
    // Hidden tabs keep their state but stop animating and ticking.
    final body = IndexedStack(index: _index, children: [
      for (var i = 0; i < pages.length; i++) TickerMode(enabled: i == _index, child: pages[i]),
    ]);

    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < 700) {
        return Scaffold(
          body: body,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: _select,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            destinations: [
              for (final d in _dests)
                NavigationDestination(
                    icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: context.t(d.label)),
            ],
          ),
        );
      }
      final extended = c.maxWidth >= 1150;
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: _select,
            extended: extended,
            labelType: extended ? NavigationRailLabelType.none : NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: extended
                  ? const BrandMark(showName: true)
                  : const BrandMark(showName: false),
            ),
            destinations: [
              for (final d in _dests)
                NavigationRailDestination(
                    icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: Text(context.t(d.label))),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    });
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.showName = true});
  final bool showName;

  @override
  Widget build(BuildContext context) {
    // Also shown on the loading screen, before the saved choice is read.
    final colour = context.dependOnInheritedWidgetOfExactType<RepoScope>()?.notifier?.headerColour ?? headerColours.first;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      // Same logo as the home page: one tile in the chosen colour, white train.
      Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(color: colour.logo(dark), borderRadius: BorderRadius.circular(9)),
        child: const Icon(Icons.train, color: Colors.white, size: 22),
      ),
      if (showName) ...[
        const SizedBox(width: 10),
        Text('Rail Mate',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
      ],
    ]);
  }
}
