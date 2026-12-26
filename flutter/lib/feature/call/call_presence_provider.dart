import 'dart:async';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

typedef CallParticipant = ({String roomId, String uid});

// 一時的な通信の途切れで通話を終わらせないよう、切断がこの時間続いた場合だけ
// 相手がいなくなったとみなす。
const peerLostGracePeriod = Duration(seconds: 20);

DatabaseReference _disconnectedAtRef(CallParticipant participant) =>
    FirebaseDatabase.instance.ref(
      'calls/${participant.roomId}/disconnectedAt/${participant.uid}',
    );

// 監視している間、自分の接続が切れたらその時刻をRealtime Databaseのサーバーに書き込ませる。
// 強制終了やクラッシュ、圏外ではアプリ自身が処理を行えないため、切断を検知した
// サーバー側で実行されるonDisconnect()を使う。
// https://firebase.google.com/docs/database/flutter/offline-capabilities
final ownPresenceProvider = Provider.autoDispose.family<void, CallParticipant>((
  ref,
  participant,
) {
  final disconnectedAtRef = _disconnectedAtRef(participant);

  // onDisconnect()の予約は1回の切断で消えるため、接続するたびに予約し直す。
  Future<void> onConnected() async {
    try {
      await disconnectedAtRef.onDisconnect().set(ServerValue.timestamp);
      await disconnectedAtRef.remove();
    } catch (error) {
      debugPrint('Failed to register call presence: $error');
    }
  }

  final subscription = FirebaseDatabase.instance
      .ref('.info/connected')
      .onValue
      .listen((event) {
        if (event.snapshot.value == true) {
          onConnected();
        }
      });

  ref.onDispose(() {
    subscription.cancel();
    disconnectedAtRef.onDisconnect().cancel().ignore();
  });
});

// 相手の接続が切れた時刻。接続している間はnull。
final disconnectedAtProvider = StreamProvider.autoDispose
    .family<int?, CallParticipant>(
      (ref, participant) => _disconnectedAtRef(
        participant,
      ).onValue.map((event) => event.snapshot.value as int?),
    );

// 相手の切断がpeerLostGracePeriodの間続くとtrueになる。
class PeerLostNotifier extends Notifier<bool> {
  PeerLostNotifier(this._peer);

  final CallParticipant _peer;
  Timer? _timer;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(disconnectedAtProvider(_peer), (_, next) {
      if (next.value == null) {
        _timer?.cancel();
        _timer = null;
      } else {
        _timer ??= Timer(peerLostGracePeriod, () => state = true);
      }
    });
    return false;
  }
}

final peerLostProvider = NotifierProvider.autoDispose
    .family<PeerLostNotifier, bool, CallParticipant>(PeerLostNotifier.new);
