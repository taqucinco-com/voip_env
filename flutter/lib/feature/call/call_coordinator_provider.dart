import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/auto_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_presence_provider.dart';
import 'package:voip_env/feature/call/call_record.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/call_ui_state.dart';
import 'package:voip_env/feature/call/ongoing_call_service.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/ringing_timeout_provider.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';

typedef OngoingCall = ({String roomId, String peerUid});

// 利用者の操作を伴わない終了。画面がない場合もあるため、失敗はログにだけ残す。
Future<void> _endCall(SignalingClient client, String roomId) async {
  try {
    final result = await client.endCall(roomId: roomId);
    if (!result.isSuccess) {
      debugPrint('Failed to end call: ${result.statusCode} ${result.body}');
    }
  } catch (error) {
    debugPrint('Failed to end call: $error');
  }
}

// アプリが通話中に強制終了すると、サーバーでは通話が続いたままになり、双方が次の発信を
// できない。相手のアプリが終わらせられなかった場合に備え、次の起動時に終わらせる。
Future<void> endStaleCalls(ProviderContainer container) async {
  final roomIds = await container
      .read(ongoingCallServiceProvider)
      .takeStaleCalls();
  final client = container.read(signalingClientProvider);
  await Future.wait([for (final roomId in roomIds) _endCall(client, roomId)]);
}

// 監視している間、通話中のサービスを動かし、通知からの終了の操作をAPIに伝える。
final ongoingCallProvider = Provider.autoDispose.family<void, OngoingCall>((
  ref,
  call,
) {
  final service = ref.watch(ongoingCallServiceProvider);
  final subscription = service.endRequests
      .where((roomId) => roomId == call.roomId)
      .listen((_) => _endCall(ref.read(signalingClientProvider), call.roomId));
  service.start(roomId: call.roomId, peerName: call.peerUid).ignore();
  ref.onDispose(() {
    subscription.cancel();
    service.stop(call.roomId).ignore();
  });
});

// 通話の進行に必要な処理を、画面の表示とは独立して動かす。
// アプリがバックグラウンドにある間はウィジェットが再構築されず、画面に置いた処理は
// 相手の切断や通話の終了に反応できないため、main()でコンテナから直接監視する。
final callCoordinatorProvider = Provider<void>((ref) {
  final callUiState = ref.watch(callUiStateProvider);
  final myUid = ref.watch(authStateChangesProvider).value?.uid;
  final currentRoomId = ref.watch(currentCallProvider)?.roomId;

  void endCall(String roomId) =>
      _endCall(ref.read(signalingClientProvider), roomId);

  // 自分が参加している通話では、自分の切断を相手に伝えられるようにしておく。
  if (myUid != null && currentRoomId != null) {
    ref.watch(ownPresenceProvider((roomId: currentRoomId, uid: myUid)));
  }

  // 相手のアプリが強制終了した場合などは、相手から終了できないため、代わりに終了する。
  void endWhenPeerLost(String roomId, String peerUid) {
    ref.listen(peerLostProvider((roomId: roomId, uid: peerUid)), (_, isLost) {
      if (isLost) {
        endCall(roomId);
      }
    });
  }

  switch (callUiState) {
    case CallIdle() || CallConnecting():
      break;

    case CallIncomingRinging(:final roomId, :final callerUid):
      endWhenPeerLost(roomId, callerUid);

    case CallOutgoingRinging(:final roomId, :final calleeUid, :final mode):
      endWhenPeerLost(roomId, calleeUid);
      if (mode == CallMode.voip) {
        ref.watch(ongoingCallProvider((roomId: roomId, peerUid: calleeUid)));
        ref.listen(ringingTimeoutProvider(roomId), (_, hasTimedOut) {
          if (hasTimedOut) {
            endCall(roomId);
          }
        });
      }

    case CallInProgress(
      :final roomId,
      :final peerUid,
      :final isCaller,
      :final mode,
    ):
      endWhenPeerLost(roomId, peerUid);
      final connectionProvider = callConnectionProvider((
        roomId: roomId,
        isCaller: isCaller,
      ));
      if (mode == CallMode.voip) {
        ref.watch(ongoingCallProvider((roomId: roomId, peerUid: peerUid)));
        ref.watch(
          autoNegotiationProvider((roomId: roomId, isCaller: isCaller)),
        );
      }
      ref.listen(connectionProvider.select((state) => state.ice.status), (
        _,
        status,
      ) {
        if (mode == CallMode.voip && status == PeerConnectionStatus.connected) {
          ref.read(ongoingCallServiceProvider).markConnected(roomId).ignore();
        }
      });
  }
});
