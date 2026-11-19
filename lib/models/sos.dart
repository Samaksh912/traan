import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'silent_sms.dart';

/// Everything the SOS action needs besides the screen itself:
/// where the user is, what the message says, and how it gets sent.
class SosService {
  static bool _prepared = false;

  /// Ask for location and SMS permission once, at a calm moment, so no
  /// permission dialog appears in the middle of an emergency.
  static Future<void> prepare() async {
    if (_prepared) return;
    _prepared = true;
    try {
      if (!kIsWeb) {
        final perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          await Geolocator.requestPermission();
        }
      }
    } catch (e) {
      debugPrint('SosService.prepare location error: $e');
    }
    await SilentSms.ensurePermission();
  }

  /// Where the user is right now. Works without internet.
  ///
  /// A fix from Wi-Fi / mobile towers comes within a second or two, even
  /// indoors, so that is tried first. GPS-grade accuracy can take much longer
  /// (often more than ten seconds indoors) so it is only the second try.
  /// If both fail, the last position the phone remembers is used.
  static Future<Position?> currentLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        debugPrint('SOS: location services are switched off');
        return _lastKnown();
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        debugPrint('SOS: location permission refused');
        return _lastKnown();
      }
    } catch (e) {
      debugPrint('SOS: location check failed: $e');
      return _lastKnown();
    }

    for (final attempt in const [
      LocationSettings(
          accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 10)),
      LocationSettings(
          accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)),
    ]) {
      try {
        return await Geolocator.getCurrentPosition(locationSettings: attempt);
      } catch (e) {
        debugPrint('SOS: location attempt (${attempt.accuracy}) failed: $e');
      }
    }
    return _lastKnown();
  }

  /// Waits a little for [pending], then falls back to the last known position.
  static Future<Position?> resolve(Future<Position?> pending,
      {Duration maxWait = const Duration(seconds: 2)}) async {
    try {
      final p = await pending.timeout(maxWait);
      if (p != null) return p;
    } catch (_) {}
    return _lastKnown();
  }

  static Future<Position?> _lastKnown() async {
    try {
      return await Geolocator.getLastKnownPosition();
    } catch (_) {
      return null;
    }
  }

  static Duration? _age(Position p) {
    final DateTime? ts = p.timestamp;
    if (ts == null || ts.year < 2000) return null;
    final d = DateTime.now().difference(ts);
    return d.isNegative ? Duration.zero : d;
  }

  static String _ago(Duration d) =>
      d.inMinutes < 60 ? '${d.inMinutes} min ago' : '${d.inHours} h ago';

  /// Plain ASCII on purpose, so it stays a single SMS.
  static String message(Position? p) {
    if (p == null) {
      return 'SOS! I need help. My location could not be detected, please call me. (Sent via Raksha)';
    }
    final link =
        'https://maps.google.com/?q=${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';
    final age = _age(p);
    final b = StringBuffer('SOS! I need help. ');
    if (age != null && age.inMinutes >= 2) {
      // an old position from before the SOS: say so, do not call it "current"
      b.write('My last known location (${_ago(age)}): $link');
    } else {
      b.write('My current location: $link');
    }
    if (p.accuracy > 150) {
      b.write(' (accurate to about ${p.accuracy.round()} m)');
    }
    b.write(' (Sent via Raksha)');
    return b.toString();
  }

  static String cleanNumber(String raw) =>
      raw.replaceAll(RegExp(r'[^0-9+]'), '');

  /// Texts everyone straight from the phone. Returns how many contacts were
  /// handed to the SIM; 0 means it could not be done silently.
  static Future<int> sendSmsSilently(List<String> numbers, String message) {
    final clean = numbers.map(cleanNumber).where((n) => n.isNotEmpty).toList();
    return SilentSms.send(clean, message);
  }

  /// Opens the SMS app with everyone as recipients and the text ready.
  static Uri smsComposerUri(List<String> numbers, String message) {
    final to = numbers.map(cleanNumber).where((n) => n.isNotEmpty).join(',');
    return Uri.parse('sms:$to?body=${Uri.encodeComponent(message)}');
  }

  /// Opens a WhatsApp chat with the text ready (the user taps send).
  static Uri whatsappUri(String number, String message) {
    var digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 10) digits = '91$digits';
    return Uri.parse(
        'https://wa.me/$digits?text=${Uri.encodeComponent(message)}');
  }
}
