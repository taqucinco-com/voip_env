import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/auto_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_actions_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_connection_state.dart';
import 'package:voip_env/feature/call/call_coordinator_provider.dart';
import 'package:voip_env/feature/call/call_message.dart';
import 'package:voip_env/feature/call/call_presence_provider.dart';
import 'package:voip_env/feature/call/call_record.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/call_ui_state.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/ringing_timeout_provider.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';
import 'package:voip_env/feature/call/system_call_service.dart';

const _roomId = 'room';
const _peerUid = 'peer';
const _peer = (roomId: _roomId, uid: _peerUid);
const _args = (roomId: _roomId, isCaller: true);

const _voipRinging = CallOutgoingRinging(
  roomId: _roomId,
  calleeUid: _peerUid,
  mode: CallMode.voip,
);
const _voipInProgress = CallInProgress(
  roomId: _roomId,
  peerUid: _peerUid,
  isCaller: true,
  mode: CallMode.voip,
);

// 通話の記録は、ICE candidateが増えるたびに更新され、同じ内容の状態が作り直される。
// constにすると同じインスタンスになり、更新として扱われない。
CallInProgress _updatedVoipInProgress() => CallInProgress(
  roomId: _roomId,
  peerUid: _peerUid,
  isCaller: true,
  mode: CallMode.values.byName('voip'),
);
const _manualInProgress = CallInProgress(
  roomId: _roomId,
  peerUid: _peerUid,
  isCaller: true,
  mode: CallMode.manual,
);

class _FakeSystemCallService implements SystemCallService {
  _FakeSystemCallService(this._log, {this.leftovers = const []});
  final List<String> _log;
  final List<LeftoverCall> leftovers;
  final controller = StreamController<SystemCallEvent>.broadcast(sync: true);

  @override
  Stream<SystemCallEvent> get events => controller.stream;

  @override
  Future<List<LeftoverCall>> leftoverCalls() async => leftovers;

  @override
  Future<void> handleMessage(CallMessage message) async {}

  @override
  Future<void> start({
    required String roomId,
    required String peerName,
  }) async => _log.add('start($roomId, $peerName)');

  @override
  Future<void> markConnected(String roomId) async =>
      _log.add('markConnected($roomId)');

  @override
  Future<void> stop(String roomId) async => _log.add('stop($roomId)');
}

class _FakeSignalingClient implements SignalingClient {
  _FakeSignalingClient(this._log);
  final List<String> _log;

  int acceptStatusCode = 200;
  int holdStatusCode = 200;

  @override
  Future<SignalingApiResult> acceptCall({required String roomId}) async {
    _log.add('acceptCall($roomId)');
    return SignalingApiResult(
      statusCode: acceptStatusCode,
      body: const {'iceServers': <Map<String, dynamic>>[]},
    );
  }

  @override
  Future<SignalingApiResult> setOnHold({
    required String roomId,
    required bool isOnHold,
  }) async {
    _log.add(isOnHold ? 'hold($roomId)' : 'unhold($roomId)');
    return SignalingApiResult(statusCode: holdStatusCode, body: const {});
  }

  @override
  Future<SignalingApiResult> endCall({
    required String roomId,
    bool onlyWhileCalling = false,
  }) async {
    _log.add(onlyWhileCalling ? 'decline($roomId)' : 'endCall($roomId)');
    return SignalingApiResult(statusCode: 200, body: const {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConnectionNotifier extends CallConnectionNotifier {
  _FakeConnectionNotifier(super.args, this._log);
  final List<String> _log;

  @override
  CallConnectionState build() {
    ref.onDispose(() => _log.add('releaseConnection'));
    return const CallConnectionState(sdp: SdpWaitingForPeer());
  }

  void connect() => _setStatus(PeerConnectionStatus.connected);

  void disconnect() => _setStatus(PeerConnectionStatus.disconnected);

  void _setStatus(PeerConnectionStatus status) =>
      state = state.copyWith(ice: IceNegotiationState(status: status));
}

class _UiStateNotifier extends Notifier<CallUiState> {
  @override
  CallUiState build() => const CallIdle();
  void set(CallUiState value) => state = value;
}

final _uiStateProvider = NotifierProvider<_UiStateNotifier, CallUiState>(
  _UiStateNotifier.new,
);

void main() {
  late List<String> log;
  late _FakeSystemCallService service;
  late StreamController<int?> peerDisconnectedAt;
  late _FakeConnectionNotifier connection;
  late _FakeSignalingClient signalingClient;

  // ウィジェットを使わず、main()と同じくコンテナから直接監視する。
  void run(
    void Function(FakeAsync async, void Function(CallUiState) show) body,
  ) {
    fakeAsync((async) {
      log = [];
      service = _FakeSystemCallService(log);
      peerDisconnectedAt = StreamController();
      signalingClient = _FakeSignalingClient(log);
      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith((ref) => const Stream.empty()),
          callUiStateProvider.overrideWith(
            (ref) => ref.watch(_uiStateProvider),
          ),
          systemCallServiceProvider.overrideWithValue(service),
          signalingClientProvider.overrideWithValue(signalingClient),
          disconnectedAtProvider(
            _peer,
          ).overrideWith((ref) => peerDisconnectedAt.stream),
          callConnectionProvider(_args).overrideWith(
            () => connection = _FakeConnectionNotifier(_args, log),
          ),
        ],
      );
      container.listen(callCoordinatorProvider, (_, _) {});
      body(async, (state) {
        container.read(_uiStateProvider.notifier).set(state);
        async.elapse(const Duration(milliseconds: 1));
      });
      container.dispose();
      async.flushMicrotasks();
    });
  }

  test('VoIPの発信から終了まで、通話中のサービスを1回だけ開始して止める', () {
    run((async, show) {
      show(_voipRinging);
      expect(log, ['start(room, peer)']);

      show(_voipInProgress);
      connection.connect();
      async.elapse(const Duration(milliseconds: 1));
      expect(log, ['start(room, peer)', 'markConnected(room)']);

      show(const CallIdle());
      expect(
        log.sublist(2),
        unorderedEquals(['stop(room)', 'releaseConnection']),
      );
    });
  });

  test('通話中につなぎ直しても、接続をOSに伝えるのは最初の1回だけにする', () {
    run((async, show) {
      show(_voipInProgress);
      connection.connect();
      async.flushMicrotasks();
      connection.disconnect();
      show(_updatedVoipInProgress());
      connection.connect();
      async.flushMicrotasks();
      expect(log, ['start(room, peer)', 'markConnected(room)']);
    });
  });

  test('通知から終了すると、終了APIを呼ぶ', () {
    run((async, show) {
      show(_voipInProgress);
      service.controller.add(const SystemCallEnded('other-room'));
      async.flushMicrotasks();
      expect(log, isNot(contains(startsWith('endCall'))));

      service.controller.add(const SystemCallEnded(_roomId));
      async.flushMicrotasks();
      expect(log.last, 'endCall(room)');
    });
  });

  test('アプリ側から終了した場合は、サービスの終了通知で終了APIを呼び直さない', () {
    run((async, show) {
      show(_voipInProgress);
      show(const CallIdle());
      service.controller.add(const SystemCallEnded(_roomId));
      async.flushMicrotasks();
      expect(log, isNot(contains('endCall(room)')));
    });
  });

  group('OSによる保留と再開', () {
    void changeHold(FakeAsync async, {required bool isOnHold}) {
      service.controller.add(
        SystemCallHoldChanged(_roomId, isOnHold: isOnHold),
      );
      async.flushMicrotasks();
    }

    test('音声を止め、相手に伝える', () {
      run((async, show) {
        show(_voipInProgress);
        log.clear();
        changeHold(async, isOnHold: true);
        expect(connection.state.isOnHold, isTrue);
        expect(log, ['hold(room)']);

        // 保留の間に通話の記録が更新されても、再開を伝えられる。
        show(_updatedVoipInProgress());
        changeHold(async, isOnHold: false);
        expect(connection.state.isOnHold, isFalse);
        expect(log, ['hold(room)', 'unhold(room)']);
      });
    });

    test('他の通話の保留には反応しない', () {
      run((async, show) {
        show(_voipInProgress);
        log.clear();
        service.controller.add(
          const SystemCallHoldChanged('other-room', isOnHold: true),
        );
        async.flushMicrotasks();
        expect(connection.state.isOnHold, isFalse);
        expect(log, isEmpty);
      });
    });

    test('相手に伝えられなければ、間隔を空けて伝え直す', () {
      run((async, show) {
        show(_voipInProgress);
        log.clear();
        signalingClient.holdStatusCode = 500;
        changeHold(async, isOnHold: true);
        async.elapse(sendRetryInterval);
        expect(log, ['hold(room)', 'hold(room)']);

        signalingClient.holdStatusCode = 200;
        async.elapse(sendRetryInterval * 2);
        expect(log, ['hold(room)', 'hold(room)', 'hold(room)']);
      });
    });

    test('保留が伝わったか分からないまま再開した場合は、再開だけを伝える', () {
      run((async, show) {
        show(_voipInProgress);
        log.clear();
        signalingClient.holdStatusCode = 500;
        changeHold(async, isOnHold: true);
        signalingClient.holdStatusCode = 200;
        changeHold(async, isOnHold: false);
        async.elapse(sendRetryInterval * 2);
        expect(log, ['hold(room)', 'unhold(room)']);
      });
    });
  });

  test('相手の切断が続くと、終了APIを呼ぶ', () {
    run((async, show) {
      show(_voipInProgress);
      peerDisconnectedAt.add(1);
      async.elapse(peerLostGracePeriod);
      expect(log.last, 'endCall(room)');
    });
  });

  test('VoIPの発信に応答がなければ、終了APIを呼ぶ', () {
    run((async, show) {
      show(_voipRinging);
      async.elapse(ringingTimeout);
      expect(log.last, 'endCall(room)');
    });
  });

  group('着信画面と起動時の処理', () {
    late _FakeSignalingClient client;

    ProviderContainer createContainer({
      List<LeftoverCall> leftovers = const [],
      bool canUseMicrophone = true,
    }) {
      log = [];
      service = _FakeSystemCallService(log, leftovers: leftovers);
      client = _FakeSignalingClient(log);
      final container = ProviderContainer.test(
        overrides: [
          systemCallServiceProvider.overrideWithValue(service),
          signalingClientProvider.overrideWithValue(client),
          callPermissionsRequesterProvider.overrideWithValue(
            () async => canUseMicrophone,
          ),
        ],
      );
      container.listen(currentCallProvider, (_, _) {});
      container.listen(systemCallEventsProvider, (_, _) {});
      return container;
    }

    test('着信画面で応答すると、応答APIを呼んで通話を始める', () async {
      final container = createContainer();
      service.controller.add(const SystemCallAccepted(_roomId));
      await pumpEventQueue();
      expect(log, ['acceptCall(room)']);
      expect(container.read(currentCallProvider)?.roomId, _roomId);
    });

    test('別の端末で先に応答していた場合は、サービスを止め、通話は切らない', () async {
      final container = createContainer();
      client.acceptStatusCode = 409;
      service.controller.add(const SystemCallAccepted(_roomId));
      await pumpEventQueue();
      expect(log, ['acceptCall(room)', 'stop(room)']);
      expect(container.read(currentCallProvider), isNull);
    });

    test('マイクを使えない場合は、応答せずに拒否する', () async {
      final container = createContainer(canUseMicrophone: false);
      service.controller.add(const SystemCallAccepted(_roomId));
      await pumpEventQueue();
      expect(log, ['decline(room)', 'stop(room)']);
      expect(container.read(currentCallProvider), isNull);
    });

    test('着信画面で拒否すると、呼び出し中の場合だけ終了するAPIを呼ぶ', () async {
      createContainer();
      service.controller.add(const SystemCallDeclined(_roomId));
      await pumpEventQueue();
      expect(log, ['decline(room)']);
    });

    test('アプリの終了中に応答した着信は、起動時に応答の処理をする', () async {
      final container = createContainer(
        leftovers: [(roomId: _roomId, isIncoming: true, isAccepted: true)],
      );
      await resumeLeftoverCalls(container);
      expect(log, ['acceptCall(room)']);
      expect(container.read(currentCallProvider)?.roomId, _roomId);
    });

    test('起動時にまだ鳴っている着信には、何もしない', () async {
      final container = createContainer(
        leftovers: [(roomId: _roomId, isIncoming: true, isAccepted: false)],
      );
      await resumeLeftoverCalls(container);
      expect(log, isEmpty);
    });

    test('前回終わらせられなかった発信は、端末とサーバーの両方で終わらせる', () async {
      final container = createContainer(
        leftovers: [(roomId: _roomId, isIncoming: false, isAccepted: true)],
      );
      await resumeLeftoverCalls(container);
      expect(log, ['stop(room)', 'endCall(room)']);
    });
  });

  test('手動の通話では、サービスを動かさず接続だけを保つ', () {
    run((async, show) {
      show(_manualInProgress);
      expect(log, isEmpty);
      show(const CallIdle());
      expect(log, ['releaseConnection']);
    });
  });
}
