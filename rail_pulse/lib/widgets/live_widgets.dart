import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../services/live_api_service.dart';

/// Explains why live data could not be shown, with a way to try again and,
/// where there is one, a way round it.
class LiveProblemView extends StatelessWidget {
  const LiveProblemView({super.key, required this.error, this.onRetry, this.other});
  final Object error;
  final VoidCallback? onRetry;

  /// A second way to get the answer, e.g. the official page.
  final Widget? other;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final key = error is LiveApiError ? (error as LiveApiError).textKey : 'live_unavailable';
    final offline = error is LiveApiError && (error as LiveApiError).problem == LiveApiProblem.offline;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(offline ? Icons.wifi_off_rounded : Icons.cloud_off_rounded, size: 48, color: cs.outline),
        const SizedBox(height: 12),
        Text(context.t(key), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 16),
        Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
          if (onRetry != null && !(error is LiveApiError && (error as LiveApiError).problem == LiveApiProblem.notSetUp))
            FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: Text(context.t('reload'))),
          ?other,
        ]),
      ]),
    );
  }
}

/// Green when confirmed or on time, orange for RAC or a little late, red for
/// waiting list or very late, grey when cancelled.
Color seatColour(BuildContext context, SeatState s) => tone(context, switch (s) {
      SeatState.confirmed => const Color(0xFF2E7D32),
      SeatState.rac => const Color(0xFFE65100),
      SeatState.waiting => const Color(0xFFC62828),
      SeatState.cancelled => const Color(0xFF616161),
      SeatState.other => const Color(0xFF455A64),
    });

Color delayColour(BuildContext context, int minutes, {bool cancelled = false}) => tone(
    context,
    cancelled
        ? const Color(0xFF616161)
        : minutes <= 0
            ? const Color(0xFF2E7D32)
            : minutes < 30
                ? const Color(0xFFE65100)
                : const Color(0xFFC62828));

/// A small rounded label in [colour].
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, required this.colour, this.icon});
  final String text;
  final Color colour;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: colour.withValues(alpha: .12),
          border: Border.all(color: colour.withValues(alpha: .35)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 14, color: colour), const SizedBox(width: 4)],
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colour, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ]),
      );
}
