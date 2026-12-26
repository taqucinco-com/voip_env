import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_negotiation.dart';
import 'package:voip_env/feature/call/call_negotiation_provider.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';

typedef PeerSessionFactory = Future<PeerSession> Function();

final peerSessionFactoryProvider = Provider<PeerSessionFactory>(
  (ref) => WebRtcPeerSession.open,
);

typedef SdpNegotiationArgs = ({String roomId, bool isCaller});

// 1通話ぶんのOffer/Answerの交換を進める。送信はsend()の呼び出しで行い、受信は自動で処理する。
// 監視をやめると（通話の終了など）、マイクと接続を解放する。
//
// 発信側: send()でOfferを送信 → Answerを受信して適用
// 着信側: Offerを受信 → send()でOfferを適用し、Answerを送信
class SdpNegotiationNotifier extends Notifier<SdpNegotiationState> {
  SdpNegotiationNotifier(this._args);

  final SdpNegotiationArgs _args;
  PeerSession? _session;
  String? _peerOfferSdp;
  bool _hasHandledPeerSdp = false;

  @override
  SdpNegotiationState build() {
    ref.onDispose(_closeSession);

    if (_args.isCaller) {
      ref.listen(
        callAnswerProvider(_args.roomId),
        (_, next) => _onPeerSdp(next, _applyAnswer),
        fireImmediately: true,
      );
      return const SdpReadyToSend();
    }

    ref.listen(
      callOfferProvider(_args.roomId),
      (_, next) => _onPeerSdp(next, _receiveOffer),
      fireImmediately: true,
    );
    return const SdpWaitingForPeer();
  }

  // 自分のSDPを作成して相手に送る。送信できる状態でなければ何もしない。
  Future<void> send() async {
    if (state is! SdpReadyToSend) {
      return;
    }
    state = const SdpPreparing();
    await _run(_args.isCaller ? _sendOffer : _sendAnswer);
  }

  void _onPeerSdp(
    AsyncValue<SdpMessage?> next,
    Future<void> Function(String sdp) handle,
  ) {
    if (_hasHandledPeerSdp) {
      return;
    }
    switch (next) {
      case AsyncData(value: final message?):
        _hasHandledPeerSdp = true;
        _run(() => handle(message.sdp));
      case AsyncError(:final error):
        _run(() => throw error);
      default:
        break;
    }
  }

  Future<void> _sendOffer() async {
    final session = await _openSession();
    if (session == null) {
      return;
    }
    final sdp = await session.createOffer();
    if (!ref.mounted) {
      return;
    }
    _ensureSuccess(
      await ref
          .read(signalingClientProvider)
          .submitOffer(roomId: _args.roomId, sdp: sdp),
    );
    // Answerの受信がsubmitOffer()の応答より先に処理された場合、その結果を上書きしない。
    if (ref.mounted && state is SdpPreparing) {
      state = const SdpWaitingForPeer();
    }
  }

  Future<void> _applyAnswer(String sdp) async {
    await _session!.applyAnswer(answerSdp: sdp);
    if (ref.mounted) {
      state = const SdpStable();
    }
  }

  Future<void> _receiveOffer(String sdp) async {
    _peerOfferSdp = sdp;
    state = const SdpReadyToSend();
  }

  Future<void> _sendAnswer() async {
    final session = await _openSession();
    if (session == null) {
      return;
    }
    final sdp = await session.createAnswer(offerSdp: _peerOfferSdp!);
    if (!ref.mounted) {
      return;
    }
    _ensureSuccess(
      await ref
          .read(signalingClientProvider)
          .submitAnswer(roomId: _args.roomId, sdp: sdp),
    );
    if (ref.mounted) {
      state = const SdpStable();
    }
  }

  // マイクの準備中に通話が終わった場合は、開いたセッションを閉じてnullを返す。
  Future<PeerSession?> _openSession() async {
    final session = await ref.read(peerSessionFactoryProvider)();
    if (!ref.mounted) {
      await session.dispose();
      return null;
    }
    return _session = session;
  }

  Future<void> _closeSession() async {
    final session = _session;
    _session = null;
    await session?.dispose();
  }

  void _ensureSuccess(SignalingApiResult result) {
    if (!result.isSuccess) {
      throw StateError('${result.statusCode}: ${result.body}');
    }
  }

  Future<void> _run(Future<void> Function() step) async {
    // build()の実行中はstateを変更できないため、完了を待ってから始める。
    await Future<void>.value();
    if (!ref.mounted) {
      return;
    }
    try {
      await step();
    } catch (error, stackTrace) {
      debugPrint('SDP negotiation failed: $error\n$stackTrace');
      if (!ref.mounted) {
        return;
      }
      state = SdpFailed(error);
      await _closeSession();
    }
  }
}

final sdpNegotiationProvider = NotifierProvider.autoDispose
    .family<SdpNegotiationNotifier, SdpNegotiationState, SdpNegotiationArgs>(
      SdpNegotiationNotifier.new,
    );
