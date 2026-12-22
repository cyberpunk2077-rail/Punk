import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../screens/train_detail_screen.dart';

/// Width classes used across the app (Material 3 window size classes).
enum SizeClass { compact, medium, expanded }

extension ResponsiveX on BuildContext {
  SizeClass get sizeClass {
    final w = MediaQuery.sizeOf(this).width;
    return w < 600 ? SizeClass.compact : w < 1000 ? SizeClass.medium : SizeClass.expanded;
  }

  bool get isExpanded => sizeClass == SizeClass.expanded;
}

/// Side padding that centres content of [maxWidth] inside [width], never
/// less than 8 px.
double framePad(double width, [double maxWidth = 1280]) =>
    width > maxWidth + 16 ? (width - maxWidth) / 2 : 8;

/// Centres content and caps its width so pages read well on wide screens.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.child, this.maxWidth = 1280});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      );
}

/// Scrollable page with a title. [children] form the header; long lists go in
/// [itemCount]/[itemBuilder] and are built lazily, in [columns] side by side
/// once the screen is wide enough for them.
class TabPage extends StatelessWidget {
  const TabPage({
    super.key,
    required this.title,
    this.header = const [],
    this.actions,
    this.itemCount = 0,
    this.itemBuilder,
    this.maxColumns = 1,
    this.maxWidth = 1280,
  });
  final String title;
  final List<Widget> header;
  final List<Widget>? actions;
  final int itemCount;
  final IndexedWidgetBuilder? itemBuilder;
  final int maxColumns;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, c) {
          final cols = maxColumns > 1 && c.maxWidth >= 900 ? maxColumns : 1;
          final width = cols > 1 ? maxWidth * 1.5 : maxWidth;
          final pad = framePad(c.maxWidth, width);
          return CustomScrollView(slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, 0),
              sliver: SliverList.list(children: header),
            ),
            if (itemBuilder != null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, 32),
                sliver: LazyColumns(itemCount: itemCount, itemBuilder: itemBuilder!, columns: cols),
              )
            else
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ]);
        }),
      ),
    );
  }
}

/// A lazily built sliver list that places [columns] items per row.
class LazyColumns extends StatelessWidget {
  const LazyColumns({super.key, required this.itemCount, required this.itemBuilder, this.columns = 1, this.gap = 10});
  final int itemCount, columns;
  final IndexedWidgetBuilder itemBuilder;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final rows = (itemCount + columns - 1) ~/ columns;
    return SliverList.builder(
      itemCount: rows,
      itemBuilder: (context, r) {
        if (columns == 1) {
          return Padding(padding: EdgeInsets.only(bottom: gap), child: itemBuilder(context, r));
        }
        return Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var k = 0; k < columns; k++) ...[
              if (k > 0) SizedBox(width: gap),
              Expanded(
                child: r * columns + k < itemCount ? itemBuilder(context, r * columns + k) : const SizedBox(),
              ),
            ],
          ]),
        );
      },
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
        child: Row(children: [
          Expanded(
            child: Text(text,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ),
          ?trailing,
        ]),
      );
}

Color typeColor(String type, ColorScheme cs) => switch (type) {
      'Rajdhani' => const Color(0xFFC62828),
      'Shatabdi' || 'Jan Shatabdi' || 'Gatimaan' => const Color(0xFF1565C0),
      'Vande Bharat' => const Color(0xFFE65100),
      'Duronto' => const Color(0xFF00695C),
      'Superfast' => const Color(0xFF5E35B1),
      'Express' => const Color(0xFF0E7C66),
      'Mail' => const Color(0xFF283593),
      'Passenger' => const Color(0xFF546E7A),
      'MEMU' || 'DEMU' => const Color(0xFF558B2F),
      'Suburban' => const Color(0xFF00838F),
      'Garib Rath' => const Color(0xFFAD5700),
      'Special' => const Color(0xFFAD1457),
      'Sampark Kranti' || 'Double Decker' => const Color(0xFFD84315),
      'Heritage' => const Color(0xFF8D6E63),
      _ => cs.primary,
    };

class TypeBadge extends StatelessWidget {
  const TypeBadge(this.type, {super.key});
  final String type;

  @override
  Widget build(BuildContext context) {
    final c = tone(context, typeColor(type, Theme.of(context).colorScheme));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .12),
        border: Border.all(color: c.withValues(alpha: .3), width: 0.8),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        type,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .2),
      ),
    );
  }
}

void openTrain(BuildContext context, Train t) {
  RepoScope.of(context).addRecent(t.number);
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => TrainDetailScreen(train: t),
  ));
}

/// Compact train summary: number, name, origin → destination, timings.
class TrainCard extends StatelessWidget {
  const TrainCard(
      {super.key, required this.train, this.from, this.to, this.onTap, this.notes = const []});
  final Train train;
  final Stop? from, to;
  final VoidCallback? onTap;

  /// Short lines shown above the train, e.g. that it leaves from a nearby station.
  final List<String> notes;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    // Premium trains get their own colour: Vande Bharat orange, Rajdhani light blue.
    final style = switch (train) {
      _ when train.type == 'Vande Bharat' => (
          accent: const Color(0xFFE65100),
          light: const Color(0xFFFFF3E0),
          lightBorder: const Color(0xFFFFB74D),
          dark: const Color(0xFF3A2410),
          darkBorder: const Color(0xFF8D4E15),
        ),
      _ when train.isRajdhani => (
          accent: const Color(0xFF1565C0),
          light: const Color(0xFFE3F2FD),
          lightBorder: const Color(0xFF90CAF9),
          dark: const Color(0xFF0F2A42),
          darkBorder: const Color(0xFF2B5F8E),
        ),
      _ => null,
    };
    final special = style != null;
    final accent = style == null ? cs.primary : tone(context, style.accent);
    final cardColor = style == null ? null : (isDark ? style.dark : style.light);
    final cardShape = style == null
        ? null
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: isDark ? style.darkBorder : style.lightBorder, width: 1.2),
          );
    final a = from ?? train.origin, b = to ?? train.destination;
    final dur = b.arrAbs - a.depAbs;
    final dayShift = b.arrAbs ~/ 1440 - a.depAbs ~/ 1440;

    return Card(
      color: cardColor,
      shape: cardShape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap ?? () => openTrain(context, train),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final note in notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: cs.tertiaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.near_me_rounded, size: 14, color: cs.onTertiaryContainer),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(note,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.labelMedium?.copyWith(color: cs.onTertiaryContainer, fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
              ),
            Row(children: [
              Text(train.number,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: accent)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(repo.trainName(train),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 116),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: TypeBadge(train.type),
                ),
              ),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              _End(time: formatHm(a.depAbs), code: a.code, name: repo.stationName(a.code)),
              Expanded(
                child: Column(children: [
                  Text(formatDuration(dur), style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 4),
                  Row(children: [
                    Icon(Icons.circle, size: 7, color: accent),
                    Expanded(child: Divider(color: special ? accent.withValues(alpha: .35) : cs.outlineVariant, thickness: 1.5)),
                    Icon(Icons.train_rounded, size: 16, color: accent),
                    Expanded(child: Divider(color: special ? accent.withValues(alpha: .35) : cs.outlineVariant, thickness: 1.5)),
                    Icon(Icons.circle_outlined, size: 7, color: accent),
                  ]),
                  const SizedBox(height: 4),
                  Text('${b.km - a.km} km', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              _End(
                time: formatHm(b.arrAbs) + (dayShift > 0 ? ' +$dayShift' : ''),
                code: b.code,
                name: repo.stationName(b.code),
                end: true,
              ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Icon(Icons.event_repeat, size: 15, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Flexible(
                child: Text(context.runDays(train),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelMedium?.copyWith(letterSpacing: 1)),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Wrap(spacing: 4, alignment: WrapAlignment.end, children: [
                  // "≈" and fainter chips: usual classes for the type, not confirmed.
                  if (train.classesTypical && train.classes.isNotEmpty)
                    Tooltip(
                      message: context.t('classes_usual'),
                      child: Text('≈', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                  for (final c in train.classes)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: train.classesTypical ? cs.outlineVariant.withValues(alpha: .5) : cs.outlineVariant),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(c,
                          style: train.classesTypical
                              ? tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)
                              : tt.labelSmall),
                    ),
                ]),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _End extends StatelessWidget {
  const _End({required this.time, required this.code, required this.name, this.end = false});
  final String time, code, name;
  final bool end;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return SizedBox(
      width: 104,
      child: Column(
        crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(time, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          ),
          Text(code, style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
          Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: end ? TextAlign.end : TextAlign.start,
              style: tt.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message});
  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(children: [
        Icon(icon, size: 52, color: cs.outline),
        const SizedBox(height: 12),
        Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
        if (message != null) ...[
          const SizedBox(height: 6),
          Text(message!,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant)),
        ],
      ]),
    );
  }
}

/// Opens a searchable bottom sheet and returns the chosen station.
Future<Station?> pickStation(BuildContext context, {String? title}) {
  return showModalBottomSheet<Station>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _SearchSheet<Station>(
      title: title ?? context.t('which_station'),
      hint: context.t('station_search'),
      search: RepoScope.of(context).searchStations,
      itemBuilder: (ctx, s) => ListTile(
        leading: CircleAvatar(
          child: FittedBox(child: Padding(padding: const EdgeInsets.all(4), child: Text(s.code))),
        ),
        title: Text(RepoScope.of(ctx).stationTitle(s)),
        // In other languages, the English name helps match signboards and tickets.
        subtitle: Text(
          [if (RepoScope.of(ctx).localNames) s.name, if (s.state.isNotEmpty) s.state].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => Navigator.pop(ctx, s),
      ),
    ),
  );
}

/// Opens a searchable bottom sheet and returns the chosen train.
Future<Train?> pickTrain(BuildContext context, {String? title}) {
  return showModalBottomSheet<Train>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _SearchSheet<Train>(
      title: title ?? context.t('which_train'),
      hint: context.t('train_search'),
      keyboard: TextInputType.text,
      search: RepoScope.of(context).searchTrains,
      itemBuilder: (ctx, t) => ListTile(
        leading: CircleAvatar(
          backgroundColor: tone(ctx, typeColor(t.type, Theme.of(ctx).colorScheme)).withValues(alpha: .15),
          child: Icon(Icons.train_rounded, color: tone(ctx, typeColor(t.type, Theme.of(ctx).colorScheme))),
        ),
        title: Text('${t.number}  ${RepoScope.of(ctx).trainName(t)}', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('${t.origin.code} → ${t.destination.code} · ${ctx.runDays(t)}'),
        onTap: () => Navigator.pop(ctx, t),
      ),
    ),
  );
}

class _SearchSheet<T> extends StatefulWidget {
  const _SearchSheet({
    required this.title,
    required this.hint,
    required this.search,
    required this.itemBuilder,
    this.keyboard = TextInputType.text,
  });
  final String title, hint;
  final List<T> Function(String) search;
  final Widget Function(BuildContext, T) itemBuilder;
  final TextInputType keyboard;

  @override
  State<_SearchSheet<T>> createState() => _SearchSheetState<T>();
}

class _SearchSheetState<T> extends State<_SearchSheet<T>> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final results = widget.search(_q);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .85,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              autofocus: true,
              keyboardType: widget.keyboard,
              decoration: InputDecoration(
                hintText: widget.hint,
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ]),
        ),
        Expanded(
          child: results.isEmpty
              ? EmptyState(icon: Icons.search_off, title: context.t('no_matches'))
              : ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (c, i) => widget.itemBuilder(c, results[i]),
                ),
        ),
      ]),
    );
  }
}

/// Date choices on one line: equal widths, text shrinks to fit.
class DateOptionRow extends StatelessWidget {
  const DateOptionRow(this.options, {super.key});
  final List<DateOption> options;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(child: options[i]),
        ],
      ]);
}

class DateOption extends StatelessWidget {
  const DateOption({super.key, required this.label, required this.selected, required this.onTap, this.icon});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? cs.secondaryContainer : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: selected ? cs.secondaryContainer : cs.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (icon != null) ...[
                      Icon(icon, size: 16, color: selected ? fg : cs.primary),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      label,
                      maxLines: 1,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: fg,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
