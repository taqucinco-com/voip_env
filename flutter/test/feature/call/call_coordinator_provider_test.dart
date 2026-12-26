import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_connection_state.dart';
import 'package:voip_env/feature/call/call_coordinator_provider.dart';
import 'package:voip_env/feature/call/call_presence_provider.dart';
import 'package:voip_env/feature/call/call_record.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/call_ui_state.dart';
import 'package:voip_env/feature/call/ongoing_call_service.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/ringing_timeout_provider.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';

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
const _manualInProgress = CallInProgress(
  roomId: _roomId,
  peerUid: _peerUid,
  isCaller: true,
  mode: CallMode.manual,
);

class _FakeOngoingCallService implements OngoingCallService {
  _FakeOngoingCallService(this._log);
  final List<String> _log;
  final requests = StreamController<String>.broadcast(sync: true);

  @override
  Future<List<String>> takeStaleCalls() async {
    _log.add('takeStaleCalls');
    return const ['stale-1', 'stale-2'];
  }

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

  @override
  Stream<String> get endRequests => requests.stream;
}

class _FakeSignalingClient implements SignalingClient {
  _FakeSignalingClient(this._log);
  final List<String> _log;

  @override
  Future<SignalingApiResult> endCall({required String roomId}) async {
    _log.add('endCall($roomId)');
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

  void connect() => state = state.copyWith(
    ice: const IceNegotiationState(status: PeerConnectionStatus.connected),
  );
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
  late _FakeOngoingCallService service;
  late StreamController<int?> peerDisconnectedAt;
  late _FakeConnectionNotifier connection;

  // ウィジェットを使わず、main()と同じくコンテナから直接監視する。
  void run(
    void Function(FakeAsync async, void Function(CallUiState) show) body,
  ) {
    fakeAsync((async) {
      log = [];
      service = _FakeOngoingCallService(log);
      peerDisconnectedAt = StreamController();
      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith((ref) => const Stream.empty()),
          callUiStateProvider.overrideWith(
            (ref) => ref.watch(_uiStateProvider),
          ),
          ongoingCallServiceProvider.overrideWithValue(service),
          signalingClientProvider.overrideWithValue(_FakeSignalingClient(log)),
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

  test('通知から終了すると、終了APIを呼ぶ', () {
    run((async, show) {
      show(_voipInProgress);
      service.requests.add('other-room');
      async.flushMicrotasks();
      expect(log, isNot(contains(startsWith('endCall'))));

      service.requests.add(_roomId);
      async.flushMicrotasks();
      expect(log.last, 'endCall(room)');
    });
  });

  test('アプリ側から終了した場合は、サービスの終了通知で終了APIを呼び直さない', () {
    run((async, show) {
      show(_voipInProgress);
      show(const CallIdle());
      service.requests.add(_roomId);
      async.flushMicrotasks();
      expect(log, isNot(contains('endCall(room)')));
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

  test('起動時に、前回終わらせられなかった通話をサーバーでも終わらせる', () async {
    final log = <String>[];
    final container = ProviderContainer.test(
      overrides: [
        ongoingCallServiceProvider.overrideWithValue(
          _FakeOngoingCallService(log),
        ),
        signalingClientProvider.overrideWithValue(_FakeSignalingClient(log)),
      ],
    );
    await endStaleCalls(container);
    expect(log, ['takeStaleCalls', 'endCall(stale-1)', 'endCall(stale-2)']);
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
