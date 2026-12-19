// fork: the background receiver (ReceiverService on Android).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:localsend_isolates/model/session_status.dart';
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

/// What the receive session does, as far as the receiver service cares.
enum ReceivePhase {
  /// No session, or one that has ended.
  idle,

  /// A request waits for the user's decision.
  waiting,

  /// Accepted files are arriving.
  receiving
  ;

  static ReceivePhase of(SessionStatus? status) => switch (status) {
    SessionStatus.waiting => ReceivePhase.waiting,
    SessionStatus.sending => ReceivePhase.receiving,
    _ => ReceivePhase.idle,
  };
}

ReceivePhase _lastPhase = ReceivePhase.idle;

/// Reports the receive session to the receiver service whenever its phase changes. The service drops the
/// request notification once the request is no longer waiting (accepted, declined, or cancelled by the
/// sender) and keeps the CPU awake while files arrive.
void reportReceivePhaseAndroid(SessionStatus? status) {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  final phase = ReceivePhase.of(status);
  if (phase == _lastPhase) {
    return;
  }
  _lastPhase = phase;
  unawaited(
    _channel.invokeMethod('sessionPhase', {'phase': phase.name}).catchError((Object e) {
      _logger.warning('Could not report the receive phase', e);
      return null;
    }),
  );
}
