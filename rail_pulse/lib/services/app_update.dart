import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../app.dart' show appVersion;

/// A version of Rail Mate on the website, from its version.json (written by
/// website/build_site.py next to the APKs in download/).
class AppRelease {
  const AppRelease({
    required this.version,
    required this.apk,
    this.sha256,
    this.size,
    this.apkOld,
    this.sha256Old,
    this.sizeOld,
  });

  final String version;

  /// Where the APK is (absolute), its SHA-256 and size in bytes; and the same
  /// for the APK for older 32-bit phones.
  final Uri apk;
  final String? sha256;
  final int? size;
  final Uri? apkOld;
  final String? sha256Old;
  final int? sizeOld;

  /// The website's answer, with addresses made absolute against [base].
  static AppRelease? fromJson(Map<String, dynamic> j, Uri base) {
    final version = j['version'], apk = j['apk'];
    if (version is! String || !RegExp(r'^\d+(\.\d+)*$').hasMatch(version) || apk is! String || apk.isEmpty) return null;
    String? hash(Object? v) => v is String && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(v) ? v.toLowerCase() : null;
    return AppRelease(
      version: version,
      apk: base.resolve(apk),
      sha256: hash(j['sha256']),
      size: j['size'] is num ? (j['size'] as num).round() : null,
      apkOld: j['apkOld'] is String && (j['apkOld'] as String).isNotEmpty ? base.resolve(j['apkOld'] as String) : null,
      sha256Old: hash(j['sha256Old']),
      sizeOld: j['sizeOld'] is num ? (j['sizeOld'] as num).round() : null,
    );
  }
}

/// Whether version [a] ("1.0.10") is later than [b] ("1.0.9").
bool isNewerVersion(String a, String b) {
  List<int> parts(String v) => [for (final p in v.split('.')) int.tryParse(p) ?? 0];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
    if (p != q) return p > q;
  }
  return false;
}

enum UpdateProblem { offline, badFile, cannotInstall }

class UpdateError implements Exception {
  const UpdateError(this.problem);
  final UpdateProblem problem;
}

/// Finds a newer Rail Mate on the website and installs it, on Android phones.
///
/// The website is the one the app's live data comes from (RAIL_API, set when
/// the app is built): its /version.json says the latest version. The APK is
/// downloaded inside the app, checked against the SHA-256 there, and handed
/// to Android's installer, which only installs it over this app when it is
/// signed with the same key.
class AppUpdater {
  AppUpdater({String? api, String? current, http.Client? client, MethodChannel? channel, bool? supported})
      : api = (api ?? const String.fromEnvironment('RAIL_API')).trim(),
        current = current ?? appVersion,
        _client = client ?? http.Client(),
        _channel = channel ?? const MethodChannel('rail_mate/update'),
        supported = supported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  static AppUpdater instance = AppUpdater();

  final String api, current;
  final http.Client _client;
  final MethodChannel _channel;

  /// Only Android phones install APKs.
  final bool supported;

  Uri? get versionUrl => api.isEmpty ? null : Uri.parse(api).resolve('/download/version.json');

  /// The website's latest version when it is newer than this app; null when
  /// this one is the latest, or the check cannot be made (no error shown).
  Future<AppRelease?> check() async {
    final url = versionUrl;
    if (!supported || url == null) return null;
    try {
      final r = await _client.get(url, headers: {'Cache-Control': 'no-cache'}).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      final release = body is Map<String, dynamic> ? AppRelease.fromJson(body, url) : null;
      return release != null && isNewerVersion(release.version, current) ? release : null;
    } catch (_) {
      return null;
    }
  }

  /// Whether Android lets Rail Mate install apps; if not, [allowInstall]
  /// opens the setting for it.
  Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;
  Future<void> allowInstall() => _channel.invokeMethod<void>('allowInstall');

  /// Downloads [release]'s APK for this phone, reporting progress from 0 to
  /// 1, then opens the installer. Throws [UpdateError].
  Future<void> install(AppRelease release, {void Function(double part)? onProgress}) async {
    final is64 = await _channel.invokeMethod<bool>('is64') ?? true;
    final old = !is64 && release.apkOld != null;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress' && call.arguments is num) onProgress?.call((call.arguments as num).toDouble());
    });
    final String? path;
    try {
      path = await _channel.invokeMethod<String>('download', {
        'url': (old ? release.apkOld! : release.apk).toString(),
        'sha256': old ? release.sha256Old : release.sha256,
      });
    } on PlatformException catch (e) {
      throw UpdateError(e.code == 'bad_file' ? UpdateProblem.badFile : UpdateProblem.offline);
    } finally {
      _channel.setMethodCallHandler(null);
    }
    if (path == null) throw const UpdateError(UpdateProblem.offline);
    try {
      await _channel.invokeMethod<void>('install', {'path': path});
    } on PlatformException {
      throw const UpdateError(UpdateProblem.cannotInstall);
    }
  }

  // "Later" hides the offer of that version for a day.
  static const _laterKey = 'update_later';

  Future<bool> snoozed(String version, {DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_laterKey)?.split('|');
    if (saved == null || saved.length != 2 || saved[0] != version) return false;
    final at = DateTime.tryParse(saved[1]);
    return at != null && (now ?? DateTime.now()).difference(at) < const Duration(days: 1);
  }

  Future<void> later(String version, {DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_laterKey, '$version|${(now ?? DateTime.now()).toIso8601String()}');
  }
}
