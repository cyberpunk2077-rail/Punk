import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../services/rake.dart';

/// The train's coaches in a row, engine first, each coloured by class.
/// Scrolls sideways; long trains have twenty or more coaches. With
/// [onSelect], coaches can be tapped and the [selected] one stands out.
class CoachStrip extends StatelessWidget {
  const CoachStrip({super.key, required this.rake, this.selected, this.onSelect});
  final Rake rake;
  final int? selected;
  final ValueChanged<int>? onSelect;

  static Color colour(BuildContext context, CoachKind kind) => switch (kind) {
        CoachKind.engine => tone(context, Colors.blueGrey.shade700),
        CoachKind.ac => tone(context, Colors.blue.shade700),
        CoachKind.chair => tone(context, Colors.indigo.shade500),
        CoachKind.sleeper => tone(context, Colors.teal.shade700),
        CoachKind.general => tone(context, Colors.orange.shade800),
        CoachKind.pantry => tone(context, Colors.brown.shade500),
        CoachKind.other => tone(context, Colors.grey.shade600),
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final repo = RepoScope.of(context);
    return Container(
      key: const ValueKey('coach_strip'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: .6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.train_rounded, size: 18, color: cs.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(context.t('coach_position'), style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          ),
          Text('${rake.coaches.where((c) => c.kind != CoachKind.engine && c.type != 'POWER_CAR').length}', style: tt.labelMedium),
        ]),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (i, c) in rake.coaches.indexed) ...[
              if (i > 0) Container(width: 4, height: 3, color: cs.outlineVariant),
              _CoachBox(
                key: ValueKey('coach_$i'),
                coach: c,
                colour: colour(context, c.kind),
                selected: i == selected,
                onTap: onSelect == null ? null : () => onSelect!(i),
              ),
            ],
          ]),
        ),
        const SizedBox(height: 8),
        if (rake.reversals.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              context.t('coach_reverse', {'st': rake.reversals.map(repo.stationName).join(', ')}),
              style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        Text(context.t('coach_note'), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

class _CoachBox extends StatelessWidget {
  const _CoachBox({super.key, required this.coach, required this.colour, this.selected = false, this.onTap});
  final Coach coach;
  final Color colour;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final engine = coach.kind == CoachKind.engine;
    final label = engine ? context.t('coach_engine') : coach.name;
    final cls = engine ? null : coach.cls;
    final radius = engine
        ? const BorderRadius.horizontal(left: Radius.circular(16), right: Radius.circular(6))
        : BorderRadius.circular(6);
    final box = Container(
        constraints: const BoxConstraints(minWidth: 44),
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: colour,
          borderRadius: radius,
          border: selected ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 3) : null,
          boxShadow: selected ? [BoxShadow(color: colour.withValues(alpha: .5), blurRadius: 8)] : null,
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (engine) const Icon(Icons.train_rounded, size: 16, color: Colors.white),
          Text(
            label,
            maxLines: 1,
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: engine ? 10 : 13),
          ),
          if (cls != null && cls != coach.name && cls != 'GS')
            Text(cls, style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w600)),
        ]),
    );
    return Tooltip(
      message: [label, if (cls != null && cls != coach.name) cls].join(' · '),
      child: onTap == null
          ? box
          : Semantics(
              button: true,
              selected: selected,
              child: InkWell(borderRadius: radius, onTap: onTap, child: box),
            ),
    );
  }
}
