import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../models/shield_recording.dart';
import 'shield_audio_service.dart';
import 'shield_background_service.dart';
import 'shield_capture_interfaces.dart';
import 'shield_location_service.dart';
import 'shield_recordings_store.dart';
import 'shield_video_service.dart';

typedef ShieldBackgroundUpdater = Future<void> Function({
  required bool audioEnabled,
  required bool locationEnabled,
});

class ShieldModeController extends ChangeNotifier {
  static final ShieldModeController instance = ShieldModeController();

  final ShieldAudioCapture _audioCapture;
  final ShieldLocationTracking _locationTracker;
  final ShieldRecordingsStore _recordingsStore;
  final ShieldBackgroundUpdater _backgroundUpdater;

  bool _shieldActive = false;
  bool _audioEnabled = true;
  bool _videoEnabled = false;
  bool _locationEnabled = true;
  bool _busy = false;
  Position? _latestPosition;
  DateTime? _positionUpdatedAt;
  String? _lastError;
  List<ShieldRecording> _recordings = [];

  factory ShieldModeController({
    ShieldAudioCapture? audioCapture,
    ShieldLocationTracking? locationTracker,
    ShieldRecordingsStore? recordingsStore,
    ShieldBackgroundUpdater? backgroundUpdater,
  }) {
    final store = recordingsStore ?? ShieldRecordingsStore();
    return ShieldModeController._(
      audioCapture ?? ShieldAudioService(store: store),
      locationTracker ?? ShieldLocationService(),
      store,
      backgroundUpdater ?? ShieldBackgroundService.update,
    );
  }

  ShieldModeController._(
    this._audioCapture,
    this._locationTracker,
    this._recordingsStore,
    this._backgroundUpdater,
  );

  bool get shieldActive => _shieldActive;
  bool get audioEnabled => _audioEnabled;
  bool get videoEnabled => _videoEnabled;
  bool get locationEnabled => _locationEnabled;
  bool get isBusy => _busy;
  bool get isAudioRecording => _audioCapture.isRecording;
  bool get isLocationTracking => _locationTracker.isTracking;
  Position? get latestPosition => _latestPosition;
  DateTime? get positionUpdatedAt => _positionUpdatedAt;
  String? get lastError => _lastError;
  List<ShieldRecording> get recordings => List.unmodifiable(_recordings);
  ShieldRecordingsStore get recordingsStore => _recordingsStore;

  ShieldVideoService createVideoService() =>
      ShieldVideoService(store: _recordingsStore);

  void clearError() {
    _lastError = null;
    notifyListeners();
  }

  Future<void> applyPreferences({
    required bool active,
    required bool audio,
    required bool video,
    required bool location,
  }) async {
    if (_busy) throw StateError('Shield settings are already being applied.');
    _busy = true;
    _lastError = null;
    _audioEnabled = audio && !video;
    _videoEnabled = video;
    _locationEnabled = location;
    notifyListeners();

    final errors = <String>[];
    final wantsAudio = active && _audioEnabled;
    final wantsLocation = active && location;

    if (!wantsAudio && _audioCapture.isRecording) {
      try {
        await _audioCapture.stop();
      } catch (error) {
        errors.add('Could not stop audio recording: $error');
      }
    }
    if (!wantsLocation && _locationTracker.isTracking) {
      try {
        await _locationTracker.stop();
      } catch (error) {
        errors.add('Could not stop location updates: $error');
      }
    }

    var audioReady = wantsAudio && _audioCapture.isRecording;
    var locationReady = wantsLocation && _locationTracker.isTracking;
    if (wantsAudio && !audioReady) {
      try {
        await _audioCapture.requestPermission();
        audioReady = true;
      } catch (error) {
        _audioEnabled = false;
        errors.add('Audio recording could not start: $error');
      }
    }
    if (wantsLocation && !locationReady) {
      try {
        await _locationTracker.ensurePermission();
        locationReady = true;
      } catch (error) {
        _locationEnabled = false;
        errors.add('Live location could not start: $error');
      }
    }

    try {
      await _backgroundUpdater(
        audioEnabled: audioReady,
        locationEnabled: locationReady,
      );
    } catch (error) {
      errors.add('Background protection could not start: $error');
      audioReady = false;
      locationReady = false;
      _audioEnabled = false;
      _locationEnabled = false;
      if (_audioCapture.isRecording) {
        try {
          await _audioCapture.stop();
        } catch (stopError) {
          errors.add('Could not stop audio recording: $stopError');
        }
      }
      if (_locationTracker.isTracking) {
        try {
          await _locationTracker.stop();
        } catch (stopError) {
          errors.add('Could not stop location updates: $stopError');
        }
      }
    }

    if (audioReady && !_audioCapture.isRecording) {
      try {
        await _audioCapture.start();
      } catch (error) {
        _audioEnabled = false;
        errors.add('Audio recording could not start: $error');
      }
    }
    if (locationReady && !_locationTracker.isTracking) {
      try {
        await _locationTracker.start(
          onPosition: _rememberPosition,
          onError: _reportLocationError,
        );
      } catch (error) {
        _locationEnabled = false;
        errors.add('Live location could not start: $error');
      }
    }

    try {
      await _backgroundUpdater(
        audioEnabled: _audioCapture.isRecording,
        locationEnabled: _locationTracker.isTracking,
      );
    } catch (error) {
      errors.add('Background protection could not be updated: $error');
    }

    if (!active ||
        (!_audioCapture.isRecording &&
            !_locationTracker.isTracking &&
            !_videoEnabled)) {
      _shieldActive = false;
      if (active && errors.isEmpty) {
        errors.add('Select at least one Shield feature to activate.');
      }
    } else {
      _shieldActive = true;
    }

    if (!_locationTracker.isTracking) {
      _latestPosition = null;
      _positionUpdatedAt = null;
    }
    if (errors.isNotEmpty) _lastError = errors.join('\n');
    await refreshRecordings(notify: false);
    _busy = false;
    notifyListeners();
  }

  Future<void> finishVideoSession() async {
    await applyPreferences(
      active: _shieldActive,
      audio: false,
      video: false,
      location: _locationEnabled,
    );
  }

  Future<void> refreshRecordings({bool notify = true}) async {
    try {
      _recordings = await _recordingsStore.list();
    } catch (error) {
      _lastError = _appendError(
        _lastError,
        'Could not load local recordings: $error',
      );
    }
    if (notify) notifyListeners();
  }

  Future<void> deleteRecording(ShieldRecording recording) async {
    await _recordingsStore.delete(recording);
    await refreshRecordings();
  }

  void _rememberPosition(Position position) {
    _latestPosition = position;
    _positionUpdatedAt = DateTime.now();
    if (_lastError?.startsWith('Location update failed:') == true) {
      _lastError = null;
    }
    notifyListeners();
  }

  void _reportLocationError(Object error, StackTrace _) {
    _lastError = 'Location update failed: $error';
    notifyListeners();
  }

  String _appendError(String? current, String next) =>
      current == null ? next : '$current\n$next';
}
