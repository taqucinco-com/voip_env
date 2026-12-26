import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_negotiation.dart';
import 'package:voip_env/feature/call/call_negotiation_provider.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/sdp_negotiation_provider.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';

const _roomId = 'room';
const _callerArgs = (roomId: _roomId, isCaller: true);
const _calleeArgs = (roomId: _roomId, isCaller: false);

class _FakePeerSession implements PeerSession {
  _FakePeerSession(this._log);
  final List<String> _log;

  @override
  Future<String> createOffer() async {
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SdpMessage _message(String sdp) => SdpMessage(sdp: sdp, createdAt: 0);

void main() {
  late List<String> log;
  late _FakeSignalingClient signalingClient;
  late StreamController<SdpMessage?> offers;
  late StreamController<SdpMessage?> answers;
  late PeerSessionFactory openSession;

  setUp(() {
    log = [];
    signalingClient = _FakeSignalingClient(log);
    offers = StreamController();
    answers = StreamController();
    openSession = () async => _FakePeerSession(log);
  });

  ProviderContainer createContainer() {
    final container = ProviderContainer.test(
      overrides: [
        peerSessionFactoryProvider.overrideWithValue(() => openSession()),
        signalingClientProvider.overrideWithValue(signalingClient),
        callOfferProvider(_roomId).overrideWith((ref) => offers.stream),
        callAnswerProvider(_roomId).overrideWith((ref) => answers.stream),
      ],
    );
    return container;
  }

  // 自分のSDPを送信するボタンを押す操作に相当する。
  Future<void> send(ProviderContainer container, SdpNegotiationArgs args) =>
      container.read(sdpNegotiationProvider(args).notifier).send();

  test('発信側はsend()でOfferを送り、Answerを適用するとstableになる', () async {
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_callerArgs),
      (_, _) {},
    );
    answers.add(null);
    await pumpEventQueue();
    expect(subscription.read(), isA<SdpReadyToSend>());
    expect(log, isEmpty);

    await send(container, _callerArgs);
    expect(subscription.read(), isA<SdpWaitingForPeer>());
    expect(log, ['createOffer', 'submitOffer(offer-sdp)']);

    answers.add(_message('peer-answer'));
    await pumpEventQueue();
    expect(subscription.read(), isA<SdpStable>());
    expect(log.last, 'applyAnswer(peer-answer)');
  });

  test('着信側はOfferを受け取った後にsend()でAnswerを送る', () async {
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_calleeArgs),
      (_, _) {},
    );
    offers.add(null);
    await pumpEventQueue();
    expect(subscription.read(), isA<SdpWaitingForPeer>());

    offers.add(_message('peer-offer'));
    await pumpEventQueue();
    expect(subscription.read(), isA<SdpReadyToSend>());
    expect(log, isEmpty);

    await send(container, _calleeArgs);
    expect(subscription.read(), isA<SdpStable>());
    expect(log, ['createAnswer(peer-offer)', 'submitAnswer(answer-sdp)']);
  });

  test('着信側はOfferを受け取る前にsend()を呼んでも何も送らない', () async {
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_calleeArgs),
      (_, _) {},
    );
    await send(container, _calleeArgs);

    expect(subscription.read(), isA<SdpWaitingForPeer>());
    expect(log, isEmpty);
  });

  test('send()を続けて呼んでも1回だけ送る', () async {
    final container = createContainer();
    container.listen(sdpNegotiationProvider(_callerArgs), (_, _) {});
    await Future.wait([
      send(container, _callerArgs),
      send(container, _callerArgs),
    ]);

    expect(log, ['createOffer', 'submitOffer(offer-sdp)']);
  });

  test('Answerの送信後にOfferが再度通知されても状態は変わらない', () async {
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_calleeArgs),
      (_, _) {},
    );
    offers.add(_message('peer-offer'));
    await pumpEventQueue();
    await send(container, _calleeArgs);
    offers.add(_message('peer-offer'));
    await pumpEventQueue();

    expect(subscription.read(), isA<SdpStable>());
  });

  test('マイクを使えない場合は失敗になり、Offerを送らない', () async {
    openSession = () async => throw Exception('permission denied');
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_callerArgs),
      (_, _) {},
    );
    await send(container, _callerArgs);

    expect(subscription.read(), isA<SdpFailed>());
    expect(log, isEmpty);
  });

  test('APIがエラーを返した場合は失敗になり、マイクと接続を解放する', () async {
    signalingClient.statusCode = 403;
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_callerArgs),
      (_, _) {},
    );
    await send(container, _callerArgs);

    expect(subscription.read(), isA<SdpFailed>());
    expect(log.last, 'dispose');
  });

  test('通話が終わるとマイクと接続を解放する', () async {
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_callerArgs),
      (_, _) {},
    );
    await send(container, _callerArgs);
    subscription.close();
    await pumpEventQueue();

    expect(log.last, 'dispose');
  });

  test('マイクの準備中に通話が終わった場合も解放し、Offerを送らない', () async {
    final microphone = Completer<PeerSession>();
    openSession = () => microphone.future;
    final container = createContainer();
    final subscription = container.listen(
      sdpNegotiationProvider(_callerArgs),
      (_, _) {},
    );
    final sending = send(container, _callerArgs);
    await pumpEventQueue();
    subscription.close();
    await pumpEventQueue();
    microphone.complete(_FakePeerSession(log));
    await sending;

    expect(log, ['dispose']);
  });
}
