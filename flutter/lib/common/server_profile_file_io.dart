import 'dart:io';

Future<void> saveServerProfileFile(String path, String contents) async {
  await File(path).writeAsString(contents);
}
