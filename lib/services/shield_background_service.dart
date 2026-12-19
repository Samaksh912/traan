import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ShieldBackgroundService {
  static const _channel = MethodChannel('com.example.raksha/shield_service');

  static Future<void> update({
    required bool audioEnabled,
    required bool locationEnabled,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!audioEnabled && !locationEnabled) {
      await _channel.invokeMethod<void>('stop');
      return;
    }
    await _channel.invokeMethod<void>('update', {
      'audioEnabled': audioEnabled,
      'locationEnabled': locationEnabled,
    });
  }
}
