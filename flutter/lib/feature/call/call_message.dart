// シグナリングサーバーがFCMで送る、呼び出しの開始と終了の知らせ。
sealed class CallMessage {
  const CallMessage({required this.roomId, required this.callerUid});

  // 未知の種類は、新しいサーバーと古いアプリの組み合わせで届く可能性があるため、無視する。
  static CallMessage? parse(Map<String, dynamic> data) => switch (data) {
    {
      'type': 'incoming',
      'roomId': final String roomId,
      'callerUid': final String callerUid,
    } =>
      IncomingCallMessage(roomId: roomId, callerUid: callerUid),
    {
      'type': 'stop',
      'roomId': final String roomId,
      'callerUid': final String callerUid,
      'reason': final String reason,
    } =>
      StopRingingMessage(
        roomId: roomId,
        callerUid: callerUid,
        isMissed: reason == 'cancelled' || reason == 'disconnected',
      ),
    _ => null,
  };

  final String roomId;
  final String callerUid;
}

class IncomingCallMessage extends CallMessage {
  const IncomingCallMessage({required super.roomId, required super.callerUid});
}

// 発信の取り消し、別の端末での応答や拒否などで、呼び出しが終わった。
class StopRingingMessage extends CallMessage {
  const StopRingingMessage({
    required super.roomId,
    required super.callerUid,
    required this.isMissed,
  });

  // 誰も応答や拒否をしないまま終わった場合にtrue。不在着信として通知する。
  final bool isMissed;
}
