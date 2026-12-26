import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/auto_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_actions_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_hold_provider.dart';
import 'package:voip_env/feature/call/call_presence_provider.dart';
import 'package:voip_env/feature/call/call_record.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/call_ui_state.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/ringing_timeout_provider.dart';
import 'package:voip_env/feature/call/system_call_service.dart';

typedef OngoingCall = ({String roomId, String peerUid});

// 起動時に、端末に残っている通話を引き継ぐか、終わらせる。
//
// アプリの終了中に着信画面から応答すると、応答の処理をしないまま起動するため、ここで行う。
// それ以外の通話は、前回の起動中に強制終了などで終わらせられなかったもの。サーバーでは通話が
// 続いたままになり、双方が次の発信をできないため、端末とサーバーの両方で終わらせる。
Future<void> resumeLeftoverCalls(ProviderContainer container) async {
  final service = container.read(systemCallServiceProvider);
  final actions = container.read(callActionsProvider);
  for (final call in await service.leftoverCalls()) {
    if (!call.isIncoming) {
      await service.stop(call.roomId);
      await actions.end(call.roomId);
    } else if (call.isAccepted) {
      await actions.accept(call.roomId);
    }
  }
}

// 着信画面での操作を処理する。
final systemCallEventsProvider = Provider<void>((ref) {
  final actions = ref.watch(callActionsProvider);
  final subscription = ref.watch(systemCallServiceProvider).events.listen((
    event,
  ) {
    switch (event) {
      case SystemCallAccepted(:final roomId):
        actions.accept(roomId);
      case SystemCallDeclined(:final roomId):
        actions.decline(roomId);
      case SystemCallEnded() || SystemCallHoldChanged():
        // 通話中の操作は、ongoingCallProviderとcallHoldProviderが処理する。
        break;
    }
  });
  ref.onDispose(subscription.cancel);
});

// 監視している間、通話中のサービスを動かし、通知からの終了の操作をAPIに伝える。
final ongoingCallProvider = Provider.autoDispose.family<void, OngoingCall>((
  ref,
  call,
) {
  final service = ref.watch(systemCallServiceProvider);
  final subscription = service.events
      .where((event) => event is SystemCallEnded && event.roomId == call.roomId)
      .listen((_) => ref.read(callActionsProvider).end(call.roomId));
  service.start(roomId: call.roomId, peerName: call.peerUid).ignore();
  ref.onDispose(() {
    subscription.cancel();
    service.stop(call.roomId).ignore();
  });
});

// 監視している間、相手と話せる状態になったことをOSに伝える。つなぎ直したときにも伝えると、
// 通知の経過時間が0に戻るため、通話ごとに最初の1回だけにする。
// callCoordinatorProviderは通話の記録が更新されるたびに作り直されるため、別に分ける。
final connectedCallProvider = Provider.autoDispose
    .family<void, CallConnectionArgs>((ref, args) {
      var hasConnected = false;
      ref.listen(
        callConnectionProvider(args).select((state) => state.ice.status),
        (_, status) {
          if (status == PeerConnectionStatus.connected && !hasConnected) {
            hasConnected = true;
            ref
                .read(systemCallServiceProvider)
                .markConnected(args.roomId)
                .ignore();
          }
        },
      );
    });

// 通話の進行に必要な処理を、画面の表示とは独立して動かす。
// アプリがバックグラウンドにある間はウィジェットが再構築されず、画面に置いた処理は
// 相手の切断や通話の終了に反応できないため、main()でコンテナから直接監視する。
final callCoordinatorProvider = Provider<void>((ref) {
  final callUiState = ref.watch(callUiStateProvider);
  final myUid = ref.watch(authStateChangesProvider).value?.uid;
  final currentRoomId = ref.watch(currentCallProvider)?.roomId;

  void endCall(String roomId) => ref.read(callActionsProvider).end(roomId);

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
      final args = (roomId: roomId, isCaller: isCaller);
      // 画面がない間も、マイクと接続を保つ。
      ref.listen(callConnectionProvider(args), (_, _) {});
      if (mode == CallMode.voip) {
        ref.watch(ongoingCallProvider((roomId: roomId, peerUid: peerUid)));
        ref.watch(autoNegotiationProvider(args));
        ref.watch(connectedCallProvider(args));
        ref.watch(callHoldProvider(args));
      }
  }
});
