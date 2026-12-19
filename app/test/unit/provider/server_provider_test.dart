// fork: on Android, main() (background receiving) and postInit both start the server.
import 'dart:async';

import 'package:localsend_app/model/state/settings_state.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:localsend_isolates/model/dto/multicast_dto.dart' show ProtocolType;
import 'package:mockito/mockito.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:test/test.dart';

import '../../mocks.mocks.dart';

class _SyncState extends Fake implements SyncState {
  @override
  String get alias => 'Phone';

  @override
  int get port => 53317;

  @override
  ProtocolType get protocol => ProtocolType.https;

  @override
  bool get serverRunning => false;

  @override
  bool get download => false;
}

class _Settings extends Fake implements SettingsState {
  @override
  String get alias => 'Phone';

  @override
  int get port => 53317;

  @override
  bool get https => true;

  @override
  String? get receivePin => null;

  @override
  bool get verifyChecksums => true;

  @override
  String get showToken => 'token';
}

class _TestSettingsService extends SettingsService {
  _TestSettingsService(super.persistence);

  @override
  SettingsState init() => _Settings();
}

void main() {
  test('A second start while the first one still binds starts no second server', () async {
    // The isolate refuses a second server, as HttpServerService does.
    final servers = <StreamController<HttpServerEvent>>[];
    final observer = RefenaHistoryObserver.only(actionDispatched: true);
    final ref = RefenaContainer(
      observers: [observer],
      overrides: [
        persistenceProvider.overrideWithValue(MockPersistenceService()),
        settingsProvider.overrideWithNotifier((ref) => _TestSettingsService(MockPersistenceService())),
        parentIsolateProvider.overrideWithReducer(
          notifier: (_) => IsolateController(initialState: ParentIsolateState.initial(_SyncState())),
          reducer: {
            IsolateSyncServerStateAction: null,
            IsolateHttpServerStartAction: (state) {
              final server = StreamController<HttpServerEvent>();
              if (servers.isNotEmpty) {
                server.addError('Server already running');
              }
              servers.add(server);
              return (state, server.stream);
            },
          },
        ),
      ],
    );
    addTearDown(ref.disposeContainer);

    final first = ref.notifier(serverProvider).startServerFromSettings();
    final second = ref.notifier(serverProvider).startServerFromSettings();
    await Future<void>.delayed(Duration.zero);
    servers.first.add(HttpServerStartedEvent());

    expect(await first, isNotNull);
    expect(await second, isNull);
    expect(servers, hasLength(1));
    expect(ref.read(serverProvider), isNotNull);
    final syncs = observer.dispatchedActions.whereType<IsolateSyncServerStateAction>().map((a) => a.serverRunning);
    expect(syncs, everyElement(isTrue));
  });

  test('A start after a failed one tries again', () async {
    var attempts = 0;
    final ref = RefenaContainer(
      overrides: [
        persistenceProvider.overrideWithValue(MockPersistenceService()),
        settingsProvider.overrideWithNotifier((ref) => _TestSettingsService(MockPersistenceService())),
        parentIsolateProvider.overrideWithReducer(
          notifier: (_) => IsolateController(initialState: ParentIsolateState.initial(_SyncState())),
          reducer: {
            IsolateSyncServerStateAction: null,
            IsolateHttpServerStartAction: (state) {
              attempts++;
              final server = StreamController<HttpServerEvent>();
              if (attempts == 1) {
                server.addError('Port in use');
              } else {
                server.add(HttpServerStartedEvent());
              }
              return (state, server.stream);
            },
          },
        ),
      ],
    );
    addTearDown(ref.disposeContainer);

    final first = ref.notifier(serverProvider).startServerFromSettings();
    final second = ref.notifier(serverProvider).startServerFromSettings();

    await expectLater(first, throwsA('Port in use'));
    expect(await second, isNotNull);
    expect(attempts, 2);
  });
}
