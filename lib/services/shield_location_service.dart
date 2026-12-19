import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'shield_capture_interfaces.dart';

typedef PositionFetcher = Future<Position> Function();

class ShieldLocationService implements ShieldLocationTracking {
  final Future<bool> Function() _isLocationEnabled;
  final Future<LocationPermission> Function() _checkPermission;
  final Future<LocationPermission> Function() _requestPermission;
  final PositionFetcher _fetchPosition;
  final Duration _interval;
  final bool _requiresAlwaysPermission;

  Timer? _timer;
  bool _polling = false;
  @override
  Position? latestPosition;
  @override
  bool isTracking = false;
  void Function(Position)? _onPosition;
  void Function(Object, StackTrace)? _onError;

  ShieldLocationService({
    Future<bool> Function()? isLocationEnabled,
    Future<LocationPermission> Function()? checkPermission,
    Future<LocationPermission> Function()? requestPermission,
    PositionFetcher? fetchPosition,
    Duration interval = const Duration(seconds: 4),
    bool? requiresAlwaysPermission,
  })  : _isLocationEnabled =
            isLocationEnabled ?? Geolocator.isLocationServiceEnabled,
        _checkPermission = checkPermission ?? Geolocator.checkPermission,
        _requestPermission = requestPermission ?? Geolocator.requestPermission,
        _fetchPosition = fetchPosition ?? _fetchCurrentPosition,
        _interval = interval,
        _requiresAlwaysPermission = requiresAlwaysPermission ??
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Future<void> start({
    required void Function(Position) onPosition,
    required void Function(Object, StackTrace) onError,
  }) async {
    if (isTracking) return;
    await ensurePermission();

    _onPosition = onPosition;
    _onError = onError;
    isTracking = true;
    _timer = Timer.periodic(_interval, (_) => unawaited(_poll()));
    await _poll();
  }

  @override
  Future<void> ensurePermission() async {
    if (!await _isLocationEnabled()) {
      throw StateError('Turn on location services to use Shield Mode.');
    }

    var permission = await _checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.unableToDetermine) {
      permission = await _requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever ||
        permission == LocationPermission.unableToDetermine) {
      throw StateError('Location permission was not granted.');
    }
    if (_requiresAlwaysPermission && permission != LocationPermission.always) {
      throw StateError(
        'Allow location access all the time in Settings for background updates.',
      );
    }
  }

  Future<void> _poll() async {
    if (!isTracking || _polling) return;
    _polling = true;
    try {
      final position = await _fetchPosition();
      latestPosition = position;
      _onPosition?.call(position);
    } catch (error, stackTrace) {
      _onError?.call(error, stackTrace);
    } finally {
      _polling = false;
    }
  }

  @override
  Future<void> stop() async {
    isTracking = false;
    _timer?.cancel();
    _timer = null;
    latestPosition = null;
    _onPosition = null;
    _onError = null;
  }

  static Future<Position> _fetchCurrentPosition() {
    final settings = _locationSettings();
    return Geolocator.getCurrentPosition(locationSettings: settings);
  }

  static LocationSettings _locationSettings() {
    if (kIsWeb) {
      return const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        timeLimit: Duration(seconds: 5),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 4),
        timeLimit: const Duration(seconds: 5),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.otherNavigation,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
        timeLimit: const Duration(seconds: 5),
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
      timeLimit: Duration(seconds: 5),
    );
  }
}
