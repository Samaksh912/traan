import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Sends a text straight from the phone's SIM, with no SMS app in between and
/// no internet needed. Android only, and it needs the small native piece in
/// MainActivity.kt. If that piece is missing (or the user refuses the SMS
/// permission) every call just returns false / 0 and the caller falls back to
/// opening the SMS app with the message ready.
class SilentSms {
  static const MethodChannel _channel = MethodChannel('raksha/sms');

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Asks for the SEND_SMS permission if needed. True when texting is allowed.
  static Future<bool> ensurePermission() async {
    if (!_supported) return false;
    try {
      return (await _channel.invokeMethod<bool>('requestPermission')) == true;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('SilentSms.ensurePermission error: $e');
      return false;
    }
  }

  /// Texts [message] to every number. Returns how many were handed to the SIM.
  static Future<int> send(List<String> numbers, String message) async {
    if (!_supported || numbers.isEmpty) return 0;
    try {
      if (!await ensurePermission()) return 0;
      final sent = await _channel
          .invokeMethod<int>('send', {'numbers': numbers, 'message': message});
      return sent ?? 0;
    } on MissingPluginException {
      return 0;
    } catch (e) {
      debugPrint('SilentSms.send error: $e');
      return 0;
    }
  }
}
