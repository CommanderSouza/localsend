// fork: the settings of the Android background receiver. Texts are English only, like the rest of the fork's additions.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:localsend_app/provider/fork_settings_provider.dart';
import 'package:localsend_app/util/native/channel/receiver_channel.dart';
import 'package:refena_flutter/refena_flutter.dart';

class ReceiverSettingsSection extends StatefulWidget {
  const ReceiverSettingsSection({super.key});

  @override
  State<ReceiverSettingsSection> createState() => _ReceiverSettingsSectionState();
}

class _ReceiverSettingsSectionState extends State<ReceiverSettingsSection> with WidgetsBindingObserver {
  bool? _batteryUnrestricted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The tile and the system dialog change these outside the app, so read them again on return.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    final unrestricted = await isIgnoringBatteryOptimizationsAndroid();
    if (!mounted) {
      return;
    }
    setState(() => _batteryUnrestricted = unrestricted);
    await context.ref.notifier(forkSettingsProvider).reload();
  }

  @override
  Widget build(BuildContext context) {
    final ref = context.ref;
    final settings = ref.watch(forkSettingsProvider);
    final background = settings[ForkSetting.background];

    Widget toggle(ForkSetting setting, String title, String subtitle, {bool enabled = true}) {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(subtitle),
        value: settings[setting],
        onChanged: enabled ? (value) => ref.notifier(forkSettingsProvider).set(setting, value) : null,
      );
    }

    final theme = Theme.of(context);
    final unrestricted = _batteryUnrestricted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Background receiving', style: theme.textTheme.titleMedium),
              const SizedBox(height: 5),
              toggle(
                ForkSetting.background,
                'Receive in the background',
                'Keeps LocalSend visible to your devices while the app is closed. Also in the Quick Settings tile.',
              ),
              toggle(
                ForkSetting.boot,
                'Start at boot',
                'Starts receiving when the phone turns on.',
                enabled: background,
              ),
              toggle(
                ForkSetting.keepAwake,
                'Stay visible with the screen off',
                'Holds a wake lock and a Wi-Fi multicast lock while receiving, so devices still find this phone when the screen is off. Uses more battery.',
                enabled: background,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Battery optimisation'),
                subtitle: Text(
                  unrestricted == null
                      ? 'Checking...'
                      : unrestricted
                      ? 'Unrestricted: Android will not stop background receiving.'
                      : 'Optimised: Android may stop background receiving. Unrestricted is recommended.',
                ),
                trailing: unrestricted == true
                    ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
                    : FilledButton.tonal(
                        onPressed: requestIgnoreBatteryOptimizationsAndroid,
                        child: const Text('Open'),
                      ),
              ),
              const Divider(),
              Text('Notifications', style: theme.textTheme.titleMedium),
              const SizedBox(height: 5),
              toggle(
                ForkSetting.notifyReceived,
                'Notify when files are received',
                'Shows a notification when a transfer completes in the background. Tap it to open the received list.',
              ),
              toggle(
                ForkSetting.requestActions,
                'Accept and Decline on requests',
                'Adds buttons to the notification of an incoming request, so you can answer without opening the app.',
              ),
              const Divider(),
              Text('Sending', style: theme.textTheme.titleMedium),
              const SizedBox(height: 5),
              toggle(
                ForkSetting.favoritesFirst,
                'Favorites first',
                'Lists your favorite devices first when you pick where to send.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
