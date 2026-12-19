import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../models/shield_recording.dart';
import '../services/shield_video_service.dart';

class ShieldVideoPage extends StatefulWidget {
  final ShieldVideoService service;

  const ShieldVideoPage({super.key, required this.service});

  @override
  State<ShieldVideoPage> createState() => _ShieldVideoPageState();
}

class _ShieldVideoPageState extends State<ShieldVideoPage>
    with WidgetsBindingObserver {
  bool _busy = false;
  bool _recording = false;
  bool _closing = false;
  String? _error;
  ShieldRecording? _lastRecording;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_startRecording());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(widget.service.disposeCamera());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgrounded = true;
      unawaited(_stopForBackground());
    } else if (state == AppLifecycleState.resumed) {
      _backgrounded = false;
    }
  }

  bool _backgrounded = false;

  Future<void> _startRecording() async {
    if (_busy || _recording || _closing) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.startRecording();
      if (_backgrounded) {
        await widget.service.stopRecording();
        await widget.service.disposeCamera();
        if (mounted) {
          setState(() {
            _error =
                'Video recording stopped because Raksha left the foreground.';
            _busy = false;
            _recording = false;
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _recording = true;
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not start video recording: $error';
        _busy = false;
        _recording = false;
      });
    }
  }

  Future<void> _stopRecording({bool disposeCamera = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final recording = await widget.service.stopRecording();
      if (disposeCamera) await widget.service.disposeCamera();
      if (!mounted) return;
      setState(() {
        _lastRecording = recording ?? _lastRecording;
        _recording = false;
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not finalize video recording: $error';
        _recording = false;
        _busy = false;
      });
    }
  }

  Future<void> _stopForBackground() async {
    if (_busy) return;
    await _stopRecording(disposeCamera: true);
  }

  Future<void> _switchCamera() async {
    if (_busy || _recording) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.switchCamera();
      if (!mounted) return;
      setState(() => _busy = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not switch camera: $error';
        _busy = false;
      });
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    if (_recording) await _stopRecording(disposeCamera: true);
    await widget.service.disposeCamera();
    if (mounted) Navigator.of(context).pop(_lastRecording);
  }

  @override
  Widget build(BuildContext context) {
    final camera = widget.service.controller;
    return PopScope<ShieldRecording?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('Shield video'),
          leading: IconButton(
            tooltip: 'Stop and close video',
            icon: const Icon(Icons.close),
            onPressed: _busy ? null : _close,
          ),
          actions: [
            IconButton(
              tooltip: 'Switch camera',
              onPressed: _busy || _recording ? null : _switchCamera,
              icon: const Icon(Icons.cameraswitch),
            ),
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (camera?.value.isInitialized == true)
              Center(child: CameraPreview(camera!))
            else
              const Center(
                child:
                    Icon(Icons.videocam_off, color: Colors.white54, size: 64),
              ),
            Positioned(
              top: 16,
              left: 16,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _recording ? Icons.circle : Icons.check_circle_outline,
                        color: _recording ? Colors.red : Colors.white,
                        size: 13,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _recording ? 'RECORDING · NO AUDIO' : 'VIDEO STOPPED',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_busy) const Center(child: CircularProgressIndicator()),
            if (_error != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: 116,
                child: Material(
                  color: Colors.red.shade900,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_lastRecording != null && !_recording)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Video saved on this device.',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy
                          ? null
                          : _recording
                              ? () => _stopRecording()
                              : _startRecording,
                      icon: Icon(
                          _recording ? Icons.stop : Icons.fiber_manual_record),
                      label: Text(
                        _recording
                            ? 'Stop and save video'
                            : 'Start video recording',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            _recording ? Colors.red.shade700 : Colors.blue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
