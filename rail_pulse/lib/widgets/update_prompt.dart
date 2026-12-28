import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_update.dart';

/// Offers a newer Rail Mate when the website has one. At start ([manual]
/// false) it says nothing unless there is an update, and "Later" hides that
/// version for a day; from More ([manual] true) it also says when this is the
/// latest version.
Future<void> offerUpdate(BuildContext context, {bool manual = false, AppUpdater? updater}) async {
  final up = updater ?? AppUpdater.instance;
  if (!up.supported) return;
  final release = await up.check();
  if (!context.mounted) return;
  if (release == null) {
    if (manual) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.t('upd_latest'))));
    return;
  }
  if (!manual && await up.snoozed(release.version)) return;
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateDialog(release: release, updater: up),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.release, required this.updater});
  final AppRelease release;
  final AppUpdater updater;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  double? _progress; // while downloading
  String? _note; // what went wrong, or what to do next
  bool _needsPermission = false;

  Future<void> _update() async {
    final up = widget.updater;
    setState(() => _note = null);
    if (!await up.canInstall()) {
      if (mounted) setState(() => _needsPermission = true);
      return;
    }
    setState(() {
      _needsPermission = false;
      _progress = 0;
    });
    try {
      await up.install(widget.release, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
      // Android's installer is open now; if it is closed without installing,
      // the button is there to try again.
      if (mounted) setState(() => _progress = null);
    } on UpdateError catch (e) {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _note = context.t(switch (e.problem) {
          UpdateProblem.badFile => 'upd_bad',
          UpdateProblem.cannotInstall => 'upd_cannot',
          UpdateProblem.offline => 'upd_failed',
        });
      });
    }
  }

  Future<void> _later() async {
    await widget.updater.later(widget.release.version);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final size = widget.release.size;
    final busy = _progress != null;
    return AlertDialog(
      icon: Icon(Icons.system_update_rounded, color: cs.primary, size: 36),
      title: Text(context.t('upd_title')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.t('upd_body', {'v': widget.release.version}), style: tt.bodyMedium),
        if (size != null) ...[
          const SizedBox(height: 4),
          Text(context.t('upd_size', {'mb': (size / 1e6).round()}), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
        if (busy) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(key: const ValueKey('upd_progress'), value: _progress! > 0 ? _progress : null),
          const SizedBox(height: 6),
          Text(context.t('upd_getting', {'p': (_progress! * 100).round()}), style: tt.bodySmall),
        ],
        if (_needsPermission) ...[
          const SizedBox(height: 12),
          Text(context.t('upd_allow'), key: const ValueKey('upd_allow'), style: tt.bodySmall),
        ],
        if (_note case final note?) ...[
          const SizedBox(height: 12),
          Text(note, key: const ValueKey('upd_note'), style: tt.bodySmall?.copyWith(color: cs.error)),
        ],
      ]),
      actions: [
        TextButton(onPressed: busy ? null : _later, child: Text(context.t('upd_later'))),
        if (_needsPermission)
          FilledButton(
            onPressed: () async {
              await widget.updater.allowInstall();
              if (mounted) setState(() => _needsPermission = false);
            },
            child: Text(context.t('upd_allow_btn')),
          )
        else
          FilledButton(onPressed: busy ? null : _update, child: Text(context.t('upd_now'))),
      ],
    );
  }
}
