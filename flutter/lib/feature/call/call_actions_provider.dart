import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_permissions.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';
import 'package:voip_env/feature/call/system_call_service.dart';

final callPermissionsRequesterProvider = Provider<Future<bool> Function()>(
  (ref) => requestCallPermissions,
);

// 画面、着信画面、通知のどこから操作しても同じ結果になるよう、応答と終了の処理を1か所に集める。
class CallActions {
  const CallActions(this._ref);
  final Ref _ref;

  SignalingClient get _client => _ref.read(signalingClientProvider);

  // 応答できたかどうかを返す。別の端末で先に応答した場合や、発信が取り消された場合はfalse。
  Future<bool> accept(String roomId) async {
    try {
      if (!await _ref.read(callPermissionsRequesterProvider)()) {
        await decline(roomId);
        return await _abandon(roomId);
      }
      final result = await _client.acceptCall(roomId: roomId);
      if (!result.isSuccess) {
        debugPrint('Failed to accept: ${result.statusCode} ${result.body}');
        return await _abandon(roomId);
      }
      _ref
          .read(currentCallProvider.notifier)
          .track(
            roomId: roomId,
            iceServers: IceServers.from(result.body['iceServers'] as List),
          );
      return true;
    } catch (error) {
      debugPrint('Failed to accept: $error');
      return _abandon(roomId);
    }
  }

  // 呼び出し中の場合だけ終了する。拒否が遅れて届いても、別の端末で応答した通話は切らない。
  Future<void> decline(String roomId) => _end(roomId, onlyWhileCalling: true);

  Future<void> end(String roomId) => _end(roomId, onlyWhileCalling: false);

  // 相手に、通話を保留にしているかどうかを伝える。伝えられたかどうかを返す。
  Future<bool> setOnHold(String roomId, {required bool isOnHold}) async {
    try {
      final result = await _client.setOnHold(
        roomId: roomId,
        isOnHold: isOnHold,
      );
      if (!result.isSuccess) {
        debugPrint('Failed to hold: ${result.statusCode} ${result.body}');
      }
      return result.isSuccess;
    } catch (error) {
      debugPrint('Failed to hold: $error');
      return false;
    }
  }

  Future<bool> _abandon(String roomId) async {
    await _ref.read(systemCallServiceProvider).stop(roomId);
    return false;
  }

  // 画面がない場合もあるため、失敗はログにだけ残す。
  Future<void> _end(String roomId, {required bool onlyWhileCalling}) async {
    try {
      final result = await _client.endCall(
        roomId: roomId,
        onlyWhileCalling: onlyWhileCalling,
      );
      if (!result.isSuccess) {
        debugPrint('Failed to end: ${result.statusCode} ${result.body}');
      }
    } catch (error) {
      debugPrint('Failed to end: $error');
    }
  }
}

final callActionsProvider = Provider<CallActions>(CallActions.new);
