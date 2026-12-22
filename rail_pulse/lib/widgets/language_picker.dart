import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';

/// Bottom sheet listing every app language in its own script.
Future<void> showLanguagePicker(BuildContext context) {
  final repo = RepoScope.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      final tt = Theme.of(ctx).textTheme;
      return SizedBox(
        height: MediaQuery.sizeOf(ctx).height * .8,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(children: [
              Icon(Icons.translate_rounded, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(translate(repo.language, 'choose_language'), style: tt.titleLarge)),
            ]),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: appLanguages.length,
              itemBuilder: (_, i) {
                final l = appLanguages[i];
                final selected = l.code == repo.language;
                return ListTile(
                  minTileHeight: 60,
                  selected: selected,
                  selectedTileColor: cs.primaryContainer.withValues(alpha: .35),
                  leading: CircleAvatar(
                    backgroundColor: selected ? cs.primary : cs.surfaceContainerHighest,
                    child: Text(
                      l.native.characters.first,
                      style: TextStyle(color: selected ? cs.onPrimary : cs.onSurfaceVariant, fontWeight: FontWeight.w700),
                    ),
                  ),
                  title: Text(l.native,
                      textDirection: l.rtl ? TextDirection.rtl : TextDirection.ltr,
                      style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  subtitle: Text(l.english),
                  trailing: selected ? Icon(Icons.check_circle_rounded, color: cs.primary) : null,
                  onTap: () {
                    repo.setLanguage(l.code);
                    Navigator.pop(ctx);
                  },
                );
              },
            ),
          ),
        ]),
      );
    },
  );
}
