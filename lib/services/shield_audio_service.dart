import 'dart:io';

import 'package:record/record.dart';

import '../models/shield_recording.dart';
import 'shield_capture_interfaces.dart';
import 'shield_recordings_store.dart';

abstract interface class AudioCaptureDriver {
  Future<bool> hasPermission();
  Future<void> start(String path);
  Future<String?> stop();
  Future<void> dispose();
}

class RecordAudioCaptureDriver implements AudioCaptureDriver {
  final AudioRecorder _recorder;

  RecordAudioCaptureDriver({AudioRecorder? recorder})
      : _recorder = recorder ?? AudioRecorder();

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<void> start(String path) => _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );

  @override
  Future<String?> stop() => _recorder.stop();

  @override
  Future<void> dispose() => _recorder.dispose();
}

class ShieldAudioService implements ShieldAudioCapture {
  final AudioCaptureDriver _driver;
  final ShieldRecordingsStore _store;
  String? _activePath;

  ShieldAudioService({
    AudioCaptureDriver? driver,
    ShieldRecordingsStore? store,
  })  : _driver = driver ?? RecordAudioCaptureDriver(),
        _store = store ?? ShieldRecordingsStore();

  @override
  bool get isRecording => _activePath != null;

  @override
  Future<void> requestPermission() async {
    if (!await _driver.hasPermission()) {
      throw StateError('Microphone permission was not granted.');
    }
  }

  @override
  Future<String> start() async {
    final activePath = _activePath;
    if (activePath != null) return activePath;
    await requestPermission();

    final file = await _store.createFile(ShieldRecordingType.audio, 'm4a');
    try {
      await _driver.start(file.path);
      _activePath = file.path;
      return file.path;
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  @override
  Future<ShieldRecording?> stop() async {
    if (_activePath == null) return null;
    final path = await _driver.stop();
    _activePath = null;
    if (path == null) {
      throw StateError('The audio recording could not be finalized.');
    }
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) {
      throw StateError('The audio recording was empty or unavailable.');
    }
    final stat = await file.stat();
    return ShieldRecording(
      path: file.path,
      type: ShieldRecordingType.audio,
      createdAt: stat.modified,
    );
  }

  Future<void> dispose() => _driver.dispose();
}
