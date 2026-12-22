import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../widgets/common.dart';

class HeritageScreen extends StatelessWidget {
  const HeritageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final trains = repo.heritageTrains;
    return Scaffold(
      appBar: AppBar(title: Text(context.t('heritage'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 32), children: [
        PageFrame(
          maxWidth: 1320,
          child: LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth > 760 ? 2 : 1;
            final w = (c.maxWidth - (cols - 1) * 12) / cols;
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final t in trains) SizedBox(width: w, child: _HeritageCard(train: t)),
            ]);
          }),
        ),
      ]),
    );
  }
}

class _HeritageCard extends StatelessWidget {
  const _HeritageCard({required this.train});
  final Train train;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    const brown = Color(0xFF6D4C41);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openTrain(context, train),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            constraints: const BoxConstraints(minHeight: 110),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF5D4037), Color(0xFF2E7D32)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Stack(children: [
              Positioned(
                right: -10,
                bottom: -18,
                child: Icon(Icons.landscape_rounded, size: 130, color: Colors.white.withValues(alpha: .15)),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(train.number,
                      style: tt.labelLarge?.copyWith(color: Colors.white70, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 28),
                  Text(RepoScope.of(context).trainName(train),
                      style: tt.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                ]),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                '${repo.stationName(train.origin.code)} → ${repo.stationName(train.destination.code)}',
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: tone(context, brown)),
              ),
              const SizedBox(height: 4),
              Text(
                '${formatHm(train.origin.depAbs)} – ${formatHm(train.destination.arrAbs)} · '
                '${formatDuration(train.durationMinutes)} · ${train.totalKm} km',
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              if (train.about != null) ...[
                const SizedBox(height: 10),
                Text(train.about!, style: tt.bodyMedium),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
