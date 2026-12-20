// fork: start receiving without a screen.
//
// On Android the app may start from ReceiverService (at boot or after an update) without an activity.
// No frame is drawn then, so HomePage never runs postInit, which normally starts the server and discovery.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/pages/receive_history_page.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/native/channel/receiver_channel.dart';
import 'package:localsend_app/util/ui/snackbar.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

final _logger = Logger('BackgroundInit');

/// Whether the discovery listener runs already; postInit must not start a second one.
bool discoveryListenerStarted = false;

Future<void> startReceivingInBackground(RefenaContainer ref) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return;
  }

  _listenToReceiverService(ref);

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

/// Answers the notification buttons (Accept, Decline, Copy) and the launcher shortcut and notification taps
/// that the receiver service passes on.
void _listenToReceiverService(RefenaContainer ref) {
  setReceiverCallsHandler(
    onDecide: (accept) async => ref.notifier(serverProvider).decideRequest(accept),
    onLaunchAction: () => _takeLaunchAction(ref),
  );
  unawaited(_takeLaunchAction(ref));
}

Future<void> _takeLaunchAction(RefenaContainer ref) async {
  final action = await takeLaunchActionAndroid();
  if (action == null) {
    return;
  }

  // The clipboard can be read only while the app is in the foreground (Android 10+), and the pages
  // only exist once the window is up.
  for (var i = 0; i < 50 && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await SchedulerBinding.instance.endOfFrame;

  try {
    switch (action) {
      case LaunchAction.openHistory:
        // ignore: use_build_context_synchronously
        unawaited(Routerino.context.push(() => const ReceiveHistoryPage()));
      case LaunchAction.sendClipboard:
        final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        if (text == null || text.isEmpty) {
          // ignore: use_build_context_synchronously
          Routerino.context.showSnackBar('The clipboard has no text');
          return;
        }
        ref.redux(selectedSendingFilesProvider).dispatch(AddMessageAction(message: text));
        // ignore: use_build_context_synchronously
        unawaited(Routerino.context.pushRootImmediately(() => const HomePage(initialTab: HomeTab.send, appStart: false)));
    }
  } catch (e) {
    _logger.warning('Could not open the page for $action', e);
  }
}
