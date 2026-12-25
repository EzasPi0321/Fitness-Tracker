import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../data/app_state.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import 'common.dart';

/// Saves everything to a JSON file the person keeps or moves to another device.
/// Phones and Windows ask where to save it; the web downloads it.
Future<void> saveBackup(BuildContext context) async {
  final state = AppScope.read(context);
  final name = 'FitTrack-backup-${DateFormat('yyyy-MM-dd').format(DateTime.now())}.json';
  try {
    final saved = await FilePicker.saveFile(
      fileName: name,
      bytes: utf8.encode(state.exportBackup()),
      mimeType: 'application/json',
      dialogTitle: 'Save your FitTrack backup',
    );
    if (!context.mounted) return;
    // The web download gives nothing back, so it can't tell a save from a cancel: ask, rather
    // than call a backup done that may not exist.
    if (kIsWeb) {
      final done = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Did the file save?'),
          content: Text('Look for $name in Files or your downloads.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Try again')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Yes, it’s saved')),
          ],
        ),
      );
      if (done == true) {
        state.markBackedUp();
      } else if (done == false && context.mounted) {
        await saveBackup(context);
      }
    } else if (saved != null) {
      state.markBackedUp();
      showToast(context, 'Backup saved');
    }
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t save the backup. Try again.');
  }
}

/// What a backup holds, in a line: "1,204 food logs, 86 weigh-ins · saved 3 Dec 2026". Null when
/// the file can't be read; restoring it then says why.
String? backupContents(String raw) {
  final Object? j;
  try {
    j = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (j is! Map || j['app'] != 'FitTrack') return null;
  final file = j;
  int count(String k) => switch (file[k]) {
    final List l => l.length,
    _ => 0,
  };
  String part(int n, String one, String many) => '${NumberFormat.decimalPattern().format(n)} ${n == 1 ? one : many}';
  final at = DateTime.tryParse('${j['exportedAt']}');
  return '${part(count('entries'), 'food log', 'food logs')}, ${part(count('weights'), 'weigh-in', 'weigh-ins')}'
      '${at == null ? '' : ' · saved ${DateFormat('d MMM yyyy').format(at)}'}';
}

/// Picks a backup file and replaces everything on this device with it, after asking when
/// there's anything here to lose. Returns true once restored.
Future<bool> restoreBackup(BuildContext context) async {
  final state = AppScope.read(context);
  final PlatformFile? file;
  try {
    file = await FilePicker.pickFile(
      dialogTitle: 'Choose a FitTrack backup',
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t open the file picker. Try again.');
    return false;
  }
  if (file == null || !context.mounted) return false;

  final String raw;
  try {
    raw = utf8.decode(await file.readAsBytes());
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t read that file.');
    return false;
  }
  if (!context.mounted) return false;

  final hasData = !state.isSample && (state.profile != null || state.entries.isNotEmpty);
  final contents = backupContents(raw);
  if (hasData && contents != null) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Replace what’s here?'),
        content: Text(
          'The backup has $contents.\n\n'
          'This device has ${NumberFormat.decimalPattern().format(state.entries.length)} food '
          '${state.entries.length == 1 ? 'log' : 'logs'}. Restoring replaces every log, weight and setting here. '
          'You can undo it straight afterwards.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep mine')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
  }

  final before = hasData ? state.snapshot() : null;
  // Restoring swaps the whole screen out, so hold on to what shows the message.
  final host = Navigator.of(context, rootNavigator: true).context;
  try {
    await state.importBackup(raw);
  } on FormatException catch (e) {
    if (context.mounted) showToast(context, e.message);
    return false;
  }
  if (host.mounted) {
    final n = state.entries.length;
    showToast(
      host,
      'Restored ${NumberFormat.decimalPattern().format(n)} food ${n == 1 ? 'log' : 'logs'}',
      actionLabel: before == null ? null : 'Undo',
      onAction: before == null ? null : () => state.restoreSnapshot(before),
    );
  }
  return true;
}

/// "Last backup 12 days ago", for the Settings row.
String lastBackupText(DateTime? at, DateTime now) {
  if (at == null) return 'Never backed up yet';
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days <= 0) return 'Last backup today';
  if (days == 1) return 'Last backup yesterday';
  return 'Last backup $days days ago';
}

/// A nudge on Today when a backup is overdue (see [AppState.backupDue]).
class BackupBanner extends StatelessWidget {
  const BackupBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.backupDue) return const SizedBox.shrink();
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: S.lg),
      child: Rise(
        always: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(S.lg, S.md, S.sm, S.md),
          decoration: BoxDecoration(
            color: t.raised,
            borderRadius: BorderRadius.circular(S.radiusControl + 4),
            border: Border.all(color: t.border),
          ),
          child: LayoutBuilder(
            builder: (context, c) {
              // On a narrow phone the button goes under the text instead of crushing it.
              final narrow = c.maxWidth < 320;
              final button = FilledButton(onPressed: () => saveBackup(context), child: const Text('Back up'));
              final row = Row(
                children: [
                  FIcon(Symbols.download, color: t.fg, weight: FontWeight.w600),
                  const SizedBox(width: S.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Time for a backup', style: tt.titleSmall),
                        Text(
                          '${lastBackupText(state.lastBackupAt, DateTime.now())}. Your log lives only on this device.',
                          style: tt.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: S.sm),
                  if (!narrow) button,
                  IconButton(
                    tooltip: 'Not now',
                    onPressed: state.snoozeBackup,
                    icon: FIcon(Symbols.close, size: 20, color: t.muted, weight: FontWeight.w500),
                  ),
                ],
              );
              if (!narrow) return row;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  row,
                  const SizedBox(height: S.sm),
                  Padding(
                    padding: const EdgeInsets.only(right: S.sm),
                    child: button,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
