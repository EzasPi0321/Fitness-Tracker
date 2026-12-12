import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/app_state.dart';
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
    // The web download gives nothing back, so it can't tell a save from a cancel.
    if (kIsWeb) {
      showToast(context, 'Backup downloaded: $name');
    } else if (saved != null) {
      showToast(context, 'Backup saved');
    }
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t save the backup. Try again.');
  }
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
  if (hasData) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Replace what’s here?'),
        content: const Text(
          'Restoring replaces every log, weight and setting on this device with the backup. '
          'This can’t be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep mine')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
  }

  try {
    await state.importBackup(raw);
  } on FormatException catch (e) {
    if (context.mounted) showToast(context, e.message);
    return false;
  }
  if (context.mounted) {
    final n = state.entries.length;
    showToast(context, 'Restored ${NumberFormat.decimalPattern().format(n)} food ${n == 1 ? 'log' : 'logs'}');
  }
  return true;
}
