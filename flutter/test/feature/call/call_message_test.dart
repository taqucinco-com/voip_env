import 'package:flutter_test/flutter_test.dart';
import 'package:voip_env/feature/call/call_message.dart';

void main() {
  Map<String, dynamic> stop(String reason) => {
    'type': 'stop',
    'roomId': 'room',
    'callerUid': 'caller',
    'reason': reason,
  };

  test('着信の知らせを読み取る', () {
    final message = CallMessage.parse({
      'type': 'incoming',
      'roomId': 'room',
      'callerUid': 'caller',
    });
    expect(message, isA<IncomingCallMessage>());
    expect(message?.roomId, 'room');
    expect(message?.callerUid, 'caller');
  });

  test('応答も拒否もないまま終わった場合だけ、不在着信とする', () {
    bool? isMissed(String reason) =>
        (CallMessage.parse(stop(reason)) as StopRingingMessage?)?.isMissed;
    expect(isMissed('cancelled'), isTrue);
    expect(isMissed('disconnected'), isTrue);
    expect(isMissed('answered'), isFalse);
    expect(isMissed('rejected'), isFalse);
  });

  test('未知の種類や、項目が足りない知らせは無視する', () {
    expect(CallMessage.parse({'type': 'unknown', 'roomId': 'room'}), isNull);
    expect(CallMessage.parse({'type': 'incoming', 'roomId': 'room'}), isNull);
    expect(CallMessage.parse({}), isNull);
  });
}
