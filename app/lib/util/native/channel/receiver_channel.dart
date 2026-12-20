// fork: the background receiver (ReceiverService on Android).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:localsend_app/model/state/server/receive_session_state.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:logging/logging.dart';

final _logger = Logger('ReceiverChannel');

const _channel = MethodChannel('org.localsend.localsend_app/receiver');
const _localsendChannel = MethodChannel('org.localsend.localsend_app/localsend');

/// Shows a notification for a request that waits for a decision while the app is not in the foreground.
/// Tapping it opens the app on the request. [message] is set for a text message, which gets a Copy button.
Future<void> notifyIncomingRequestAndroid({required String title, required String text, String? message}) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    return;
  }
  try {
    await _channel.invokeMethod('notifyIncomingRequest', {'title': title, 'text': text, 'message': message});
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

/// Asks for the notification permission (Android 13+), which the request notifications of the background
/// receiver need. Returns true when granted or not needed. Must not overlap with another permission request.
Future<bool> requestNotificationPermissionAndroid() async {
  try {
    return await _localsendChannel.invokeMethod<bool>('requestNotificationPermission') ?? false;
  } catch (e) {
    _logger.warning('Could not request the notification permission', e);
    return false;
  }
}

/// How many files a session received when [next] is the moment it completed, else null.
/// A text message is not a received file.
int? completedFileCount(ReceiveSessionState? prev, ReceiveSessionState? next) {
  if (next == null || next.status != SessionStatus.finished || next.isMessageRequest) {
    return null;
  }
  if (prev == null || prev.sessionId != next.sessionId || prev.status == SessionStatus.finished) {
    return null;
  }
  return next.files.values.where((f) => f.desiredName != null).length;
}

/// Tells that a transfer is complete (a notification while the app is in the background, if switched on).
Future<void> notifyReceivedAndroid({required String sender, required int count}) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  try {
    await _channel.invokeMethod('notifyReceived', {'title': sender, 'text': count == 1 ? '1 file received' : '$count files received'});
  } catch (e) {
    _logger.warning('Could not show the received files', e);
  }
}

/// The switches of the background receiver; they live in the native code, which the service, the boot
/// receiver and the Quick Settings tile read too.
enum ForkSetting {
  /// Keep receiving while the app is closed (the receiver service).
  background,

  /// Start the receiver service after the phone boots.
  boot,

  /// Hold a wake lock and a multicast lock while the service runs, to stay visible with the screen off.
  keepAwake,

  /// Notify when a transfer is complete.
  notifyReceived,

  /// Accept and Decline buttons on the incoming request notification.
  requestActions,

  /// Show favorite devices first in the send tab.
  favoritesFirst,
}

class ForkSettings {
  final Map<ForkSetting, bool> _values;

  const ForkSettings._(this._values);

  static const defaults = ForkSettings._({
    ForkSetting.background: true,
    ForkSetting.boot: true,
    ForkSetting.keepAwake: false,
    ForkSetting.notifyReceived: true,
    ForkSetting.requestActions: false,
    ForkSetting.favoritesFirst: false,
  });

  /// Reads what the native side sent (keys by name); anything missing keeps its default.
  factory ForkSettings.fromMap(Map<Object?, Object?>? map) {
    return ForkSettings._({
      for (final entry in defaults._values.entries) entry.key: map?[entry.key.name] is bool ? map![entry.key.name]! as bool : entry.value,
    });
  }

  bool operator [](ForkSetting setting) => _values[setting]!;

  ForkSettings withValue(ForkSetting setting, bool value) => ForkSettings._({..._values, setting: value});

  @override
  bool operator ==(Object other) => other is ForkSettings && mapEquals(_values, other._values);

  @override
  int get hashCode => Object.hashAll(_values.entries.map((e) => Object.hash(e.key, e.value)));
}

Future<ForkSettings> loadForkSettingsAndroid() async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return ForkSettings.defaults;
  }
  try {
    return ForkSettings.fromMap(await _channel.invokeMethod<Map<Object?, Object?>>('getSettings'));
  } catch (e) {
    _logger.warning('Could not read the receiver settings', e);
    return ForkSettings.defaults;
  }
}

Future<void> saveForkSettingAndroid(ForkSetting setting, bool value) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  try {
    await _channel.invokeMethod('setSetting', {'key': setting.name, 'value': value});
  } catch (e) {
    _logger.warning('Could not save the receiver setting', e);
  }
}

/// Whether Android lets the app run without battery restrictions (the "unrestricted" state).
Future<bool> isIgnoringBatteryOptimizationsAndroid() async {
  try {
    return await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? false;
  } catch (e) {
    _logger.warning('Could not read the battery optimisation state', e);
    return false;
  }
}

/// Opens the system dialog that exempts the app from battery optimisation.
Future<void> requestIgnoreBatteryOptimizationsAndroid() async {
  try {
    await _channel.invokeMethod('requestIgnoreBatteryOptimizations');
  } catch (e) {
    _logger.warning('Could not open the battery optimisation dialog', e);
  }
}

/// What the user asked for through a launcher shortcut or a notification, which the app does once it is open.
enum LaunchAction {
  openHistory('org.localsend.localsend_app.action.OPEN_HISTORY'),
  sendClipboard('org.localsend.localsend_app.action.SEND_CLIPBOARD')
  ;

  final String intentAction;

  const LaunchAction(this.intentAction);

  static LaunchAction? fromIntentAction(String? action) {
    for (final value in values) {
      if (value.intentAction == action) {
        return value;
      }
    }
    return null;
  }
}

/// Takes the pending [LaunchAction], if any. It is taken once.
Future<LaunchAction?> takeLaunchActionAndroid() async {
  try {
    return LaunchAction.fromIntentAction(await _channel.invokeMethod<String>('takeLaunchAction'));
  } catch (e) {
    _logger.warning('Could not read the launch action', e);
    return null;
  }
}

/// Native requests to the Dart side (a decision made on a notification button, a launch action to take).
void setReceiverCallsHandler({
  required Future<void> Function(bool accept) onDecide,
  required Future<void> Function() onLaunchAction,
}) {
  _channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'decide':
        await onDecide((call.arguments as Map<Object?, Object?>)['accept'] == true);
      case 'launchAction':
        await onLaunchAction();
    }
  });
}
