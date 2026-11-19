import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'silent_sms.dart';

/// Why a location could not be found (shown to the user instead of a silent
/// "could not be detected").
enum LocationIssue { none, servicesOff, denied, deniedForever, noFix }

/// Everything the SOS action needs besides the screen itself:
/// where the user is, what the message says, and how it gets sent.
class SosService {
  static bool _prepared = false;
  static StreamSubscription<Position>? _sub;
  static Position? _cached;

  /// Set by [currentLocation]; read it when the result is null.
  static LocationIssue lastIssue = LocationIssue.none;

  // ─── Setup ────────────────────────────────────────────────────────────────

  /// Ask for location and SMS permission once, at a calm moment, so no
  /// permission dialog appears in the middle of an emergency. Also starts
  /// keeping a warm GPS fix so SOS never has to wait for one.
  static Future<void> prepare() async {
    if (!_prepared) {
      _prepared = true;
      try {
        if (!kIsWeb) await _permission();
      } catch (e) {
        debugPrint('SosService.prepare location error: $e');
      }
      await SilentSms.ensurePermission();
    }
    await startTracking();
  }

  static Future<LocationPermission> _permission() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    return perm;
  }

  /// Keeps the newest GPS position in memory while the app is open. This is
  /// what makes SOS instant: the fix is already there when the button is hit.
  static Future<void> startTracking() async {
    if (kIsWeb || _sub != null) return;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      _remember(await _lastKnown());
      _sub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 10,
        ),
      ).listen(
        _remember,
        onError: (Object e) {
          debugPrint('SOS: position stream error: $e');
          _sub = null;
        },
        onDone: () => _sub = null,
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('SOS: could not start tracking: $e');
      _sub = null;
    }
  }

  static Future<void> stopTracking() async {
    final s = _sub;
    _sub = null;
    await s?.cancel();
  }

  static void _remember(Position? p) {
    if (p == null) return;
    final c = _cached;
    if (c == null || _newer(p, c)) _cached = p;
  }

  static bool _newer(Position a, Position b) =>
      a.timestamp.isAfter(b.timestamp);

  // ─── Location ─────────────────────────────────────────────────────────────

  /// Where the user is right now. Works without internet (GPS / towers).
  ///
  /// 1. A warm fix from the background stream, if it is fresh.
  /// 2. A quick network/medium-accuracy fix (1-2 s, works indoors).
  /// 3. A GPS-grade fix through Android's plain LocationManager, which still
  ///    works on phones where Google's fused provider returns nothing.
  /// 4. The newest position the phone remembers.
  static Future<Position?> currentLocation() async {
    lastIssue = LocationIssue.none;
    try {
      if (!kIsWeb && !await Geolocator.isLocationServiceEnabled()) {
        debugPrint('SOS: location services are switched off');
        lastIssue = LocationIssue.servicesOff;
        return _best();
      }
      final perm = await _permission();
      if (perm == LocationPermission.deniedForever) {
        lastIssue = LocationIssue.deniedForever;
        return _best();
      }
      if (perm == LocationPermission.denied) {
        lastIssue = LocationIssue.denied;
        return _best();
      }
    } catch (e) {
      debugPrint('SOS: location check failed: $e');
      return _best();
    }

    final warm = _cached;
    if (warm != null && _ageOf(warm) <= const Duration(seconds: 30)) {
      return warm;
    }

    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final attempts = <LocationSettings>[
      const LocationSettings(
          accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 8)),
      if (isAndroid)
        AndroidSettings(
            accuracy: LocationAccuracy.high,
            forceLocationManager: true,
            timeLimit: const Duration(seconds: 10))
      else
        const LocationSettings(
            accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)),
    ];

    for (final attempt in attempts) {
      try {
        final p =
            await Geolocator.getCurrentPosition(locationSettings: attempt);
        _remember(p);
        return p;
      } catch (e) {
        debugPrint('SOS: location attempt failed: $e');
        // the background stream may have found something meanwhile
        final c = _cached;
        if (c != null && _ageOf(c) <= const Duration(minutes: 2)) return c;
      }
    }

    final best = await _best();
    if (best == null) lastIssue = LocationIssue.noFix;
    return best;
  }

  /// Waits a little for [pending], then falls back to the best known position.
  static Future<Position?> resolve(Future<Position?> pending,
      {Duration maxWait = const Duration(seconds: 3)}) async {
    try {
      final p = await pending.timeout(maxWait);
      if (p != null) return p;
    } catch (_) {}
    return _best();
  }

  /// Newest of the in-memory fix and the phone's last known position.
  static Future<Position?> _best() async {
    final last = await _lastKnown();
    final c = _cached;
    if (c == null) return last;
    if (last == null) return c;
    return _newer(last, c) ? last : c;
  }

  static Future<Position?> _lastKnown() async {
    try {
      if (kIsWeb) return null;
      return await Geolocator.getLastKnownPosition();
    } catch (_) {
      return null;
    }
  }

  static Duration _ageOf(Position p) {
    final d = DateTime.now().difference(p.timestamp);
    return d.isNegative ? Duration.zero : d;
  }

  static Duration? _age(Position p) {
    if (p.timestamp.year < 2000) return null; // some providers give no time
    return _ageOf(p);
  }

  static String _ago(Duration d) {
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 48) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }

  /// Human-readable reason for the user when no location was found.
  static String issueText(LocationIssue i) {
    switch (i) {
      case LocationIssue.servicesOff:
        return 'Location is switched off on this phone.';
      case LocationIssue.denied:
      case LocationIssue.deniedForever:
        return 'Raksha does not have location permission.';
      case LocationIssue.noFix:
        return 'No GPS signal right now.';
      case LocationIssue.none:
        return 'Location unavailable.';
    }
  }

  /// Opens the screen where the user can fix the problem.
  static Future<void> openFix(LocationIssue i) async {
    if (i == LocationIssue.servicesOff) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }

  // ─── Messages ─────────────────────────────────────────────────────────────

  static String _link(Position p) =>
      'https://maps.google.com/?q=${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';

  static String _body(Position p) {
    final age = _age(p);
    final b = StringBuffer();
    if (age != null && age.inMinutes >= 2) {
      // an old position from before the SOS: say so, do not call it "current"
      b.write('My last known location (${_ago(age)}): ${_link(p)}');
    } else {
      b.write('My current location: ${_link(p)}');
    }
    if (p.accuracy > 150) {
      b.write(' (accurate to about ${p.accuracy.round()} m)');
    }
    return b.toString();
  }

  /// SMS text: the current location as a map link. Plain ASCII on purpose,
  /// so it stays a single SMS and goes out without internet.
  static String message(Position? p) {
    if (p == null) {
      return 'SOS! I need help. My location could not be detected, please call me. (Sent via Raksha)';
    }
    return 'SOS! I need help. ${_body(p)} (Sent via Raksha)';
  }

  /// WhatsApp text. WhatsApp cannot be told to start a live-location share
  /// from outside the app, so this carries the current-location link and the
  /// user adds the live share in the chat (+ > Location > Share live location).
  static String whatsappMessage(Position? p) {
    if (p == null) {
      return 'SOS! I need help. My location could not be detected, please call me. (Sent via Raksha)';
    }
    return 'SOS! I need help. ${_body(p)}\n(Sent via Raksha)';
  }

  // ─── Sending ──────────────────────────────────────────────────────────────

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
