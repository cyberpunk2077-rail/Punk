import 'package:flutter/material.dart';

import '../app.dart';
import '../l10n/l10n.dart';

/// Shown once on first launch so the user chooses their preferred language.
/// The choice is saved to SharedPreferences and can be changed later in More.
class LanguageOnboardingScreen extends StatefulWidget {
  const LanguageOnboardingScreen({super.key});

  @override
  State<LanguageOnboardingScreen> createState() => _LanguageOnboardingScreenState();
}

class _LanguageOnboardingScreenState extends State<LanguageOnboardingScreen> {
  String? _selected;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _selected ??= RepoScope.of(context).language;
  }

  Future<void> _confirm() async {
    if (_saving || _selected == null) return;
    setState(() => _saving = true);
    final repo = RepoScope.of(context);
    await repo.setLanguage(_selected!);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final activeLang = _selected ?? 'en';

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const BrandMark(),
                      const SizedBox(height: 18),
                      Text(
                        translate(activeLang, 'choose_language'),
                        style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Select your default language for Rail Mate. You can change it anytime in More → Language.',
                        style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    itemCount: appLanguages.length,
                    itemBuilder: (_, i) {
                      final l = appLanguages[i];
                      final selected = l.code == activeLang;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          clipBehavior: Clip.antiAlias,
                          color: selected ? cs.primaryContainer.withValues(alpha: .45) : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: selected ? cs.primary : cs.outlineVariant.withValues(alpha: .5),
                              width: selected ? 1.5 : 1,
                            ),
                          ),
                          child: ListTile(
                            minTileHeight: 60,
                            leading: CircleAvatar(
                              backgroundColor: selected ? cs.primary : cs.surfaceContainerHighest,
                              child: Text(
                                l.native.characters.first,
                                style: TextStyle(
                                  color: selected ? cs.onPrimary : cs.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            title: Text(
                              l.native,
                              textDirection: l.rtl ? TextDirection.rtl : TextDirection.ltr,
                              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(l.english),
                            trailing: selected
                                ? Icon(Icons.check_circle_rounded, color: cs.primary)
                                : Icon(Icons.circle_outlined, color: cs.outline),
                            onTap: () => setState(() => _selected = l.code),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _confirm,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.arrow_forward_rounded),
                    label: const Text(
                      'Continue',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
