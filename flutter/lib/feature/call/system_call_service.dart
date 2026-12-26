import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_message.dart';

// 着信画面や通話中の通知で、利用者が行った操作。
sealed class SystemCallEvent {
  const SystemCallEvent(this.roomId);
  final String roomId;
}

class SystemCallAccepted extends SystemCallEvent {
  const SystemCallAccepted(super.roomId);
}

class SystemCallDeclined extends SystemCallEvent {
  const SystemCallDeclined(super.roomId);
}

class SystemCallEnded extends SystemCallEvent {
  const SystemCallEnded(super.roomId);
}

// 普通の電話に出ると、OSがアプリの通話を保留にし、その電話が終わると再開する。
class SystemCallHoldChanged extends SystemCallEvent {
  const SystemCallHoldChanged(super.roomId, {required this.isOnHold});
  final bool isOnHold;
}

// アプリの起動時に、端末に残っていた通話。
typedef LeftoverCall = ({String roomId, bool isIncoming, bool isAccepted});

// OSの電話機能との橋渡し。着信画面を出し、通話中であることをOSに伝えて、画面を消したり
// 他のアプリに移ったりしても通話を続けられるようにする。
abstract interface class SystemCallService {
  Stream<SystemCallEvent> get events;

  Future<List<LeftoverCall>> leftoverCalls();

  // 着信の知らせに従って、着信画面を出す、または止める。
  Future<void> handleMessage(CallMessage message);

  Future<void> start({required String roomId, required String peerName});

  // 相手と話せる状態になったことを伝える。
  Future<void> markConnected(String roomId);

  Future<void> stop(String roomId);
}

// Androidでは、着信画面、通話中の通知を伴うフォアグラウンドサービス、
// Telecom（ConnectionService）への登録をflutter_callkit_incomingが行う。
class CallkitSystemCallService implements SystemCallService {
  static const _startTimeout = Duration(seconds: 3);
  static const _ringingDuration = Duration(seconds: 45);
  static const _directionKey = 'direction';
  static const _incomingDirection = 'incoming';
  static const _lockScreenChannel = MethodChannel('voip_env/lock_screen');

  final Stream<CallEvent?> _callkitEvents = FlutterCallkitIncoming.onEvent;
  final _starting = <String, Future<void>>{};

  // 着信画面から応答した通話。サービスはパッケージが応答時に始めている。
  final _accepted = <String>{};

  @override
  late final Stream<SystemCallEvent> events = _callkitEvents
      .map(_toSystemCallEvent)
      .where((event) => event != null)
      .cast<SystemCallEvent>()
      .asBroadcastStream();

  SystemCallEvent? _toSystemCallEvent(CallEvent? event) {
    switch (event) {
      case CallEventActionCallAccept(:final callKitParams):
        _accepted.add(callKitParams.id);
        return SystemCallAccepted(callKitParams.id);
      case CallEventActionCallDecline(:final callKitParams):
        return SystemCallDeclined(callKitParams.id);
      case CallEventActionCallEnded(:final callKitParams):
        return SystemCallEnded(callKitParams.id);
      case CallEventActionCallToggleHold(:final id, :final isOnHold):
        return SystemCallHoldChanged(id, isOnHold: isOnHold);
      default:
        return null;
    }
  }

  @override
  Future<List<LeftoverCall>> leftoverCalls() async {
    final leftovers = [
      for (final call in await FlutterCallkitIncoming.activeCalls())
        (
          roomId: call.id,
          isIncoming: call.extra?[_directionKey] == _incomingDirection,
          isAccepted: call.isAccepted,
        ),
    ];
    _accepted.addAll([
      for (final call in leftovers)
        if (call.isIncoming && call.isAccepted) call.roomId,
    ]);
    return leftovers;
  }

  @override
  Future<void> handleMessage(CallMessage message) async {
    final current = await _find(message.roomId);
    switch (message) {
      case IncomingCallMessage():
        if (current == null) {
          await FlutterCallkitIncoming.showCallkitIncoming(
            _params(
              message.roomId,
              message.callerUid,
              extra: const {_directionKey: _incomingDirection},
            ),
          );
        }
      case StopRingingMessage(:final isMissed):
        // この端末で応答した通話や、すでに鳴り止んだ着信には何もしない。
        if (current == null || current.isAccepted) {
          return;
        }
        await FlutterCallkitIncoming.endCall(message.roomId);
        if (isMissed) {
          await FlutterCallkitIncoming.showMissCallNotification(
            _params(message.roomId, message.callerUid),
          );
        }
    }
  }

  @override
  Future<void> start({required String roomId, required String peerName}) =>
      _starting[roomId] = _start(roomId, peerName);

  Future<void> _start(String roomId, String peerName) async {
    await _setShowWhenLocked(true);
    if (_accepted.contains(roomId)) {
      return;
    }
    // アプリの画面で応答した場合は、鳴っている着信を止めてから通話中として登録し直す。
    if (await _find(roomId) != null) {
      await FlutterCallkitIncoming.endCall(roomId);
    }
    // startCall()は登録の完了を待たずに戻るため、開始のイベントで完了を知る。
    final started = _callkitEvents
        .firstWhere(
          (event) =>
              event is CallEventActionCallStart &&
              event.callKitParams.id == roomId,
        )
        .timeout(_startTimeout, onTimeout: () => null);
    await FlutterCallkitIncoming.startCall(_params(roomId, peerName));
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
    _accepted.remove(roomId);
    await FlutterCallkitIncoming.endCall(roomId);
    await _setShowWhenLocked(false);
  }

  Future<CallKitParams?> _find(String roomId) async {
    final calls = await FlutterCallkitIncoming.activeCalls();
    return calls.where((call) => call.id == roomId).firstOrNull;
  }

  CallKitParams _params(
    String roomId,
    String peerName, {
    Map<String, dynamic>? extra,
  }) => CallKitParams(
    id: roomId,
    nameCaller: peerName,
    appName: 'voip_env',
    handle: 'VoIP通話',
    type: 0,
    duration: _ringingDuration.inMilliseconds,
    extra: extra,
    missedCallNotification: const NotificationParams(
      showNotification: true,
      isShowCallback: false,
      subtitle: '不在着信',
    ),
    callingNotification: const NotificationParams(
      showNotification: true,
      isShowCallback: true,
      subtitle: 'VoIP通話',
      callbackText: '終了',
    ),
    android: const AndroidParams(
      // Androidの通話用の表示（CallStyle）を使う。指定しないと、通話中の通知が目立たない
      // 通知として下にまとめられ、終了のボタンもすぐには押せない。
      isCustomNotification: true,
      isShowFullLockedScreen: true,
      incomingCallNotificationChannelName: '着信',
      missedCallNotificationChannelName: '不在着信',
      textAccept: '応答',
      textDecline: '拒否',
    ),
  );

  // 画面がない間は受け手がいないため、失敗しても通話の処理は続ける。
  Future<void> _setShowWhenLocked(bool value) async {
    try {
      await _lockScreenChannel.invokeMethod<void>('setShowWhenLocked', value);
    } on MissingPluginException {
      debugPrint('No activity to update the lock screen visibility');
    }
  }
}

class NoopSystemCallService implements SystemCallService {
  const NoopSystemCallService();

  @override
  Stream<SystemCallEvent> get events => const Stream.empty();

  @override
  Future<List<LeftoverCall>> leftoverCalls() async => const [];

  @override
  Future<void> handleMessage(CallMessage message) async {}

  @override
  Future<void> start({
    required String roomId,
    required String peerName,
  }) async {}

  @override
  Future<void> markConnected(String roomId) async {}

  @override
  Future<void> stop(String roomId) async {}
}

final systemCallServiceProvider = Provider<SystemCallService>((ref) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return CallkitSystemCallService();
  }
  return const NoopSystemCallService();
});
