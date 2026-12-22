import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'app.dart';
import 'data/rail_repository.dart';
import 'l10n/l10n.dart';
import 'services/alarm_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Bootstrap());
}

/// Shows a light loading screen while the timetable (~11k trains) is decoded.
class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  final _repo = RailRepository(const AssetRailDataSource());
  // The saved choice is not readable until the data has loaded, so the
  // loading screen follows the device language.
  final _deviceLang = languageFromDevice(WidgetsBinding.instance.platformDispatcher.locale);
  late final Future<void> _ready = Future.wait([_repo.init(), initializeDateFormatting(), AlarmService.instance.load()]);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _ready,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.done && !snap.hasError) {
          return RailMateApp(repo: _repo);
        }
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          home: Scaffold(
            body: SafeArea(
              bottom: false,
              child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const BrandMark(),
                const SizedBox(height: 24),
                if (snap.hasError)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('${translate(_deviceLang, 'load_error')}\n${snap.error}', textAlign: TextAlign.center),
                  )
                else ...[
                  const SizedBox(width: 160, child: LinearProgressIndicator()),
                  const SizedBox(height: 12),
                  Text(translate(_deviceLang, 'loading')),
                ],
              ]),
            ),
            ),
          ),
        );
      },
    );
  }
}
