// fork: the background receiver (ReceiverService on Android).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

final _logger = Logger('ReceiverChannel');

const _channel = MethodChannel('org.localsend.localsend_app/receiver');

/// Shows a notification for a request that waits for a decision while the app is not in the foreground.
/// Tapping it opens the app on the request.
Future<void> notifyIncomingRequestAndroid({required String title, required String text}) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    return;
  }
  try {
    await _channel.invokeMethod('notifyIncomingRequest', {'title': title, 'text': text});
  } catch (e) {
    _logger.warning('Could not show the incoming request', e);
  }
}
