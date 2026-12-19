// fork: what the background receiver hears about a receive session.
import 'package:localsend_app/util/native/channel/receiver_channel.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:test/test.dart';

void main() {
  test('Only a waiting request keeps its notification, only a running transfer keeps the CPU awake', () {
    expect(ReceivePhase.of(null), ReceivePhase.idle);
    expect(ReceivePhase.of(SessionStatus.waiting), ReceivePhase.waiting);
    expect(ReceivePhase.of(SessionStatus.sending), ReceivePhase.receiving);
    for (final ended in [
      SessionStatus.declined,
      SessionStatus.finished,
      SessionStatus.finishedWithErrors,
      SessionStatus.canceledBySender,
      SessionStatus.canceledByReceiver,
      SessionStatus.recipientBusy,
      SessionStatus.tooManyAttempts,
    ]) {
      expect(ReceivePhase.of(ended), ReceivePhase.idle, reason: ended.name);
    }
  });
}
