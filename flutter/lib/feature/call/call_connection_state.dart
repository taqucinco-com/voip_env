import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';

// 相手とのWebRTC接続の状態。SDP（通信の形式）とICE（通信の経路）は並行して進む。
class CallConnectionState {
  const CallConnectionState({
    required this.sdp,
    this.ice = const IceNegotiationState(),
    this.isMicrophoneMuted = false,
    this.isSpeakerOn = false,
    this.isOnHold = false,
  });

  final SdpNegotiationState sdp;
  final IceNegotiationState ice;
  final bool isMicrophoneMuted;
  final bool isSpeakerOn;

  // この端末が通話を保留にしているかどうか。保留中は、双方の声を止める。
  final bool isOnHold;

  CallConnectionState copyWith({
    SdpNegotiationState? sdp,
    IceNegotiationState? ice,
    bool? isMicrophoneMuted,
    bool? isSpeakerOn,
    bool? isOnHold,
  }) => CallConnectionState(
    sdp: sdp ?? this.sdp,
    ice: ice ?? this.ice,
    isMicrophoneMuted: isMicrophoneMuted ?? this.isMicrophoneMuted,
    isSpeakerOn: isSpeakerOn ?? this.isSpeakerOn,
    isOnHold: isOnHold ?? this.isOnHold,
  );
}

class IceNegotiationState {
  const IceNegotiationState({
    this.foundCount = 0,
    this.sentCount = 0,
    this.isSending = false,
    this.status = PeerConnectionStatus.notStarted,
    this.sendError,
  });

  // 見つかった自分の候補の数と、そのうち相手に送った数。
  final int foundCount;
  final int sentCount;

  // trueの間は、新しく見つかった候補も続けて送る。
  final bool isSending;

  final PeerConnectionStatus status;
  final Object? sendError;

  bool get canSend => !isSending && sentCount < foundCount;

  IceNegotiationState copyWith({
    int? foundCount,
    int? sentCount,
    bool? isSending,
    PeerConnectionStatus? status,
    Object? Function()? sendError,
  }) => IceNegotiationState(
    foundCount: foundCount ?? this.foundCount,
    sentCount: sentCount ?? this.sentCount,
    isSending: isSending ?? this.isSending,
    status: status ?? this.status,
    sendError: sendError == null ? this.sendError : sendError(),
  );
}
