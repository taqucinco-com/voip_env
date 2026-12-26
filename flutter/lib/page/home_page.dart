import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/common/hooks/use_async_action.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/auto_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_presence_provider.dart';
import 'package:voip_env/feature/call/call_record.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/call_ui_state.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/ringing_timeout_provider.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';
import 'package:voip_env/test_config.dart';
import 'package:voip_env/widget/call_signaling_debug_panel.dart';
import 'package:voip_env/widget/call_status_indicator.dart';
import 'package:voip_env/widget/voip_call_controls.dart';

// 疎通確認用の固定値。groupIdの選択UIは未実装。
// group_test1に所属する2つのuidのうち、ログイン中でない方を相手として扱う。
// uid自体はlib/test_config.dart（gitignore対象）で管理する。
const _testGroupId = 'group_test1';

String? _testCalleeUidFor(String? myUid) {
  return testGroupMemberUids.where((uid) => uid != myUid).firstOrNull;
}

IceServers _iceServersFrom(SignalingApiResult result) =>
    IceServers.from(result.body['iceServers'] as List);

class HomePage extends HookConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authStateChangesProvider).value;
    final authorizer = ref.watch(authFacadeProvider);
    final signalingClient = ref.watch(signalingClientProvider);
    final callUiState = ref.watch(callUiStateProvider);
    final asyncAction = useAsyncAction(context);
    // 通話中だけ監視することで、通話の終了に合わせてマイクと接続が解放される。
    final connectionProvider = switch (callUiState) {
      CallInProgress(:final roomId, :final isCaller) => callConnectionProvider((
        roomId: roomId,
        isCaller: isCaller,
      )),
      _ => null,
    };
    final connection = connectionProvider == null
        ? null
        : ref.watch(connectionProvider);

    useEffect(() {
      Future.microtask(() async {
        final idToken = await authorizer.getIdToken();
        debugPrint('ID Token: $idToken');
      });
      return null;
    }, [user]);

    void showApiError(SignalingApiResult result) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result.statusCode}: ${result.body}')),
      );
    }

    Future<void> handleStartCall(CallMode mode) => asyncAction.run(() async {
      final calleeUid = _testCalleeUidFor(user?.uid);
      if (calleeUid == null) {
        return;
      }

      final result = await signalingClient.startCall(
        calleeUid: calleeUid,
        groupId: _testGroupId,
        mode: mode,
      );
      if (result.isSuccess) {
        ref
            .read(currentCallProvider.notifier)
            .track(
              roomId: result.body['roomId'] as String,
              iceServers: _iceServersFrom(result),
            );
      } else {
        showApiError(result);
      }
    });

    Future<void> handleAccept(String roomId) => asyncAction.run(() async {
      final result = await signalingClient.acceptCall(roomId: roomId);
      if (result.isSuccess) {
        ref
            .read(currentCallProvider.notifier)
            .track(roomId: roomId, iceServers: _iceServersFrom(result));
      } else {
        showApiError(result);
      }
    });

    Future<void> handleEndCall(String roomId) => asyncAction.run(() async {
      final result = await signalingClient.endCall(roomId: roomId);
      if (!result.isSuccess) {
        showApiError(result);
      }
    });

    // 自分が参加している通話では、自分の切断を相手に伝えられるようにしておく。
    final myUid = user?.uid;
    final currentRoomId = ref.watch(currentCallProvider)?.roomId;
    if (myUid != null && currentRoomId != null) {
      ref.watch(ownPresenceProvider((roomId: currentRoomId, uid: myUid)));
    }

    // 相手のアプリが強制終了した場合などは、相手から終了できないため、代わりに終了する。
    final peer = switch (callUiState) {
      CallOutgoingRinging(:final roomId, :final calleeUid) => (
        roomId: roomId,
        uid: calleeUid,
      ),
      CallIncomingRinging(:final roomId, :final callerUid) => (
        roomId: roomId,
        uid: callerUid,
      ),
      CallInProgress(:final roomId, :final peerUid) => (
        roomId: roomId,
        uid: peerUid,
      ),
      CallIdle() || CallConnecting() => null,
    };
    if (peer != null) {
      ref.listen(peerLostProvider(peer), (_, isPeerLost) {
        if (isPeerLost) {
          handleEndCall(peer.roomId);
        }
      });
    }

    if (callUiState case CallInProgress(
      :final roomId,
      :final isCaller,
      mode: CallMode.voip,
    )) {
      ref.watch(autoNegotiationProvider((roomId: roomId, isCaller: isCaller)));
    }

    if (callUiState case CallOutgoingRinging(
      :final roomId,
      mode: CallMode.voip,
    )) {
      ref.listen(ringingTimeoutProvider(roomId), (_, hasTimedOut) {
        if (hasTimedOut) {
          handleEndCall(roomId);
        }
      });
    }

    final (statusText, actions) = switch (callUiState) {
      CallIdle() => (
        'オンライン',
        [
          FilledButton.icon(
            onPressed: asyncAction.isRunning
                ? null
                : () => handleStartCall(CallMode.voip),
            icon: const Icon(Icons.call),
            label: const Text('VoIPコール'),
          ),
          if (kDebugMode)
            ElevatedButton(
              onPressed: asyncAction.isRunning
                  ? null
                  : () => handleStartCall(CallMode.manual),
              child: const Text('テスト発信 (start call)'),
            ),
        ],
      ),
      CallConnecting() => ('接続中…', const <Widget>[]),
      CallOutgoingRinging(:final roomId, :final calleeUid) => (
        '発信中: $calleeUid',
        [
          OutlinedButton(
            onPressed: asyncAction.isRunning
                ? null
                : () => handleEndCall(roomId),
            child: const Text('発信を取り消す'),
          ),
        ],
      ),
      CallIncomingRinging(:final roomId, :final callerUid) => (
        '着信中: $callerUid から',
        [
          ElevatedButton(
            onPressed: asyncAction.isRunning
                ? null
                : () => handleAccept(roomId),
            child: const Text('応答'),
          ),
          OutlinedButton(
            onPressed: asyncAction.isRunning
                ? null
                : () => handleEndCall(roomId),
            child: const Text('拒否'),
          ),
        ],
      ),
      CallInProgress(:final roomId, :final peerUid, :final mode) => (
        '相手: $peerUid',
        [
          if (mode == CallMode.voip &&
              connectionProvider != null &&
              connection != null)
            VoipCallControls(
              isMicrophoneMuted: connection.isMicrophoneMuted,
              isSpeakerOn: connection.isSpeakerOn,
              onToggleMicrophoneMuted: () =>
                  ref.read(connectionProvider.notifier).toggleMicrophoneMuted(),
              onToggleSpeaker: () =>
                  ref.read(connectionProvider.notifier).toggleSpeaker(),
              onEnd: asyncAction.isRunning ? null : () => handleEndCall(roomId),
            )
          else
            OutlinedButton(
              onPressed: asyncAction.isRunning
                  ? null
                  : () => handleEndCall(roomId),
              child: const Text('終了'),
            ),
        ],
      ),
    };

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: const Text('Home'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'ログアウト',
            onPressed: () async => await ref.read(authFacadeProvider).signOut(),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('user_id: ${user?.uid ?? '-'}'),
              const SizedBox(height: 8.0),
              if (connection != null) ...[
                CallStatusIndicator(status: connection.ice.status),
                const SizedBox(height: 16.0),
              ],
              Text(statusText, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 24.0),
              Wrap(
                spacing: 16.0,
                runSpacing: 12.0,
                alignment: WrapAlignment.center,
                children: actions,
              ),
              if (callUiState case CallInProgress(
                :final roomId,
                :final isCaller,
                mode: CallMode.manual,
              ) when connectionProvider != null && connection != null)
                CallSignalingDebugPanel(
                  roomId: roomId,
                  isCaller: isCaller,
                  connection: connection,
                  onSendSdp: () =>
                      ref.read(connectionProvider.notifier).sendSdp(),
                  onSendIceCandidates: () =>
                      ref.read(connectionProvider.notifier).sendIceCandidates(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
