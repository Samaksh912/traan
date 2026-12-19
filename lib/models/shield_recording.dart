enum ShieldRecordingType { audio, video }

class ShieldRecording {
  final String path;
  final ShieldRecordingType type;
  final DateTime createdAt;

  const ShieldRecording({
    required this.path,
    required this.type,
    required this.createdAt,
  });

  String get filename => path.split(RegExp(r'[/\\]')).last;
}
