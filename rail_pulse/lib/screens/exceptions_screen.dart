import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../widgets/common.dart';

class ExceptionsScreen extends StatelessWidget {
  const ExceptionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final kinds = ExceptionKind.values;
    return DefaultTabController(
      length: kinds.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.t('exceptions')),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              for (final k in kinds)
                Tab(text: '${context.exceptionLabel(k)} (${repo.exceptions.where((e) => e.kind == k).length})'),
            ],
          ),
        ),
        body: TabBarView(children: [
          for (final k in kinds) _list(context, repo.exceptions.where((e) => e.kind == k).toList()),
        ]),
      ),
    );
  }

  Widget _list(BuildContext context, List<TrainException> items) {
    final repo = RepoScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    if (items.isEmpty) {
      return EmptyState(icon: Icons.check_circle_outline, title: context.t('nothing'));
    }
    items.sort((a, b) => a.date.compareTo(b.date));
    return ListView(padding: const EdgeInsets.all(8), children: [
      PageFrame(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (items.any((e) => e.demo))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                context.t('demo_note'),
                style: tt.bodySmall?.copyWith(color: cs.error),
              ),
            ),
          for (final e in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  leading: CircleAvatar(
                    backgroundColor: cs.errorContainer,
                    child: Icon(_icon(e.kind), color: cs.onErrorContainer),
                  ),
                  title: Text('${e.trainNumber}  ${switch (repo.train(e.trainNumber)) { final t? => repo.trainName(t), _ => '' }}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SizedBox(height: 4),
                    Text(context.date(e.date), style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                    Text(e.detail),
                  ]),
                  onTap: () {
                    final t = repo.train(e.trainNumber);
                    if (t != null) openTrain(context, t);
                  },
                ),
              ),
            ),
        ]),
      ),
    ]);
  }

  IconData _icon(ExceptionKind k) => switch (k) {
        ExceptionKind.cancelled => Icons.cancel_outlined,
        ExceptionKind.rescheduled => Icons.update,
        ExceptionKind.diverted => Icons.alt_route,
        ExceptionKind.shortTerminated => Icons.last_page,
      };
}
