import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_connection_state.dart';
import 'package:voip_env/feature/call/call_negotiation.dart';
import 'package:voip_env/feature/call/call_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_record_provider.dart';
import 'package:voip_env/feature/call/call_session_provider.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';
import 'package:voip_env/feature/call/signaling_client.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';

typedef PeerSessionFactory = Future<PeerSession> Function(IceServers);

final peerSessionFactoryProvider = Provider<PeerSessionFactory>(
  (ref) => WebRtcPeerSession.open,
);

typedef CallConnectionArgs = ({String roomId, bool isCaller});

// 1通話ぶんのSDPとICE candidateの交換を進める。送信はsendSdp()とsendIceCandidates()の
// 呼び出しで行い、受信は自動で処理する。監視をやめると（通話の終了など）、マイクと接続を解放する。
//
// 発信側: sendSdp()でOfferを送信 → Answerを受信して適用
// 着信側: Offerを受信 → sendSdp()でOfferを適用し、Answerを送信
// ICE candidateは、双方が順不同で送受信する。
class CallConnectionNotifier extends Notifier<CallConnectionState> {
  CallConnectionNotifier(this._args);

  final CallConnectionArgs _args;
  PeerSession? _session;
  StreamSubscription<PeerIceCandidate>? _localCandidateSubscription;
  StreamSubscription<PeerConnectionStatus>? _statusSubscription;

  String? _peerOfferSdp;
  bool _hasHandledPeerSdp = false;
  bool _hasAppliedPeerSdp = false;

  final _localCandidates = <PeerIceCandidate>[];
  bool _isSendLoopRunning = false;
  var _peerCandidates = const <PeerIceCandidate>[];
  final _appliedPeerCandidates = <PeerIceCandidate>{};

  @override
  CallConnectionState build() {
    ref.onDispose(_closeSession);
    // 画面が監視を続けていても、通話が終わったらすぐにマイクと接続を解放する。
    ref.listen(callRecordProvider(_args.roomId), (_, next) {
      if (next.value?.status == 'ended') {
        _closeSession();
      }
    });
    ref.listen(
      iceCandidatesProvider((
        roomId: _args.roomId,
        side: _args.isCaller ? 'callee' : 'caller',
      )),
      (_, next) => _onPeerCandidates(next.value ?? const []),
      fireImmediately: true,
    );

    if (_args.isCaller) {
      ref.listen(
        callAnswerProvider(_args.roomId),
        (_, next) => _onPeerSdp(next, _applyAnswer),
        fireImmediately: true,
      );
      return const CallConnectionState(sdp: SdpReadyToSend());
    }

    ref.listen(
      callOfferProvider(_args.roomId),
      (_, next) => _onPeerSdp(next, _receiveOffer),
      fireImmediately: true,
    );
    return const CallConnectionState(sdp: SdpWaitingForPeer());
  }

  // 自分のSDPを作成して相手に送る。送信できる状態でなければ何もしない。
  Future<void> sendSdp() async {
    if (state.sdp is! SdpReadyToSend) {
      return;
    }
    _setSdp(const SdpPreparing());
    await _run(_args.isCaller ? _sendOffer : _sendAnswer);
  }

  // 見つかった候補を相手に送る。以降に見つかった候補も続けて送る。
  Future<void> sendIceCandidates() async {
    if (!state.ice.canSend) {
      return;
    }
    _setIce(state.ice.copyWith(isSending: true, sendError: () => null));
    await _sendUnsentCandidates();
  }

  // 接続の準備中に切り替えた場合は、マイクを開いた時点で反映する。
  void toggleMicrophoneMuted() {
    state = state.copyWith(isMicrophoneMuted: !state.isMicrophoneMuted);
    _session?.setMicrophoneMuted(state.isMicrophoneMuted);
  }

  Future<void> toggleSpeaker() async {
    state = state.copyWith(isSpeakerOn: !state.isSpeakerOn);
    await _session?.setSpeakerOn(state.isSpeakerOn);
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
    if (ref.mounted && state.sdp is SdpPreparing) {
      _setSdp(const SdpWaitingForPeer());
    }
  }

  Future<void> _applyAnswer(String sdp) async {
    await _session!.applyAnswer(answerSdp: sdp);
    if (!ref.mounted) {
      return;
    }
    _setSdp(const SdpStable());
    await _onPeerSdpApplied();
  }

  Future<void> _receiveOffer(String sdp) async {
    _peerOfferSdp = sdp;
    _setSdp(const SdpReadyToSend());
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
    await _onPeerSdpApplied();
    if (!ref.mounted) {
      return;
    }
    _ensureSuccess(
      await ref
          .read(signalingClientProvider)
          .submitAnswer(roomId: _args.roomId, sdp: sdp),
    );
    if (ref.mounted) {
      _setSdp(const SdpStable());
    }
  }

  void _onPeerCandidates(List<IceCandidateEntry> entries) {
    _peerCandidates = [
      for (final entry in entries)
        (
          candidate: entry.candidate,
          sdpMid: entry.sdpMid,
          sdpMLineIndex: entry.sdpMLineIndex,
        ),
    ];
    _applyPeerCandidates();
  }

  Future<void> _onPeerSdpApplied() {
    _hasAppliedPeerSdp = true;
    return _applyPeerCandidates();
  }

  // 相手の候補は相手のSDPを適用した後でないと追加できないため、先に届いた候補は適用後に追加する。
  Future<void> _applyPeerCandidates() async {
    final session = _session;
    if (session == null || !_hasAppliedPeerSdp) {
      return;
    }
    for (final candidate in _peerCandidates) {
      if (!_appliedPeerCandidates.add(candidate)) {
        continue;
      }
      try {
        await session.addRemoteCandidate(candidate);
      } catch (error) {
        // 使えない候補があっても、他の候補でつながる可能性があるため続ける。
        debugPrint('Failed to add remote ICE candidate: $error');
      }
    }
  }

  void _onLocalCandidate(PeerIceCandidate candidate) {
    if (!ref.mounted) {
      return;
    }
    _localCandidates.add(candidate);
    _setIce(state.ice.copyWith(foundCount: _localCandidates.length));
    if (state.ice.isSending) {
      _sendUnsentCandidates();
    }
  }

  // 送信中に見つかった候補も同じループで送るため、同時に動かすのは1つだけにする。
  Future<void> _sendUnsentCandidates() async {
    if (_isSendLoopRunning) {
      return;
    }
    _isSendLoopRunning = true;
    try {
      while (ref.mounted && state.ice.sentCount < _localCandidates.length) {
        final candidate = _localCandidates[state.ice.sentCount];
        _ensureSuccess(
          await ref
              .read(signalingClientProvider)
              .submitIceCandidate(
                roomId: _args.roomId,
                candidate: candidate.candidate,
                sdpMid: candidate.sdpMid,
                sdpMLineIndex: candidate.sdpMLineIndex,
              ),
        );
        if (ref.mounted) {
          _setIce(state.ice.copyWith(sentCount: state.ice.sentCount + 1));
        }
      }
    } catch (error) {
      debugPrint('Failed to send ICE candidate: $error');
      if (ref.mounted) {
        // 残りの候補を送り直せるように、送信できる状態へ戻す。
        _setIce(state.ice.copyWith(isSending: false, sendError: () => error));
      }
    } finally {
      _isSendLoopRunning = false;
    }
  }

  // マイクの準備中に通話が終わった場合は、開いたセッションを閉じてnullを返す。
  Future<PeerSession?> _openSession() async {
    final iceServers =
        ref.read(currentCallProvider)?.iceServers ?? const <Never>[];
    final session = await ref.read(peerSessionFactoryProvider)(iceServers);
    if (!ref.mounted) {
      await session.dispose();
      return null;
    }
    _localCandidateSubscription = session.localCandidates.listen(
      _onLocalCandidate,
    );
    _statusSubscription = session.statuses.listen((status) {
      if (ref.mounted) {
        _setIce(state.ice.copyWith(status: status));
      }
    });
    session.setMicrophoneMuted(state.isMicrophoneMuted);
    if (state.isSpeakerOn) {
      unawaited(session.setSpeakerOn(true));
    }
    return _session = session;
  }

  Future<void> _closeSession() async {
    final session = _session;
    _session = null;
    unawaited(_localCandidateSubscription?.cancel());
    unawaited(_statusSubscription?.cancel());
    await session?.dispose();
  }

  void _setSdp(SdpNegotiationState sdp) => state = state.copyWith(sdp: sdp);

  void _setIce(IceNegotiationState ice) => state = state.copyWith(ice: ice);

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
      _setSdp(SdpFailed(error));
      await _closeSession();
    }
  }
}

final callConnectionProvider = NotifierProvider.autoDispose
    .family<CallConnectionNotifier, CallConnectionState, CallConnectionArgs>(
      CallConnectionNotifier.new,
    );
