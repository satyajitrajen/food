import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<File> _file(String key) async {
  final support = await getApplicationSupportDirectory();
  return File('${support.path}/$key.json');
}

Future<String?> read(String key) async {
  final file = await _file(key);
  return await file.exists() ? file.readAsString() : null;
}

Future<void> write(String key, String contents) async {
  final file = await _file(key);
  await file.parent.create(recursive: true);
  final pending = File('${file.path}.tmp');
  await pending.writeAsString(contents, flush: true);
  // Both files live on the same filesystem; a partial write never replaces
  // the last complete draft.
  await pending.rename(file.path);
}
