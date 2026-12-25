import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Stores a user-calibrated opening end point per series.
/// The series identifier is encoded in the preference key, never logged or sent
/// over the network.
class SeriesIntroMarkerStore {
  static String _keyFor(String seriesId) =>
      'nexo_series_intro_end_${base64Url.encode(utf8.encode(seriesId))}';

  static Future<Duration?> read(String seriesId) async {
    final id = seriesId.trim();
    if (id.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final milliseconds = prefs.getInt(_keyFor(id));
    return milliseconds == null ? null : Duration(milliseconds: milliseconds);
  }

  static Future<void> write(String seriesId, Duration endpoint) async {
    final id = seriesId.trim();
    if (id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyFor(id), endpoint.inMilliseconds);
  }
}
