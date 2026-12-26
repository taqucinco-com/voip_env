import 'package:flutter_webrtc/flutter_webrtc.dart';

// 1通話ぶんのWebRTC接続とマイク音声。SDPの作成と適用だけを担い、相手との送受信は扱わない。
abstract interface class PeerSession {
  // 発信側: Offerを作成して自分の設定として適用し、相手に送るSDPを返す。
  Future<String> createOffer();

  // 着信側: 受け取ったOfferを適用し、それに対するAnswerのSDPを返す。
  Future<String> createAnswer({required String offerSdp});

  // 発信側: 受け取ったAnswerを適用する。
  Future<void> applyAnswer({required String answerSdp});

  // マイクと接続を解放する。
  Future<void> dispose();
}

class WebRtcPeerSession implements PeerSession {
  WebRtcPeerSession._(this._connection, this._localStream);

  final RTCPeerConnection _connection;
  final MediaStream _localStream;

  // マイクの使用許可がない場合、getUserMedia()がOSの確認画面を表示する。
  static Future<PeerSession> open() async {
    final localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': false,
    });
    RTCPeerConnection? connection;
    try {
      connection = await createPeerConnection({
        'iceServers': <Map<String, dynamic>>[],
      });
      for (final track in localStream.getAudioTracks()) {
        await connection.addTrack(track, localStream);
      }
      return WebRtcPeerSession._(connection, localStream);
    } catch (_) {
      await _release(connection, localStream);
      rethrow;
    }
  }

  @override
  Future<String> createOffer() async {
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
  Future<void> dispose() => _release(_connection, _localStream);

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
}
