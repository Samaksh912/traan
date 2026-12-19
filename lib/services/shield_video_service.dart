import 'dart:io';

import 'package:camera/camera.dart';

import '../models/shield_recording.dart';
import 'shield_recordings_store.dart';

class ShieldVideoService {
  final Future<List<CameraDescription>> Function() _cameraProvider;
  final ShieldRecordingsStore _store;

  List<CameraDescription>? _cameras;
  CameraDescription? _selectedCamera;
  CameraController? _controller;
  String? _pendingPath;

  ShieldVideoService({
    Future<List<CameraDescription>> Function()? cameraProvider,
    ShieldRecordingsStore? store,
  })  : _cameraProvider = cameraProvider ?? availableCameras,
        _store = store ?? ShieldRecordingsStore();

  CameraController? get controller => _controller;
  bool get isRecording => _pendingPath != null;

  Future<CameraController> initialize() async {
    final existing = _controller;
    if (existing != null && existing.value.isInitialized) return existing;

    final cameras = _cameras ??= await _cameraProvider();
    if (cameras.isEmpty) {
      throw StateError('No camera is available on this device.');
    }

    final selected = _selectedCamera ??
        cameras.firstWhere(
          (camera) => camera.lensDirection == CameraLensDirection.back,
          orElse: () => cameras.first,
        );
    _selectedCamera = selected;

    final next = CameraController(
      selected,
      ResolutionPreset.medium,
      enableAudio: false,
    );
    try {
      await next.initialize();
      _controller = next;
      return next;
    } catch (_) {
      await next.dispose();
      rethrow;
    }
  }

  Future<String> startRecording() async {
    final activePath = _pendingPath;
    if (activePath != null) return activePath;

    final camera = await initialize();
    final file = await _store.createFile(ShieldRecordingType.video, 'mp4');
    try {
      await camera.startVideoRecording();
      _pendingPath = file.path;
      return file.path;
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  Future<ShieldRecording?> stopRecording() async {
    final targetPath = _pendingPath;
    if (targetPath == null) return null;

    final camera = _controller;
    if (camera == null || !camera.value.isRecordingVideo) {
      _pendingPath = null;
      throw StateError('The video recording is no longer active.');
    }

    XFile capture;
    try {
      capture = await camera.stopVideoRecording();
    } catch (_) {
      _pendingPath = null;
      rethrow;
    }
    _pendingPath = null;

    final source = File(capture.path);
    final target = File(targetPath);
    try {
      if (!await source.exists() || await source.length() == 0) {
        throw StateError('The video recording was empty or unavailable.');
      }
      await source.copy(target.path);
      await source.delete();
      final stat = await target.stat();
      return ShieldRecording(
        path: target.path,
        type: ShieldRecordingType.video,
        createdAt: stat.modified,
      );
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }

  Future<CameraController> switchCamera() async {
    if (isRecording) {
      throw StateError('Stop video recording before switching cameras.');
    }
    final cameras = _cameras ??= await _cameraProvider();
    if (cameras.length < 2) {
      throw StateError('A second camera is not available.');
    }
    final current = _selectedCamera ?? cameras.first;
    final next = cameras.firstWhere(
      (camera) => camera.lensDirection != current.lensDirection,
      orElse: () => cameras.firstWhere(
        (camera) => camera.name != current.name,
        orElse: () => current,
      ),
    );
    await disposeCamera();
    _selectedCamera = next;
    return initialize();
  }

  Future<void> disposeCamera() async {
    final current = _controller;
    try {
      if (isRecording) await stopRecording();
    } finally {
      _controller = null;
      await current?.dispose();
    }
  }
}
