// fork: the switches of the background receiver (Android), see [ForkSetting].
import 'dart:async';

import 'package:localsend_app/util/native/channel/receiver_channel.dart';
import 'package:refena_flutter/refena_flutter.dart';

final forkSettingsProvider = NotifierProvider<ForkSettingsNotifier, ForkSettings>((ref) => ForkSettingsNotifier());

class ForkSettingsNotifier extends Notifier<ForkSettings> {
  @override
  ForkSettings init() {
    unawaited(reload());
    return ForkSettings.defaults;
  }

  /// Reads the native values again, since the Quick Settings tile changes them outside the app.
  Future<void> reload() async {
    state = await loadForkSettingsAndroid();
  }

  Future<void> set(ForkSetting setting, bool value) async {
    state = state.withValue(setting, value);
    await saveForkSettingAndroid(setting, value);
  }
}
