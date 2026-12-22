import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../services/live_api_service.dart';
import '../services/open_tab_stub.dart' if (dart.library.js_interop) '../services/open_tab_web.dart';
import '../widgets/common.dart';
import '../widgets/live_widgets.dart';

/// Indian Railways' own PNR enquiry page.
const pnrPage = 'https://www.indianrail.gov.in/enquiry/PNR/PnrEnquiry.html';

/// Whether the page may go to [url]: Indian Railways itself, and the captcha
/// the page may use. Everything else (ads, ad clicks, pop-ups) is stopped.
bool pnrAllows(String url, {required bool mainFrame}) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme == 'about' || uri.scheme == 'data') return true;
  if (uri.scheme != 'https' && uri.scheme != 'http') return false;
  final host = uri.host.toLowerCase();
  bool under(String domain) => host == domain || host.endsWith('.$domain');
  if (under('indianrail.gov.in')) return true;
  // The captcha may load in a frame; the page never leaves for it.
  final captcha = (under('google.com') && uri.path.startsWith('/recaptcha')) || under('gstatic.com');
  return !mainFrame && captcha;
}

/// IRCTC's reservation charts: berths still free once the chart is made.
const chartsPage = 'https://www.irctc.co.in/online-charts/';

/// Whether the charts page may go to [url]: IRCTC itself only.
bool chartsAllows(String url, {required bool mainFrame}) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme == 'about' || uri.scheme == 'data') return true;
  if (uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host == 'irctc.co.in' || host.endsWith('.irctc.co.in');
}

/// Run on the page to keep ads away: the page's ad slots, the video ad box,
/// ad frames from other sites, and windows that ads try to open. [keep]
/// matches the hosts whose frames stay.
String _noAds(String keep) => r'''
(function () {
  if (window.__railMateNoAds) return;
  window.__railMateNoAds = true;
  var style = document.createElement('style');
  style.textContent =
    '[id^="div-gpt-ad"],[id^="google_ads"],[id^="TR-"],ins.adsbygoogle,.adsbygoogle,' +
    'iframe[src*="doubleclick"],iframe[src*="googlesyndication"],iframe[src*="momagic"],' +
    'iframe[id^="google_ads"],[id*="truereach"],[class*="truereach"]' +
    '{display:none!important;height:0!important;min-height:0!important;visibility:hidden!important}';
  (document.head || document.documentElement).appendChild(style);
  window.open = function () { return null; };
  var keep = /''' + keep + r'''/;
  function clean(root) {
    if (!root || !root.querySelectorAll) return;
    root.querySelectorAll('[id^="div-gpt-ad"],[id^="google_ads"],[id^="TR-"],ins.adsbygoogle').forEach(function (e) { e.remove(); });
    root.querySelectorAll('iframe').forEach(function (f) {
      var src = f.getAttribute('src') || '';
      if (!src || src.indexOf('about:') === 0) { if ((f.id || '').indexOf('google_ads') === 0) f.remove(); return; }
      try { if (!keep.test(new URL(src, location.href).hostname)) f.remove(); } catch (e) { f.remove(); }
    });
    // Ads that float over the page: fixed boxes holding a frame from elsewhere.
    root.querySelectorAll('body > div, body > aside').forEach(function (d) {
      var pos = getComputedStyle(d).position;
      if ((pos === 'fixed' || pos === 'sticky') && !d.closest('.modal') && !d.querySelector('form, input, table') &&
          /momagic|truereach|doubleclick|googlesyndication/i.test(d.innerHTML)) d.remove();
    });
  }
  clean(document);
  new MutationObserver(function () { clean(document); })
    .observe(document.documentElement, { childList: true, subtree: true });
})();
''';

/// Opens Indian Railways' PNR enquiry page inside the app, without ads. The
/// backup when live data is not set up or not available.
class OfficialPnrScreen extends StatelessWidget {
  const OfficialPnrScreen({super.key});

  @override
  Widget build(BuildContext context) => OfficialPage(
        url: pnrPage,
        title: context.t('official_page'),
        allows: pnrAllows,
        keepFrames: r'(^|\.)indianrail\.gov\.in$|(^|\.)google\.com$|(^|\.)gstatic\.com$',
      );
}

/// IRCTC's reservation charts inside the app: which berths are still free.
class ChartsScreen extends StatelessWidget {
  const ChartsScreen({super.key});

  @override
  Widget build(BuildContext context) => OfficialPage(
        url: chartsPage,
        title: context.t('check_berths'),
        allows: chartsAllows,
        keepFrames: r'(^|\.)irctc\.co\.in$',
      );
}

/// A railway website opened inside the app: it may only go where [allows]
/// says, ads are removed, and Back goes back within the page first.
class OfficialPage extends StatefulWidget {
  const OfficialPage({
    super.key,
    required this.url,
    required this.title,
    required this.allows,
    required this.keepFrames,
  });

  final String url, title;
  final bool Function(String url, {required bool mainFrame}) allows;

  /// A JavaScript pattern for the hosts whose frames stay on the page.
  final String keepFrames;

  @override
  State<OfficialPage> createState() => _OfficialPageState();
}

class _OfficialPageState extends State<OfficialPage> {
  WebViewController? _web;
  int _progress = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) return;
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) =>
            widget.allows(r.url, mainFrame: r.isMainFrame) ? NavigationDecision.navigate : NavigationDecision.prevent,
        onPageStarted: (_) {
          _clean();
          if (mounted) setState(() => _failed = false);
        },
        onProgress: (p) {
          if (p > 10) _clean();
          if (mounted) setState(() => _progress = p);
        },
        onPageFinished: (_) => _clean(),
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) setState(() => _failed = true);
        },
      ))
      ..loadRequest(Uri.parse(widget.url));
  }

  late final _script = _noAds(widget.keepFrames);
  void _clean() => _web?.runJavaScript(_script).catchError((_) {});

  Future<bool> _back() async {
    final web = _web;
    if (web != null && await web.canGoBack()) {
      await web.goBack();
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        if (await _back() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            if (web != null)
              IconButton(
                tooltip: context.t('reload'),
                icon: const Icon(Icons.refresh_rounded),
                onPressed: () => web.reload(),
              ),
          ],
          bottom: _progress < 100 && !_failed && web != null
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(3),
                  child: LinearProgressIndicator(value: _progress / 100, minHeight: 3),
                )
              : null,
        ),
        body: web == null
            ? _InNewTab(url: widget.url, title: widget.title)
            : _failed
                ? _Offline(onRetry: () {
                    setState(() => _failed = false);
                    web.loadRequest(Uri.parse(widget.url));
                  })
                : WebViewWidget(controller: web),
      ),
    );
  }
}

/// In a browser: railway sites refuse to be shown inside another page, so
/// they open in a new tab instead. (The Android app shows them right here.)
class _InNewTab extends StatelessWidget {
  const _InNewTab({required this.url, required this.title});
  final String url, title;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.open_in_browser_rounded, size: 56, color: cs.primary),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(context.t('open_tab_note'), textAlign: TextAlign.center, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const ValueKey('open_in_tab'),
              onPressed: () => openInNewTab(url),
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(context.t('open_site')),
            ),
            const SizedBox(height: 12),
            SelectableText(url, textAlign: TextAlign.center, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

class _Offline extends StatelessWidget {
  const _Offline({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.wifi_off_rounded, size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(context.t('pnr_offline'), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: Text(context.t('reload'))),
          ]),
        ),
      );
}

/// PNR status in Rail Mate's own design, from live data: the journey, whether
/// the chart is ready, and every passenger's status, coach and berth.
class PnrScreen extends StatefulWidget {
  const PnrScreen({super.key, this.api, this.initial});

  /// For tests; the app's own by default.
  final LiveApi? api;

  /// A PNR to check straight away.
  final String? initial;

  @override
  State<PnrScreen> createState() => _PnrScreenState();
}

class _PnrScreenState extends State<PnrScreen> {
  final _field = TextEditingController();
  LiveApi get _api => widget.api ?? LiveApi.instance;
  Future<PnrStatus>? _answer;
  String? _asked;
  bool _invalid = false;
  bool _guideOpen = true; // the example ticket; folds away once a PNR is checked

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _field.text = widget.initial!;
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    }
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _check([String? pnr]) {
    final digits = (pnr ?? _field.text).replaceAll(RegExp(r'\D'), '');
    if (pnr != null) _field.text = digits;
    FocusScope.of(context).unfocus();
    if (digits.length != 10) {
      setState(() => _invalid = true);
      return;
    }
    final repo = RepoScope.of(context);
    setState(() {
      _invalid = false;
      _guideOpen = false;
      _asked = digits;
      _answer = _api.pnr(digits)..then((_) => repo.addRecentPnr(digits), onError: (_) {});
    });
  }

  void _official() => Navigator.push(context, MaterialPageRoute(builder: (_) => const OfficialPnrScreen()));

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final tt = Theme.of(context).textTheme;
    final recent = repo.recentPnrs;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('check_pnr')),
        actions: [
          IconButton(tooltip: context.t('official_page'), icon: const Icon(Icons.open_in_new_rounded), onPressed: _official),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async {
            if (_asked == null) return;
            _check(_asked);
            await _answer?.catchError((_) => PnrStatus(pnr: '', chartPrepared: false, passengers: const []));
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
            children: [
              PageFrame(
                maxWidth: 720,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('pnr_field'),
                            controller: _field,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.search,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
                            style: tt.titleLarge?.copyWith(letterSpacing: 2, fontWeight: FontWeight.w700),
                            decoration: InputDecoration(
                              labelText: context.t('pnr_hint'),
                              errorText: _invalid ? context.t('pnr_invalid') : null,
                              prefixIcon: const Icon(Icons.confirmation_number_outlined),
                              border: const OutlineInputBorder(),
                            ),
                            onSubmitted: (_) => _check(),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 56,
                          child: FilledButton(onPressed: () => _check(), child: Text(context.t('pnr_check'))),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  PnrTicketGuide(open: _guideOpen, onToggle: () => setState(() => _guideOpen = !_guideOpen)),
                  if (recent.isNotEmpty) ...[
                    SectionTitle(
                      context.t('recent'),
                      trailing: TextButton(onPressed: repo.clearRecentPnrs, child: Text(context.t('clear'))),
                    ),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final p in recent)
                        ActionChip(
                          avatar: const Icon(Icons.history_rounded, size: 18),
                          label: Text(p, style: const TextStyle(letterSpacing: 1)),
                          onPressed: () => _check(p),
                        ),
                    ]),
                  ],
                  const SizedBox(height: 12),
                  if (_answer != null)
                    FutureBuilder<PnrStatus>(
                      future: _answer,
                      builder: (context, snap) {
                        if (snap.connectionState != ConnectionState.done) {
                          return const Padding(
                            padding: EdgeInsets.all(40),
                            child: Center(child: CircularProgressIndicator()),
                          );
                        }
                        if (snap.hasError) {
                          return LiveProblemView(
                            error: snap.error!,
                            onRetry: () => _check(_asked),
                            other: OutlinedButton.icon(
                              onPressed: _official,
                              icon: const Icon(Icons.open_in_new_rounded),
                              label: Text(context.t('official_page')),
                            ),
                          );
                        }
                        return _PnrResult(status: snap.data!);
                      },
                    ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An example ticket showing where the PNR is printed. Tap the picture to
/// see it full screen and zoom in.
class PnrTicketGuide extends StatelessWidget {
  const PnrTicketGuide({super.key, required this.open, required this.onToggle});
  final bool open;
  final VoidCallback onToggle;

  static const asset = 'assets/images/pnr_ticket_example.webp';

  void _zoom(BuildContext context) => Navigator.push(
        context,
        MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _TicketViewer()),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Card(
      key: const ValueKey('pnr_guide'),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: const ValueKey('pnr_guide_toggle'),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(children: [
              Icon(Icons.help_outline_rounded, color: cs.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.t('pnr_where'), style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  if (open) ...[
                    const SizedBox(height: 2),
                    Text(context.t('pnr_where_sub'), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ]),
              ),
              AnimatedRotation(
                turns: open ? .5 : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(Icons.expand_more_rounded, color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !open
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Semantics(
                      button: true,
                      label: context.t('pnr_where'),
                      hint: context.t('pnr_zoom'),
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('pnr_guide_image'),
                          onTap: () => _zoom(context),
                          child: Ink(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: cs.outlineVariant),
                            ),
                            child: Stack(children: [
                              const AspectRatio(
                                aspectRatio: 4 / 3,
                                child: Image(
                                  image: AssetImage(asset),
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.medium,
                                  excludeFromSemantics: true,
                                ),
                              ),
                              Positioned(
                                right: 8,
                                bottom: 8,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                                  child: const Padding(
                                    padding: EdgeInsets.all(6),
                                    child: Icon(Icons.zoom_in_rounded, color: Colors.white, size: 20),
                                  ),
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(context.t('pnr_zoom'),
                        textAlign: TextAlign.center, style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
        ),
      ]),
    );
  }
}

/// The example ticket full screen: pinch or double-tap to zoom.
class _TicketViewer extends StatefulWidget {
  const _TicketViewer();

  @override
  State<_TicketViewer> createState() => _TicketViewerState();
}

class _TicketViewerState extends State<_TicketViewer> {
  final _zoom = TransformationController();
  TapDownDetails? _tap;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    if (_zoom.value != Matrix4.identity()) {
      _zoom.value = Matrix4.identity();
      return;
    }
    final p = _tap?.localPosition ?? Offset.zero;
    _zoom.value = Matrix4.identity()
      ..translateByDouble(-p.dx * 1.5, -p.dy * 1.5, 0, 1)
      ..scaleByDouble(2.5, 2.5, 1, 1);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(context.t('pnr_where'), style: const TextStyle(color: Colors.white, fontSize: 18)),
        ),
        body: GestureDetector(
          onDoubleTapDown: (d) => _tap = d,
          onDoubleTap: _toggleZoom,
          child: InteractiveViewer(
            key: const ValueKey('pnr_ticket_zoom'),
            transformationController: _zoom,
            minScale: 1,
            maxScale: 5,
            child: Center(
              child: Image(
                image: const AssetImage(PnrTicketGuide.asset),
                fit: BoxFit.contain,
                semanticLabel: context.t('pnr_where'),
              ),
            ),
          ),
        ),
      );
}

class _PnrResult extends StatelessWidget {
  const _PnrResult({required this.status});
  final PnrStatus status;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final s = status;
    final train = s.trainNumber == null ? null : repo.train(s.trainNumber!.padLeft(5, '0'));
    String place(String? code) {
      if (code == null) return '—';
      final st = repo.station(code);
      return st == null ? code : '${repo.stationName(code)} ($code)';
    }

    final chartColour = tone(context, s.chartPrepared ? const Color(0xFF2E7D32) : const Color(0xFFE65100));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: train == null ? null : () => openTrain(context, train),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: '${s.trainNumber ?? '—'}  ',
                    style: tt.titleMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w800),
                  ),
                  TextSpan(
                    text: train != null ? repo.trainName(train) : (s.trainName ?? ''),
                    style: tt.titleMedium,
                  ),
                ]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              Row(children: [
                Icon(Icons.trip_origin_rounded, size: 16, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(place(s.from), style: tt.bodyLarge)),
                if (s.fromTime != null) Text(s.fromTime!, style: tt.titleSmall),
              ]),
              const SizedBox(height: 6),
              Row(children: [
                Icon(Icons.place_rounded, size: 16, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(place(s.to), style: tt.bodyLarge)),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (s.journeyDate != null) Tag(s.journeyDate!, colour: cs.onSurfaceVariant, icon: Icons.event_rounded),
                if (s.travelClass != null) Tag(s.travelClass!, colour: cs.onSurfaceVariant, icon: Icons.airline_seat_recline_normal_rounded),
                if (s.quota != null) Tag(s.quota!, colour: cs.onSurfaceVariant),
                Tag(
                  context.t(s.chartPrepared ? 'chart_prepared' : 'chart_not_prepared'),
                  colour: chartColour,
                  icon: s.chartPrepared ? Icons.task_alt_rounded : Icons.hourglass_top_rounded,
                ),
              ]),
              const SizedBox(height: 10),
              Text('PNR ${s.pnr}', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1)),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 4),
      if (s.passengers.isEmpty)
        EmptyState(icon: Icons.person_off_rounded, title: context.t('live_not_found'))
      else
        for (final p in s.passengers) _PassengerCard(p: p),
    ]);
  }
}

class _PassengerCard extends StatelessWidget {
  const _PassengerCard({required this.p});
  final PnrPassenger p;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final colour = seatColour(context, p.state);
    final word = switch (p.state) {
      SeatState.confirmed => context.t('seat_confirmed'),
      SeatState.rac => context.t('seat_rac'),
      SeatState.waiting => context.t('seat_waiting'),
      SeatState.cancelled => context.t('seat_cancelled'),
      SeatState.other => null,
    };
    final place = [
      if (p.coach != null) context.t('coach_c', {'c': p.coach}),
      if (p.seat != null) context.t('seat_s', {'s': p.seat}),
      ?p.berth,
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(top: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colour.withValues(alpha: .45), width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: colour.withValues(alpha: .14),
            child: Text('${p.number}', style: TextStyle(color: colour, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.t('passenger_n', {'n': p.number}), style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 2),
              Text(place.isEmpty ? '—' : place, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (p.booking != null && p.booking != p.current)
                Text(context.t('booked_as', {'s': p.booking}), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(p.status ?? '—', style: tt.titleMedium?.copyWith(color: colour, fontWeight: FontWeight.w800)),
            if (word != null) Text(word, style: tt.labelSmall?.copyWith(color: colour, fontWeight: FontWeight.w700)),
          ]),
        ]),
      ),
    );
  }
}
