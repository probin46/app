import 'package:flutter/services.dart';

class AppIconService {
  static const MethodChannel _channel = MethodChannel('com.lumachat.app/icon');

  static Future<bool> setAppIcon(String icon) async {
    try {
      return await _channel.invokeMethod<bool>('setAppIcon', {'icon': icon}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
