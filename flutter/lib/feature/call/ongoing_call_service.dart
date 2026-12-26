import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

// 通話中であることをOSに伝え、画面を消したり他のアプリに移ったりしても通話を続けられるようにする。
abstract interface class OngoingCallService {
  // 前回の起動時に終わらせられなかった通話の情報を端末から消し、そのroomIdを返す。
  Future<List<String>> takeStaleCalls();

  Future<void> start({required String roomId, required String peerName});

  // 相手と話せる状態になったことを伝える。
  Future<void> markConnected(String roomId);

  Future<void> stop(String roomId);

  // 通話中の通知などから、利用者が終了を求めた通話のroomId。
  Stream<String> get endRequests;
}

// Androidでは、通話中の通知を伴うフォアグラウンドサービスと、
// Telecom（ConnectionService）への登録をflutter_callkit_incomingが行う。
class CallkitOngoingCallService implements OngoingCallService {
  static const _startTimeout = Duration(seconds: 3);

  final Stream<CallEvent?> _events = FlutterCallkitIncoming.onEvent;
  final _starting = <String, Future<void>>{};

  @override
  Future<List<String>> takeStaleCalls() async {
    final calls = await FlutterCallkitIncoming.activeCalls();
    await FlutterCallkitIncoming.endAllCalls();
    return [for (final call in calls) call.id];
  }

  @override
  Future<void> start({required String roomId, required String peerName}) =>
      _starting[roomId] = _start(roomId, peerName);

  Future<void> _start(String roomId, String peerName) async {
    // startCall()は登録の完了を待たずに戻るため、開始のイベントで完了を知る。
    final started = _events
        .firstWhere(
          (event) =>
              event is CallEventActionCallStart &&
              event.callKitParams.id == roomId,
        )
        .timeout(_startTimeout, onTimeout: () => null);
    await FlutterCallkitIncoming.startCall(
      CallKitParams(
        id: roomId,
        nameCaller: peerName,
        appName: 'voip_env',
        handle: peerName,
        type: 0,
        callingNotification: const NotificationParams(
          showNotification: true,
          isShowCallback: true,
          subtitle: 'VoIP通話',
          callbackText: '終了',
        ),
        // Androidの通話用の表示（CallStyle）を使う。指定しないと、目立たない通知として
        // 下にまとめられ、終了のボタンもすぐには押せない。
        android: const AndroidParams(isCustomNotification: true),
      ),
    );
    await started;
  }

  @override
  Future<void> markConnected(String roomId) async {
    await _starting[roomId];
    await FlutterCallkitIncoming.setCallConnected(roomId);
  }

  // 登録が完了する前にendCall()を呼ぶと無視され、サービスが動き続けるため、完了を待つ。
  @override
  Future<void> stop(String roomId) async {
    await _starting.remove(roomId);
    await FlutterCallkitIncoming.endCall(roomId);
  }

  @override
  Stream<String> get endRequests => _events
      .where((event) => event is CallEventActionCallEnded)
      .map((event) => (event! as CallEventActionCallEnded).callKitParams.id);
}

class NoopOngoingCallService implements OngoingCallService {
  const NoopOngoingCallService();

  @override
  Future<List<String>> takeStaleCalls() async => const [];

  @override
  Future<void> start({
    required String roomId,
    required String peerName,
  }) async {}

  @override
  Future<void> markConnected(String roomId) async {}

  @override
  Future<void> stop(String roomId) async {}

  @override
  Stream<String> get endRequests => const Stream.empty();
}

final ongoingCallServiceProvider = Provider<OngoingCallService>((ref) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return CallkitOngoingCallService();
  }
  return const NoopOngoingCallService();
});
