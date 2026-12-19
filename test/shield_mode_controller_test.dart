import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:raksha/models/shield_recording.dart';
import 'package:raksha/services/shield_capture_interfaces.dart';
import 'package:raksha/services/shield_mode_controller.dart';
import 'package:raksha/services/shield_recordings_store.dart';

void main() {
  late Directory tempDirectory;
  late FakeAudioCapture audio;
  late FakeLocationTracking location;
  late List<(bool, bool)> backgroundUpdates;
  late ShieldModeController controller;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('shield_controller');
    audio = FakeAudioCapture();
    location = FakeLocationTracking();
    backgroundUpdates = [];
    controller = ShieldModeController(
      audioCapture: audio,
      locationTracker: location,
      recordingsStore:
          ShieldRecordingsStore(baseDirectory: () async => tempDirectory),
      backgroundUpdater: ({
        required bool audioEnabled,
        required bool locationEnabled,
      }) async {
        backgroundUpdates.add((audioEnabled, locationEnabled));
      },
    );
  });

  tearDown(() async {
    controller.dispose();
    await tempDirectory.delete(recursive: true);
  });

  test('video stops audio and audio stays off after video session', () async {
    await controller.applyPreferences(
      active: true,
      audio: true,
      video: false,
      location: true,
    );
    expect(audio.isRecording, isTrue);
    expect(location.isTracking, isTrue);

    await controller.applyPreferences(
      active: true,
      audio: true,
      video: true,
      location: true,
    );

    expect(controller.audioEnabled, isFalse);
    expect(controller.videoEnabled, isTrue);
    expect(audio.isRecording, isFalse);
    expect(audio.startCount, 1);
    expect(location.isTracking, isTrue);

    await controller.finishVideoSession();

    expect(controller.videoEnabled, isFalse);
    expect(controller.audioEnabled, isFalse);
    expect(audio.isRecording, isFalse);
    expect(audio.startCount, 1);
    expect(controller.shieldActive, isTrue);
    expect(backgroundUpdates.last, (false, true));
  });

  test('reports permission failures instead of claiming active capture',
      () async {
    audio.permissionGranted = false;

    await controller.applyPreferences(
      active: true,
      audio: true,
      video: false,
      location: false,
    );

    expect(controller.shieldActive, isFalse);
    expect(controller.audioEnabled, isFalse);
    expect(audio.isRecording, isFalse);
    expect(controller.lastError, contains('Microphone permission denied'));
  });
}

class FakeAudioCapture implements ShieldAudioCapture {
  bool permissionGranted = true;
  @override
  bool isRecording = false;
  int startCount = 0;

  @override
  Future<void> requestPermission() async {
    if (!permissionGranted) throw StateError('Microphone permission denied');
  }

  @override
  Future<String> start() async {
    startCount++;
    isRecording = true;
    return 'local-audio.m4a';
  }

  @override
  Future<ShieldRecording?> stop() async {
    isRecording = false;
    return null;
  }
}

class FakeLocationTracking implements ShieldLocationTracking {
  @override
  bool isTracking = false;

  @override
  Position? latestPosition;

  @override
  Future<void> ensurePermission() async {}

  @override
  Future<void> start({
    required void Function(Position) onPosition,
    required void Function(Object, StackTrace) onError,
  }) async {
    isTracking = true;
  }

  @override
  Future<void> stop() async {
    isTracking = false;
    latestPosition = null;
  }
}
