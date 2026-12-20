// fork: logic of the Android receiver extras.
import 'package:localsend_app/model/persistence/favorite_device.dart';
import 'package:localsend_app/model/state/server/receive_session_state.dart';
import 'package:localsend_app/util/favorites.dart';
import 'package:localsend_app/util/native/channel/receiver_channel.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:test/test.dart';

Device _device(String fingerprint) => Device.empty.copyWith(fingerprint: fingerprint, alias: fingerprint);

ReceiveSessionState _session(SessionStatus status, {String id = 's1'}) => ReceiveSessionState(
  sessionId: id,
  status: status,
  sender: Device.empty,
  senderAlias: 'Phone',
  files: {},
  startTime: null,
  endTime: null,
  destinationDirectory: '/d',
  cacheDirectory: '/c',
  saveToGallery: false,
  createdDirectories: {},
);

void main() {
  group('ForkSettings', () {
    test('uses the defaults for what the native side did not send', () {
      final settings = ForkSettings.fromMap({'keepAwake': true, 'boot': 'yes'});
      expect(settings[ForkSetting.keepAwake], true);
      expect(settings[ForkSetting.boot], true); // not a bool, so the default
      expect(settings[ForkSetting.requestActions], false);
      expect(settings[ForkSetting.notifyReceived], true);
      expect(ForkSettings.fromMap(null), ForkSettings.defaults);
    });

    test('withValue changes one switch', () {
      final changed = ForkSettings.defaults.withValue(ForkSetting.background, false);
      expect(changed[ForkSetting.background], false);
      expect(changed[ForkSetting.boot], true);
      expect(changed, isNot(ForkSettings.defaults));
    });
  });

  test('Favorites come first, each group keeps its order', () {
    final devices = [_device('a'), _device('b'), _device('c'), _device('d')];
    final favorites = [
      FavoriteDevice(id: '1', fingerprint: 'c', ip: '1.1.1.1', port: 1, alias: 'c', customAlias: false),
      FavoriteDevice(id: '2', fingerprint: 'b', ip: '1.1.1.2', port: 1, alias: 'b', customAlias: false),
    ];
    expect(favoritesFirst(devices, favorites).map((d) => d.fingerprint), ['b', 'c', 'a', 'd']);
  });

  test('A completed transfer is reported once, a text message not at all', () {
    final sending = _session(SessionStatus.sending);
    final finished = _session(SessionStatus.finished);
    expect(completedFileCount(sending, finished), 0);
    expect(completedFileCount(finished, finished), isNull);
    expect(completedFileCount(null, finished), isNull);
    expect(completedFileCount(_session(SessionStatus.sending, id: 'other'), finished), isNull);
    expect(completedFileCount(sending, _session(SessionStatus.finishedWithErrors)), isNull);
  });

  test('Launch actions map from the intent action', () {
    expect(LaunchAction.fromIntentAction('org.localsend.localsend_app.action.OPEN_HISTORY'), LaunchAction.openHistory);
    expect(LaunchAction.fromIntentAction('org.localsend.localsend_app.action.SEND_CLIPBOARD'), LaunchAction.sendClipboard);
    expect(LaunchAction.fromIntentAction(null), isNull);
  });
}
