import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

// シグナリングサーバーが発行する、STUN/TURNサーバーの一覧（RTCIceServerの配列）。
typedef IceServers = List<Map<String, dynamic>>;

// 通信経路の候補（ICE candidate）。
typedef PeerIceCandidate = ({
  String candidate,
  String? sdpMid,
  int? sdpMLineIndex,
});

// 相手との通信経路の状態。connectedになると音声が流れる。
enum PeerConnectionStatus {
  notStarted,
  connecting,
  connected,
  disconnected,
  failed,
  closed,
}

// 1通話ぶんのWebRTC接続とマイク音声。SDPとICE candidateの作成・適用だけを担い、
// 相手との送受信は扱わない。
abstract interface class PeerSession {
  // 自分の候補。自分のSDPを適用した時点から見つかり始める。
  Stream<PeerIceCandidate> get localCandidates;

  Stream<PeerConnectionStatus> get statuses;

  // 発信側: Offerを作成して自分の設定として適用し、相手に送るSDPを返す。
  // restartsIceがtrueの場合は、候補を集め直し、通信経路を探し直すOfferにする。
  Future<String> createOffer({bool restartsIce = false});

  // 着信側: 受け取ったOfferを適用し、それに対するAnswerのSDPを返す。
  Future<String> createAnswer({required String offerSdp});

  // 発信側: 受け取ったAnswerを適用する。
  Future<void> applyAnswer({required String answerSdp});

  // 相手の候補を追加する。相手のSDPを適用した後に呼び出す必要がある。
  Future<void> addRemoteCandidate(PeerIceCandidate candidate);

  // 自分の声を相手に送るかどうかを切り替える。
  void setMicrophoneMuted(bool isMuted);

  // 相手の声を出すかどうかを切り替える。
  Future<void> setPeerAudioMuted(bool isMuted);

  // 相手の声を、耳元のスピーカーと端末のスピーカーのどちらから出すかを切り替える。
  Future<void> setSpeakerOn(bool isOn);

  // マイクと接続を解放する。
  Future<void> dispose();
}

class WebRtcPeerSession implements PeerSession {
  WebRtcPeerSession._(this._connection, this._localStream) {
    _connection.onIceCandidate = (candidate) {
      final value = candidate.candidate;
      // 候補の収集が終わると、空の候補が通知される。
      if (value == null || value.isEmpty || _localCandidates.isClosed) {
        return;
      }
      _localCandidates.add((
        candidate: value,
        sdpMid: candidate.sdpMid,
        sdpMLineIndex: candidate.sdpMLineIndex,
      ));
    };
    _connection.onConnectionState = (state) {
      if (!_statuses.isClosed) {
        _statuses.add(_toStatus(state));
      }
    };
  }

  final RTCPeerConnection _connection;
  final MediaStream _localStream;
  final _localCandidates = StreamController<PeerIceCandidate>();
  final _statuses = StreamController<PeerConnectionStatus>();

  // マイクの使用許可がない場合、getUserMedia()がOSの確認画面を表示する。
  static Future<PeerSession> open(IceServers iceServers) async {
    final localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': false,
    });
    RTCPeerConnection? connection;
    try {
      connection = await createPeerConnection({
        'iceServers': iceServers,
        // Wi-Fiの切り替わりなどで端末のネットワークが変わったときに、新しい候補を見つける。
        // 既定では、候補を集めるのは最初の1回だけになる。
        'continualGatheringPolicy': 'gather_continually',
      });
      final session = WebRtcPeerSession._(connection, localStream);
      for (final track in localStream.getAudioTracks()) {
        await connection.addTrack(track, localStream);
      }
      return session;
    } catch (_) {
      await _release(connection, localStream);
      rethrow;
    }
  }

  @override
  Stream<PeerIceCandidate> get localCandidates => _localCandidates.stream;

  @override
  Stream<PeerConnectionStatus> get statuses => _statuses.stream;

  @override
  Future<String> createOffer({bool restartsIce = false}) async {
    if (restartsIce) {
      await _connection.restartIce();
    }
    final offer = await _connection.createOffer();
    await _connection.setLocalDescription(offer);
    return offer.sdp!;
  }

  @override
  Future<String> createAnswer({required String offerSdp}) async {
    await _connection.setRemoteDescription(
      RTCSessionDescription(offerSdp, 'offer'),
    );
    final answer = await _connection.createAnswer();
    await _connection.setLocalDescription(answer);
    return answer.sdp!;
  }

  @override
  Future<void> applyAnswer({required String answerSdp}) {
    return _connection.setRemoteDescription(
      RTCSessionDescription(answerSdp, 'answer'),
    );
  }

  @override
  Future<void> addRemoteCandidate(PeerIceCandidate candidate) {
    return _connection.addCandidate(
      RTCIceCandidate(
        candidate.candidate,
        candidate.sdpMid,
        candidate.sdpMLineIndex,
      ),
    );
  }

  @override
  void setMicrophoneMuted(bool isMuted) {
    for (final track in _localStream.getAudioTracks()) {
      track.enabled = !isMuted;
    }
  }

  @override
  Future<void> setPeerAudioMuted(bool isMuted) async {
    for (final receiver in await _connection.getReceivers()) {
      receiver.track?.enabled = !isMuted;
    }
  }

  @override
  Future<void> setSpeakerOn(bool isOn) => Helper.setSpeakerphoneOn(isOn);

  @override
  Future<void> dispose() async {
    // listenされていないStreamControllerのclose()は完了しないため、待たない。
    unawaited(_localCandidates.close());
    unawaited(_statuses.close());
    await _release(_connection, _localStream);
  }

  static Future<void> _release(
    RTCPeerConnection? connection,
    MediaStream localStream,
  ) async {
    for (final track in localStream.getTracks()) {
      await track.stop();
    }
    await localStream.dispose();
    await connection?.close();
    await connection?.dispose();
  }

  static PeerConnectionStatus _toStatus(RTCPeerConnectionState state) =>
      switch (state) {
        RTCPeerConnectionState.RTCPeerConnectionStateNew =>
          PeerConnectionStatus.notStarted,
        RTCPeerConnectionState.RTCPeerConnectionStateConnecting =>
          PeerConnectionStatus.connecting,
        RTCPeerConnectionState.RTCPeerConnectionStateConnected =>
          PeerConnectionStatus.connected,
        RTCPeerConnectionState.RTCPeerConnectionStateDisconnected =>
          PeerConnectionStatus.disconnected,
        RTCPeerConnectionState.RTCPeerConnectionStateFailed =>
          PeerConnectionStatus.failed,
        RTCPeerConnectionState.RTCPeerConnectionStateClosed =>
          PeerConnectionStatus.closed,
      };
}
