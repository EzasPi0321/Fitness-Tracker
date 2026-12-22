import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../data/app_state.dart';
import '../design/tokens.dart';
import 'backup.dart';
import 'common.dart';

/// Stays up while changes aren't reaching storage: until it's fixed, what's on screen is lost
/// when the app closes, so it can't be dismissed.
class SaveFailedBanner extends StatelessWidget {
  const SaveFailedBanner({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppScope.of(context).saveFailed) return const SizedBox.shrink();
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: t.raised,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(S.lg, S.sm, S.lg, S.sm),
            child: Row(
              children: [
                FIcon(Symbols.warning, color: t.overText, weight: FontWeight.w600),
                const SizedBox(width: S.md),
                Expanded(
                  child: Text(
                    'Your last change wasn’t saved. This device’s storage may be full or blocked.',
                    style: tt.bodyMedium,
                  ),
                ),
                const SizedBox(width: S.sm),
                FilledButton(onPressed: () => saveBackup(context), child: const Text('Back up')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The saved log couldn't be opened. Nothing is overwritten until the person picks a way on.
class RecoveryScreen extends StatelessWidget {
  const RecoveryScreen({super.key});

  Future<void> _export(BuildContext context) async {
    final raw = AppScope.read(context).damagedDocument;
    if (raw == null) return;
    try {
      await FilePicker.saveFile(
        fileName: 'FitTrack-damaged-${DateFormat('yyyy-MM-dd').format(DateTime.now())}.json',
        bytes: utf8.encode(raw),
        mimeType: 'application/json',
        dialogTitle: 'Save the damaged file',
      );
    } catch (_) {
      if (context.mounted) showToast(context, 'Couldn’t save the file. Try again.');
    }
  }

  Future<void> _startAgain(BuildContext context) async {
    final state = AppScope.read(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Start again?'),
        content: const Text(
          'You’ll set FitTrack up from the beginning, with an empty log. A copy of the damaged file stays on this '
          'device, but the app can’t open it. Export it first if you want to keep it safe.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Start again')),
        ],
      ),
    );
    if (ok != true) return;
    await state.startAfterDamage();
    if (context.mounted && state.damagedDocument != null) {
      showToast(context, 'Couldn’t keep a copy of the damaged file. Export it, then free up some storage.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(S.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ScreenTitle('Your log couldn’t be opened'),
                  const SizedBox(height: S.md),
                  Text(
                    'The saved file is damaged. Nothing has been deleted or changed. If you have a backup, '
                    'restoring it is the quickest way back.',
                    style: tt.bodyLarge!.copyWith(color: t.muted),
                  ),
                  const SizedBox(height: S.xl),
                  FilledButton(onPressed: () => restoreBackup(context), child: const Text('Restore a backup')),
                  const SizedBox(height: S.sm),
                  OutlinedButton(onPressed: () => _export(context), child: const Text('Export the damaged file')),
                  const SizedBox(height: S.sm),
                  TextButton(onPressed: () => _startAgain(context), child: const Text('Start again')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
