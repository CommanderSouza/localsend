// fork: start receiving without a screen.
//
// On Android the app may start from ReceiverService (at boot or after an update) without an activity.
// No frame is drawn then, so HomePage never runs postInit, which normally starts the server and discovery.
import 'package:flutter/foundation.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('BackgroundInit');

/// Whether the discovery listener runs already; postInit must not start a second one.
bool discoveryListenerStarted = false;

Future<void> startReceivingInBackground(RefenaContainer ref) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return;
  }

  try {
    // Does nothing if postInit started it first.
    await ref.notifier(serverProvider).startServerFromSettings();
  } catch (e) {
    _logger.warning('Starting the server failed', e);
  }

  if (!discoveryListenerStarted) {
    discoveryListenerStarted = true;
    try {
      ref.redux(nearbyDevicesProvider).dispatchAsync(StartDiscoveryListener()); // ignore: unawaited_futures
    } catch (e) {
      _logger.warning('Starting discovery listener failed', e);
    }
  }
}
