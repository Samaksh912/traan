import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raksha/models/shield_recording.dart';
import 'package:raksha/services/shield_audio_service.dart';
import 'package:raksha/services/shield_recordings_store.dart';

void main() {
  late Directory tempDirectory;
  late FakeAudioCaptureDriver driver;
  late ShieldRecordingsStore store;
  late ShieldAudioService service;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('shield_audio_test');
    driver = FakeAudioCaptureDriver();
    store = ShieldRecordingsStore(baseDirectory: () async => tempDirectory);
    service = ShieldAudioService(driver: driver, store: store);
  });

  tearDown(() async {
    await tempDirectory.delete(recursive: true);
  });

  test('starts a local recording and lists it after finalizing', () async {
    final path = await service.start();

    expect(service.isRecording, isTrue);
    expect(path, contains('ShieldRecordings'));
    expect(driver.startedPath, path);

    final recording = await service.stop();

    expect(recording, isNotNull);
    expect(recording!.type, ShieldRecordingType.audio);
    expect(File(recording.path).existsSync(), isTrue);
    expect((await store.list()).single.path, recording.path);
    expect(service.isRecording, isFalse);
  });

  test('does not start without microphone permission', () async {
    driver.permissionGranted = false;

    await expectLater(service.start(), throwsA(isA<StateError>()));

    expect(driver.startedPath, isNull);
    expect(service.isRecording, isFalse);
    expect(await store.list(), isEmpty);
  });

  test('does not return an empty recording as a successful capture', () async {
    await service.start();
    driver.writeFileOnStop = false;

    await expectLater(service.stop(), throwsA(isA<StateError>()));

    expect(service.isRecording, isFalse);
  });
}

class FakeAudioCaptureDriver implements AudioCaptureDriver {
  bool permissionGranted = true;
  bool writeFileOnStop = true;
  String? startedPath;

  @override
  Future<void> dispose() async {}

  @override
  Future<bool> hasPermission() async => permissionGranted;

  @override
  Future<void> start(String path) async {
    startedPath = path;
  }

  @override
  Future<String?> stop() async {
    final path = startedPath;
    if (path == null) return null;
    if (writeFileOnStop) await File(path).writeAsBytes([1, 2, 3]);
    return path;
  }
}
