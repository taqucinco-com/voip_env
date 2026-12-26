import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/auto_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_connection_state.dart';
import 'package:voip_env/feature/call/call_negotiation.dart';
import 'package:voip_env/feature/call/call_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_record.dart';
import 'package:voip_env/feature/call/call_record_provider.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';

const _roomId = 'room';
const _caller = (roomId: _roomId, isCaller: true);
const _callee = (roomId: _roomId, isCaller: false);
const _iceServers = [
  {'urls': 'stun:example.invalid'},
];

class _FakePeerSession implements PeerSession {
  _FakePeerSession(this._log);
  final List<String> _log;
  int _restartCount = 0;
  bool? microphoneMuted;
  bool? speakerOn;
  bool? peerAudioMuted;

  final localCandidatesController = StreamController<PeerIceCandidate>();
  final statusesController = StreamController<PeerConnectionStatus>();

  @override
  Stream<PeerIceCandidate> get localCandidates =>
      localCandidatesController.stream;

  @override
  Stream<PeerConnectionStatus> get statuses => statusesController.stream;

  void find(String candidate) => localCandidatesController.add((
    candidate: candidate,
    sdpMid: '0',
    sdpMLineIndex: 0,
  ));

  @override
  Future<String> createOffer({bool restartsIce = false}) async {
    if (restartsIce) {
      _restartCount++;
      _log.add('restartIce');
      return 'restart-offer-sdp-$_restartCount';
    }
    _log.add('createOffer');
    return 'offer-sdp';
  }

  @override
  Future<String> createAnswer({required String offerSdp}) async {
    _log.add('createAnswer($offerSdp)');
    return 'answer-sdp';
  }

  @override
  Future<void> applyAnswer({required String answerSdp}) async {
    _log.add('applyAnswer($answerSdp)');
  }

  @override
  Future<void> addRemoteCandidate(PeerIceCandidate candidate) async {
    _log.add('addRemoteCandidate(${candidate.candidate})');
    if (candidate.candidate == 'broken') {
      throw Exception('invalid candidate');
    }
  }

  @override
  void setMicrophoneMuted(bool isMuted) => microphoneMuted = isMuted;

  @override
  Future<void> setPeerAudioMuted(bool isMuted) async =>
      peerAudioMuted = isMuted;

  @override
  Future<void> setSpeakerOn(bool isOn) async => speakerOn = isOn;

  @override
  Future<void> dispose() async => _log.add('dispose');
}

class _FakeSignalingClient implements SignalingClient {
  _FakeSignalingClient(this._log);
  final List<String> _log;
  int statusCode = 200;

  Future<SignalingApiResult> _record(String entry) async {
    _log.add(entry);
    return SignalingApiResult(statusCode: statusCode, body: const {});
  }

  @override
  Future<SignalingApiResult> submitOffer({
    required String roomId,
    required String sdp,
  }) => _record('submitOffer($sdp)');

  @override
  Future<SignalingApiResult> submitAnswer({
    required String roomId,
    required String sdp,
  }) => _record('submitAnswer($sdp)');

  @override
  Future<SignalingApiResult> submitIceCandidate({
    required String roomId,
    required String candidate,
    String? sdpMid,
    int? sdpMLineIndex,
  }) => _record('submitIceCandidate($candidate)');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SdpMessage _message(String sdp) => SdpMessage(sdp: sdp, createdAt: 0);

List<IceCandidateEntry> _entries(List<String> candidates) => [
  for (final candidate in candidates)
    IceCandidateEntry(
      candidate: candidate,
      sdpMid: '0',
      sdpMLineIndex: 0,
      createdAt: 0,
    ),
];

void main() {
  late List<String> log;
  late _FakeSignalingClient signalingClient;
  late _FakePeerSession session;
  late IceServers? openedWith;
  late StreamController<CallRecord?> records;
  late StreamController<SdpMessage?> offers;
  late StreamController<SdpMessage?> answers;
  late StreamController<List<IceCandidateEntry>> callerCandidates;
  late StreamController<List<IceCandidateEntry>> calleeCandidates;
  late PeerSessionFactory openSession;

  setUp(() {
    log = [];
    signalingClient = _FakeSignalingClient(log);
    session = _FakePeerSession(log);
    openedWith = null;
    records = StreamController();
    offers = StreamController();
    answers = StreamController();
    callerCandidates = StreamController();
    calleeCandidates = StreamController();
    openSession = (iceServers) async {
      openedWith = iceServers;
      return session;
    };
  });

  // 通話中の画面が接続を監視している状態を作る。
  (ProviderContainer, ProviderSubscription<CallConnectionState>) connect(
    CallConnectionArgs args,
  ) {
    final container = ProviderContainer.test(
      overrides: [
        peerSessionFactoryProvider.overrideWithValue(
          (iceServers) => openSession(iceServers),
        ),
        signalingClientProvider.overrideWithValue(signalingClient),
        callRecordProvider(_roomId).overrideWith((ref) => records.stream),
        callOfferProvider(_roomId).overrideWith((ref) => offers.stream),
        callAnswerProvider(_roomId).overrideWith((ref) => answers.stream),
        iceCandidatesProvider((
          roomId: _roomId,
          side: 'caller',
        )).overrideWith((ref) => callerCandidates.stream),
        iceCandidatesProvider((
          roomId: _roomId,
          side: 'callee',
        )).overrideWith((ref) => calleeCandidates.stream),
      ],
    );
    container.listen(currentCallProvider, (_, _) {});
    container
        .read(currentCallProvider.notifier)
        .track(roomId: _roomId, iceServers: _iceServers);
    return (
      container,
      container.listen(callConnectionProvider(args), (_, _) {}),
    );
  }

  Future<void> sendSdp(ProviderContainer container, CallConnectionArgs args) =>
      container.read(callConnectionProvider(args).notifier).sendSdp();

  Future<void> sendIceCandidates(
    ProviderContainer container,
    CallConnectionArgs args,
  ) =>
      container.read(callConnectionProvider(args).notifier).sendIceCandidates();

  group('SDP', () {
    test('発信側はsendSdp()でOfferを送り、Answerを適用するとstableになる', () async {
      final (container, connection) = connect(_caller);
      answers.add(null);
      await pumpEventQueue();
      expect(connection.read().sdp, isA<SdpReadyToSend>());
      expect(log, isEmpty);

      await sendSdp(container, _caller);
      expect(connection.read().sdp, isA<SdpWaitingForPeer>());
      expect(log, ['createOffer', 'submitOffer(offer-sdp)']);
      expect(openedWith, _iceServers);

      answers.add(_message('peer-answer'));
      await pumpEventQueue();
      expect(connection.read().sdp, isA<SdpStable>());
      expect(log.last, 'applyAnswer(peer-answer)');
    });

    test('着信側はOfferを受け取った後にsendSdp()でAnswerを送る', () async {
      final (container, connection) = connect(_callee);
      offers.add(null);
      await pumpEventQueue();
      expect(connection.read().sdp, isA<SdpWaitingForPeer>());

      offers.add(_message('peer-offer'));
      await pumpEventQueue();
      expect(connection.read().sdp, isA<SdpReadyToSend>());
      expect(log, isEmpty);

      await sendSdp(container, _callee);
      expect(connection.read().sdp, isA<SdpStable>());
      expect(log, ['createAnswer(peer-offer)', 'submitAnswer(answer-sdp)']);
    });

    test('着信側はOfferを受け取る前にsendSdp()を呼んでも何も送らない', () async {
      final (container, connection) = connect(_callee);
      await sendSdp(container, _callee);

      expect(connection.read().sdp, isA<SdpWaitingForPeer>());
      expect(log, isEmpty);
    });

    test('sendSdp()を続けて呼んでも1回だけ送る', () async {
      final (container, _) = connect(_caller);
      await Future.wait([
        sendSdp(container, _caller),
        sendSdp(container, _caller),
      ]);

      expect(log, ['createOffer', 'submitOffer(offer-sdp)']);
    });

    test('Answerの送信後にOfferが再度通知されても状態は変わらない', () async {
      final (container, connection) = connect(_callee);
      offers.add(_message('peer-offer'));
      await pumpEventQueue();
      await sendSdp(container, _callee);
      offers.add(_message('peer-offer'));
      await pumpEventQueue();

      expect(connection.read().sdp, isA<SdpStable>());
    });

    test('マイクを使えない場合は失敗になり、Offerを送らない', () async {
      openSession = (_) async => throw Exception('permission denied');
      final (container, connection) = connect(_caller);
      await sendSdp(container, _caller);

      expect(connection.read().sdp, isA<SdpFailed>());
      expect(log, isEmpty);
    });

    test('APIがエラーを返した場合は失敗になり、マイクと接続を解放する', () async {
      signalingClient.statusCode = 403;
      final (container, connection) = connect(_caller);
      await sendSdp(container, _caller);

      expect(connection.read().sdp, isA<SdpFailed>());
      expect(log.last, 'dispose');
    });
  });

  group('ICE candidateの送信', () {
    test('ボタンを押すまで送らず、押すと見つかった順にまとめて送る', () async {
      final (container, connection) = connect(_caller);
      await sendSdp(container, _caller);
      session
        ..find('a')
        ..find('b');
      await pumpEventQueue();
      expect(connection.read().ice.foundCount, 2);
      expect(connection.read().ice.canSend, isTrue);
      expect(log.where((entry) => entry.startsWith('submitIce')), isEmpty);

      await sendIceCandidates(container, _caller);
      expect(log.sublist(2), [
        'submitIceCandidate(a)',
        'submitIceCandidate(b)',
      ]);
      expect(connection.read().ice.sentCount, 2);
      expect(connection.read().ice.canSend, isFalse);
    });

    test('ボタンを押した後に見つかった候補は自動で送る', () async {
      final (container, connection) = connect(_caller);
      await sendSdp(container, _caller);
      session.find('a');
      await pumpEventQueue();
      await sendIceCandidates(container, _caller);
      session
        ..find('b')
        ..find('c');
      await pumpEventQueue();

      expect(log.sublist(2), [
        'submitIceCandidate(a)',
        'submitIceCandidate(b)',
        'submitIceCandidate(c)',
      ]);
      expect(connection.read().ice.sentCount, 3);
    });

    test('送信に失敗した場合は、残りの候補を送り直せる', () async {
      final (container, connection) = connect(_caller);
      await sendSdp(container, _caller);
      session.find('a');
      await pumpEventQueue();
      signalingClient.statusCode = 500;
      await sendIceCandidates(container, _caller);
      expect(connection.read().ice.sendError, isNotNull);
      expect(connection.read().ice.sentCount, 0);
      expect(connection.read().ice.canSend, isTrue);

      signalingClient.statusCode = 200;
      await sendIceCandidates(container, _caller);
      expect(connection.read().ice.sendError, isNull);
      expect(connection.read().ice.sentCount, 1);
    });
  });

  group('ICE candidateの受信', () {
    test('発信側は、Answerより先に届いた候補をAnswerの適用後に追加する', () async {
      final (container, _) = connect(_caller);
      await sendSdp(container, _caller);
      calleeCandidates.add(_entries(['x']));
      await pumpEventQueue();
      expect(log.where((entry) => entry.startsWith('addRemote')), isEmpty);

      answers.add(_message('peer-answer'));
      await pumpEventQueue();
      expect(log.sublist(2), [
        'applyAnswer(peer-answer)',
        'addRemoteCandidate(x)',
      ]);
    });

    test('着信側は、Answerを送る前に届いた候補をOfferの適用後に追加する', () async {
      final (container, _) = connect(_callee);
      offers.add(_message('peer-offer'));
      callerCandidates.add(_entries(['x']));
      await pumpEventQueue();
      expect(log, isEmpty);

      await sendSdp(container, _callee);
      expect(log.take(2), [
        'createAnswer(peer-offer)',
        'addRemoteCandidate(x)',
      ]);
    });

    test('候補の一覧が増えても、追加済みの候補は追加し直さない', () async {
      final (container, _) = connect(_callee);
      offers.add(_message('peer-offer'));
      await pumpEventQueue();
      await sendSdp(container, _callee);
      callerCandidates.add(_entries(['x']));
      await pumpEventQueue();
      callerCandidates.add(_entries(['x', 'y']));
      await pumpEventQueue();

      expect(log.where((entry) => entry.startsWith('addRemote')), [
        'addRemoteCandidate(x)',
        'addRemoteCandidate(y)',
      ]);
    });

    test('使えない候補があっても、残りの候補を追加する', () async {
      final (container, connection) = connect(_callee);
      offers.add(_message('peer-offer'));
      await pumpEventQueue();
      await sendSdp(container, _callee);
      callerCandidates.add(_entries(['broken', 'y']));
      await pumpEventQueue();

      expect(log.last, 'addRemoteCandidate(y)');
      expect(connection.read().sdp, isA<SdpStable>());
    });

    test('自分の側の候補は追加しない', () async {
      final (container, _) = connect(_callee);
      offers.add(_message('peer-offer'));
      await pumpEventQueue();
      await sendSdp(container, _callee);
      calleeCandidates.add(_entries(['mine']));
      await pumpEventQueue();

      expect(log.where((entry) => entry.startsWith('addRemote')), isEmpty);
    });
  });

  group('自動の交換', () {
    test('発信側は、操作なしでOfferと候補を送り、Answerを適用する', () async {
      final (container, connection) = connect(_caller);
      container.listen(autoNegotiationProvider(_caller), (_, _) {});
      await pumpEventQueue();
      expect(log, ['createOffer', 'submitOffer(offer-sdp)']);

      session.find('a');
      await pumpEventQueue();
      expect(log.last, 'submitIceCandidate(a)');

      answers.add(_message('peer-answer'));
      calleeCandidates.add(_entries(['x']));
      await pumpEventQueue();
      expect(connection.read().sdp, isA<SdpStable>());
      expect(log.last, 'addRemoteCandidate(x)');
    });

    test('着信側は、Offerが届くと操作なしでAnswerと候補を送る', () async {
      final (container, connection) = connect(_callee);
      container.listen(autoNegotiationProvider(_callee), (_, _) {});
      await pumpEventQueue();
      expect(log, isEmpty);

      offers.add(_message('peer-offer'));
      await pumpEventQueue();
      session.find('a');
      await pumpEventQueue();
      expect(connection.read().sdp, isA<SdpStable>());
      expect(log, [
        'createAnswer(peer-offer)',
        'submitAnswer(answer-sdp)',
        'submitIceCandidate(a)',
      ]);
    });

    test('候補の送信に失敗した場合は、間隔を空けて送り直す', () {
      fakeAsync((async) {
        final (container, connection) = connect(_caller);
        container.listen(autoNegotiationProvider(_caller), (_, _) {});
        async.flushMicrotasks();
        signalingClient.statusCode = 500;
        session.find('a');
        async.elapse(sendRetryInterval - const Duration(milliseconds: 1));
        int sendCount() =>
            log.where((entry) => entry == 'submitIceCandidate(a)').length;
        expect(sendCount(), 1);

        signalingClient.statusCode = 200;
        async.elapse(const Duration(milliseconds: 1));
        expect(sendCount(), 2);
        expect(connection.read().ice.sentCount, 1);
        container.dispose();
        async.flushMicrotasks();
      });
    });
  });

  group('通信経路の探し直し', () {
    // 発信側で、通話がつながった状態にする。
    ProviderSubscription<CallConnectionState> connectCaller(FakeAsync async) {
      final (container, connection) = connect(_caller);
      container.listen(autoNegotiationProvider(_caller), (_, _) {});
      async.flushMicrotasks();
      answers.add(_message('peer-answer'));
      session.statusesController.add(PeerConnectionStatus.connected);
      async.flushMicrotasks();
      expect(connection.read().sdp, isA<SdpStable>());
      log.clear();
      return connection;
    }

    void lose(FakeAsync async) {
      session.statusesController.add(PeerConnectionStatus.disconnected);
      async.elapse(iceRestartDelay);
    }

    test('途切れたまま戻らなければ、同じ接続のままOfferを送り直し、新しいAnswerを適用する', () {
      fakeAsync((async) {
        final connection = connectCaller(async);
        lose(async);
        expect(log, ['restartIce', 'submitOffer(restart-offer-sdp-1)']);
        expect(connection.read().sdp, isA<SdpWaitingForPeer>());

        // 前回のAnswerが再度通知されても、適用しない。
        answers.add(_message('peer-answer'));
        async.flushMicrotasks();
        expect(connection.read().sdp, isA<SdpWaitingForPeer>());

        answers.add(_message('peer-answer-2'));
        async.flushMicrotasks();
        expect(log.last, 'applyAnswer(peer-answer-2)');
        expect(connection.read().sdp, isA<SdpStable>());
      });
    });

    test('すぐに戻った場合は、何も送らない', () {
      fakeAsync((async) {
        connectCaller(async);
        session.statusesController.add(PeerConnectionStatus.disconnected);
        async.elapse(iceRestartDelay - const Duration(milliseconds: 1));
        session.statusesController.add(PeerConnectionStatus.connected);
        async.elapse(iceRestartDelay);
        expect(log, isEmpty);
      });
    });

    test('Answerを待つ間は、途切れたままでも次のOfferを送らない', () {
      fakeAsync((async) {
        connectCaller(async);
        lose(async);
        session.statusesController.add(PeerConnectionStatus.failed);
        async.elapse(const Duration(minutes: 1));
        expect(log, ['restartIce', 'submitOffer(restart-offer-sdp-1)']);
      });
    });

    test('探し直してもつながらなければ、もう一度探し直す', () {
      fakeAsync((async) {
        connectCaller(async);
        lose(async);
        answers.add(_message('peer-answer-2'));
        async.flushMicrotasks();
        log.clear();
        async.elapse(iceRestartDelay);
        expect(log, ['restartIce', 'submitOffer(restart-offer-sdp-2)']);
      });
    });

    test('Offerを送れなければ、接続を保ったまま、間隔を空けて同じOfferを送り直す', () {
      fakeAsync((async) {
        final connection = connectCaller(async);
        signalingClient.statusCode = 500;
        lose(async);
        expect(log, ['restartIce', 'submitOffer(restart-offer-sdp-1)']);

        signalingClient.statusCode = 200;
        async.elapse(sendRetryInterval);
        expect(log.sublist(2), ['submitOffer(restart-offer-sdp-1)']);
        expect(connection.read().sdp, isA<SdpWaitingForPeer>());
      });
    });

    test('着信側は、自分からは探し直さず、届いたOfferにAnswerを返す', () {
      fakeAsync((async) {
        final (container, connection) = connect(_callee);
        container.listen(autoNegotiationProvider(_callee), (_, _) {});
        offers.add(_message('peer-offer'));
        async.flushMicrotasks();
        session.statusesController.add(PeerConnectionStatus.connected);
        async.flushMicrotasks();
        log.clear();

        lose(async);
        expect(log, isEmpty);

        offers.add(_message('peer-offer-2'));
        async.flushMicrotasks();
        expect(log, ['createAnswer(peer-offer-2)', 'submitAnswer(answer-sdp)']);
        expect(connection.read().sdp, isA<SdpStable>());
      });
    });
  });

  test('ミュートとスピーカーは、マイクを開く前の指定も反映する', () async {
    final (container, connection) = connect(_caller);
    final notifier = container.read(callConnectionProvider(_caller).notifier);
    notifier.toggleMicrophoneMuted();
    await notifier.toggleSpeaker();
    await sendSdp(container, _caller);
    expect(session.microphoneMuted, isTrue);
    expect(session.speakerOn, isTrue);

    notifier.toggleMicrophoneMuted();
    expect(session.microphoneMuted, isFalse);
    expect(connection.read().isMicrophoneMuted, isFalse);
  });

  test('保留の間は双方の声を止め、再開すると保留の前のミュートの状態に戻す', () async {
    final (container, connection) = connect(_caller);
    final notifier = container.read(callConnectionProvider(_caller).notifier);
    await sendSdp(container, _caller);

    notifier.setOnHold(true);
    expect(session.microphoneMuted, isTrue);
    expect(session.peerAudioMuted, isTrue);
    expect(connection.read().isMicrophoneMuted, isFalse);

    notifier.setOnHold(false);
    expect(session.microphoneMuted, isFalse);
    expect(session.peerAudioMuted, isFalse);

    // 保留の間にミュートを切り替えても、声は出さない。
    notifier
      ..setOnHold(true)
      ..toggleMicrophoneMuted()
      ..toggleMicrophoneMuted();
    expect(session.microphoneMuted, isTrue);

    notifier
      ..toggleMicrophoneMuted()
      ..setOnHold(false);
    expect(session.microphoneMuted, isTrue);
    expect(session.peerAudioMuted, isFalse);
  });

  test('接続の状態を反映する', () async {
    final (container, connection) = connect(_caller);
    await sendSdp(container, _caller);
    session.statusesController.add(PeerConnectionStatus.connected);
    await pumpEventQueue();

    expect(connection.read().ice.status, PeerConnectionStatus.connected);
  });

  test('通話が終わるとマイクと接続を解放し、以降の通知を無視する', () async {
    final (container, connection) = connect(_caller);
    await sendSdp(container, _caller);
    connection.close();
    await pumpEventQueue();
    session.find('late');
    await pumpEventQueue();

    expect(log.last, 'dispose');
  });

  test('監視が続いていても、通話の記録が終了になるとマイクと接続を解放する', () async {
    final (container, _) = connect(_caller);
    await sendSdp(container, _caller);
    records.add(const CallRecord(caller: 'a', callee: 'b', status: 'ended'));
    await pumpEventQueue();

    expect(log.last, 'dispose');
  });

  test('マイクの準備中に通話が終わった場合も解放し、Offerを送らない', () async {
    final microphone = Completer<PeerSession>();
    openSession = (_) => microphone.future;
    final (container, connection) = connect(_caller);
    final sending = sendSdp(container, _caller);
    await pumpEventQueue();
    connection.close();
    await pumpEventQueue();
    microphone.complete(session);
    await sending;

    expect(log, ['dispose']);
  });
}
