import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/common/hooks/use_async_action.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/call_actions_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_hold_provider.dart';
import 'package:voip_env/feature/call/call_permissions.dart';
import 'package:voip_env/feature/call/call_record.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/call_ui_state.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';
import 'package:voip_env/feature/device/device_registration_provider.dart';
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

    useEffect(() {
      requestNotificationPermission();
      return null;
    }, const []);

    Future<void> handleSignOut() async {
      await ref.read(deviceRegistrarProvider).unregister();
      await ref.read(authFacadeProvider).signOut();
    }

    void showApiError(SignalingApiResult result) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result.statusCode}: ${result.body}')),
      );
    }

    Future<bool> ensureCallPermissions() async {
      final canUseMicrophone = await requestCallPermissions();
      if (!canUseMicrophone && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('通話するには、マイクの使用を許可してください')));
      }
      return canUseMicrophone;
    }

    Future<void> handleStartCall(CallMode mode) => asyncAction.run(() async {
      final calleeUid = _testCalleeUidFor(user?.uid);
      if (calleeUid == null) {
        return;
      }

      if (!await ensureCallPermissions()) {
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
      if (!await ensureCallPermissions()) {
        return;
      }
      final isAccepted = await ref.read(callActionsProvider).accept(roomId);
      if (!isAccepted && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('この着信には応答できませんでした')));
      }
    });

    Future<void> handleEndCall(String roomId) => asyncAction.run(() async {
      final result = await signalingClient.endCall(roomId: roomId);
      if (!result.isSuccess) {
        showApiError(result);
      }
    });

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
          // 通話中の画面はロック画面の上にも表示されるため、通話の操作だけを出す。
          if (callUiState is CallIdle)
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'ログアウト',
              onPressed: handleSignOut,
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
              if (callUiState case CallInProgress(
                :final roomId,
                :final peerUid,
                :final mode,
              ) when connection != null) ...[
                CallStatusIndicator(
                  status: connection.ice.status,
                  reconnectsAutomatically: mode == CallMode.voip,
                  isOnHold: connection.isOnHold,
                  isPeerOnHold:
                      ref
                          .watch(
                            isOnHoldProvider((roomId: roomId, uid: peerUid)),
                          )
                          .value ??
                      false,
                ),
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
