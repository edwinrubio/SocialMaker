import 'package:share_plus/share_plus.dart';

import 'crash_log.dart';

/// Opens the system share sheet with the on-device error log (plus the
/// rotated backup when one exists); the user picks where it goes. Returns
/// false when there is nothing to share yet.
Future<bool> shareDiagnostics() async {
  final file = CrashLog.file;
  if (file == null || !await file.exists() || await file.length() == 0) {
    return false;
  }
  final files = [XFile(file.path, mimeType: 'text/plain')];
  final names = ['socialmaker.log'];
  final backup = CrashLog.backupFile;
  if (backup != null && await backup.exists()) {
    files.add(XFile(backup.path, mimeType: 'text/plain'));
    names.add('socialmaker-previous.log');
  }
  await SharePlus.instance.share(
    ShareParams(files: files, fileNameOverrides: names),
  );
  return true;
}
