import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/shield_recording.dart';
import '../services/shield_recordings_store.dart';

class ShieldRecordingsPage extends StatefulWidget {
  final ShieldRecordingsStore store;
  final Future<void> Function()? onChanged;

  const ShieldRecordingsPage({
    super.key,
    required this.store,
    this.onChanged,
  });

  @override
  State<ShieldRecordingsPage> createState() => _ShieldRecordingsPageState();
}

class _ShieldRecordingsPageState extends State<ShieldRecordingsPage> {
  List<ShieldRecording> _recordings = [];
  bool _loading = true;
  String? _error;
  String? _deletingPath;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final recordings = await widget.store.list();
      if (!mounted) return;
      setState(() {
        _recordings = recordings;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load local recordings: $error';
        _loading = false;
      });
    }
  }

  Future<void> _open(ShieldRecording recording) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ShieldRecordingPlayerPage(recording: recording),
      ),
    );
    await _load();
  }

  Future<void> _delete(ShieldRecording recording) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete recording?'),
        content:
            const Text('This permanently deletes the file from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _deletingPath = recording.path;
      _error = null;
    });
    try {
      await widget.store.delete(recording);
      await widget.onChanged?.call();
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not delete the recording: $error';
        _deletingPath = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Shield recordings')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _recordings.isEmpty
              ? Center(
                  child: Text(
                    _error ?? 'No recordings saved on this device.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const Text(
                      'Saved only on this device',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        style: TextStyle(color: Colors.red.shade700),
                      ),
                    ],
                    const SizedBox(height: 12),
                    for (final recording in _recordings)
                      Card(
                        child: ListTile(
                          leading: Icon(
                            recording.type == ShieldRecordingType.audio
                                ? Icons.mic
                                : Icons.videocam,
                          ),
                          title: Text(
                            recording.type == ShieldRecordingType.audio
                                ? 'Audio recording'
                                : 'Video recording',
                          ),
                          subtitle: Text(
                            '${recording.createdAt.toLocal()}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _open(recording),
                          trailing: _deletingPath == recording.path
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : IconButton(
                                  tooltip: 'Delete recording',
                                  onPressed: () => _delete(recording),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                        ),
                      ),
                  ],
                ),
    );
  }
}

class ShieldRecordingPlayerPage extends StatefulWidget {
  final ShieldRecording recording;

  const ShieldRecordingPlayerPage({super.key, required this.recording});

  @override
  State<ShieldRecordingPlayerPage> createState() =>
      _ShieldRecordingPlayerPageState();
}

class _ShieldRecordingPlayerPageState extends State<ShieldRecordingPlayerPage> {
  late final AudioPlayer _audioPlayer;
  StreamSubscription<PlayerState>? _audioStateSubscription;
  VideoPlayerController? _videoController;
  bool _audioPlaying = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _audioPlayer = AudioPlayer();
    if (widget.recording.type == ShieldRecordingType.audio) {
      _audioStateSubscription =
          _audioPlayer.onPlayerStateChanged.listen((state) {
        if (mounted) {
          setState(() => _audioPlaying = state == PlayerState.playing);
        }
      });
    } else {
      _initializeVideo();
    }
  }

  Future<void> _initializeVideo() async {
    final controller = VideoPlayerController.file(File(widget.recording.path));
    _videoController = controller;
    try {
      await controller.initialize();
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not play this video: $error');
    }
  }

  Future<void> _toggleAudio() async {
    try {
      if (_audioPlaying) {
        await _audioPlayer.pause();
      } else {
        await _audioPlayer.play(DeviceFileSource(widget.recording.path));
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not play this audio: $error');
    }
  }

  Future<void> _toggleVideo() async {
    final controller = _videoController;
    if (controller == null) return;
    try {
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        await controller.play();
      }
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not play this video: $error');
    }
  }

  @override
  void dispose() {
    unawaited(_audioStateSubscription?.cancel());
    unawaited(_audioPlayer.dispose());
    unawaited(_videoController?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isAudio = widget.recording.type == ShieldRecordingType.audio;
    final video = _videoController;
    return Scaffold(
      appBar: AppBar(
        title: Text(isAudio ? 'Audio recording' : 'Video recording'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isAudio && video?.value.isInitialized == true)
                AspectRatio(
                  aspectRatio: video!.value.aspectRatio,
                  child: VideoPlayer(video),
                )
              else
                Icon(
                  isAudio ? Icons.graphic_eq : Icons.videocam,
                  size: 72,
                  color: Theme.of(context).colorScheme.primary,
                ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.red.shade700),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: isAudio
                    ? _toggleAudio
                    : video?.value.isInitialized == true
                        ? _toggleVideo
                        : null,
                icon: Icon(
                  isAudio
                      ? (_audioPlaying ? Icons.pause : Icons.play_arrow)
                      : video?.value.isPlaying == true
                          ? Icons.pause
                          : Icons.play_arrow,
                ),
                label: Text(
                  isAudio
                      ? (_audioPlaying ? 'Pause' : 'Play')
                      : video?.value.isInitialized == true
                          ? (video!.value.isPlaying ? 'Pause' : 'Play')
                          : 'Loading video…',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
