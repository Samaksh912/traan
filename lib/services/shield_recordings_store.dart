import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/shield_recording.dart';

class ShieldRecordingsStore {
  final Future<Directory> Function() _baseDirectory;

  ShieldRecordingsStore({
    Future<Directory> Function()? baseDirectory,
  }) : _baseDirectory = baseDirectory ?? getApplicationSupportDirectory;

  Future<Directory> get directory async {
    final base = await _baseDirectory();
    final directory = Directory(
      '${base.path}${Platform.pathSeparator}ShieldRecordings',
    );
    await directory.create(recursive: true);
    return directory;
  }

  Future<File> createFile(ShieldRecordingType type, String extension) async {
    final dir = await directory;
    final prefix = type == ShieldRecordingType.audio ? 'audio' : 'video';
    final name =
        'shield_${prefix}_${DateTime.now().microsecondsSinceEpoch}.$extension';
    return File('${dir.path}${Platform.pathSeparator}$name');
  }

  Future<List<ShieldRecording>> list() async {
    final dir = await directory;
    final recordings = <ShieldRecording>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      final type = name.startsWith('shield_audio_')
          ? ShieldRecordingType.audio
          : name.startsWith('shield_video_')
              ? ShieldRecordingType.video
              : null;
      if (type == null) continue;
      final stat = await entity.stat();
      if (stat.size == 0) continue;
      recordings.add(ShieldRecording(
        path: entity.path,
        type: type,
        createdAt: stat.modified,
      ));
    }
    recordings.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return recordings;
  }

  Future<void> delete(ShieldRecording recording) async {
    final dir = await directory;
    final file = File(recording.path);
    if (file.parent.path != dir.path || !await file.exists()) {
      throw FileSystemException(
          'Recording is not in Shield storage', recording.path);
    }
    await file.delete();
  }
}
