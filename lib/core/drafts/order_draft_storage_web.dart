import 'package:shared_preferences/shared_preferences.dart';

Future<String?> read(String key) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(key);
}

Future<void> write(String key, String contents) async {
  final prefs = await SharedPreferences.getInstance();
  if (!await prefs.setString(key, contents)) {
    throw StateError('Could not save order draft');
  }
}
