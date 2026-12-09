// What the muster form remembers between visits: the last head count and the
// last programme a day was marked against. Kept on this machine only
// (SharedPreferences), never in the database — a convenience, not a record.

import 'package:shared_preferences/shared_preferences.dart';

class MusterPrefs {
  static const _headCountKey = 'muster.lastHeadCount';
  static const _projectKey = 'muster.lastProject';

  /// Last head count (1..50), or null if none saved yet.
  static Future<int?> headCount() async {
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getInt(_headCountKey);
      return v == null || v < 1 || v > 50 ? null : v;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> project() async {
    try {
      final p = await SharedPreferences.getInstance();
      final v = (p.getString(_projectKey) ?? '').trim();
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  /// Saves whichever is given. A failure is ignored: forgetting a default
  /// must never stop a day being recorded.
  static Future<void> remember({int? headCount, String? project}) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (headCount != null && headCount >= 1 && headCount <= 50) {
        await p.setInt(_headCountKey, headCount);
      }
      final name = (project ?? '').trim();
      if (name.isNotEmpty) await p.setString(_projectKey, name);
    } catch (_) {}
  }
}
