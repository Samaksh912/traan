import 'package:geolocator/geolocator.dart';

import '../models/shield_recording.dart';

abstract interface class ShieldAudioCapture {
  bool get isRecording;

  Future<void> requestPermission();
  Future<String> start();
  Future<ShieldRecording?> stop();
}

abstract interface class ShieldLocationTracking {
  bool get isTracking;
  Position? get latestPosition;

  Future<void> ensurePermission();
  Future<void> start({
    required void Function(Position) onPosition,
    required void Function(Object, StackTrace) onError,
  });
  Future<void> stop();
}
