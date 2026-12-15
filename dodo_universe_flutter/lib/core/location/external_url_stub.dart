import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _channel =
    MethodChannel('com.dodouniverse.app/external_url');

Future<bool> openExternalUrlImpl(String url) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    final launched =
        await _channel.invokeMethod<bool>('openUrl', {'url': url});
    return launched ?? false;
  } catch (_) {
    return false;
  }
}
