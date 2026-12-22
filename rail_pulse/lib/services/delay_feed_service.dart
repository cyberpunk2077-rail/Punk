import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Fetches the compact live `delays.json` snapshot hosted on Supabase Storage
/// (or any HTTPS endpoint):
///
/// ```json
/// { "updatedAt": 1797870000, "trains": { "12951": {"d": 18}, "12009": {"c": 1} } }
/// ```
///
/// Configure at build/run time with:
///   `--dart-define=DELAYS_URL=https://<project>.supabase.co/storage/v1/object/public/live/delays.json`
///
/// Fails silently offline so the app always keeps working with bundled timetables.
class DelayFeedService extends ChangeNotifier {
  DelayFeedService({String? url}) : url = url ?? const String.fromEnvironment('DELAYS_URL');

  final String url;

  final Map<String, int> _delays = {};
  final Set<String> _cancelled = {};
  DateTime? _updatedAt;
  bool _loading = false;

  bool get isConfigured => url.trim().isNotEmpty;
  bool get isLoading => _loading;
  DateTime? get updatedAt => _updatedAt;
  int get lateCount => _delays.length;
  int get cancelledCount => _cancelled.length;
  Set<String> get cancelledTrains => Set.unmodifiable(_cancelled);

  /// Live delay in minutes for [trainNumber], or null if on-time / unknown.
  int? delayFor(String trainNumber) => _delays[trainNumber.trim().padLeft(5, '0')];

  /// True if [trainNumber] is flagged cancelled in the latest feed.
  bool isCancelled(String trainNumber) => _cancelled.contains(trainNumber.trim().padLeft(5, '0'));

  /// Fetches the latest `delays.json`. Safe to call on startup and pull-to-refresh.
  Future<bool> refresh() async {
    if (!isConfigured || _loading) return false;
    _loading = true;
    try {
      final resp = await http.get(Uri.parse(url.trim())).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return false;

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final trains = (data['trains'] as Map?)?.cast<String, dynamic>() ?? const {};

      _delays.clear();
      _cancelled.clear();
      for (final e in trains.entries) {
        final no = e.key.trim().padLeft(5, '0');
        final val = e.value;
        if (val is Map) {
          if (val['c'] == 1 || val['c'] == true) {
            _cancelled.add(no);
          } else if (val['d'] is num) {
            final mins = (val['d'] as num).toInt();
            if (mins > 0 && mins <= 720) _delays[no] = mins;
          }
        }
      }

      final ts = data['updatedAt'];
      if (ts is num) {
        _updatedAt = DateTime.fromMillisecondsSinceEpoch(ts.toInt() * 1000);
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    } finally {
      _loading = false;
    }
  }
}
