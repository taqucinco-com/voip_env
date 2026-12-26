// Offer/Answer（SDP）の交換の進み具合。
sealed class SdpNegotiationState {
  const SdpNegotiationState();
}

// 自分のSDPを送信できる状態。発信側は通話の確立直後と、通信経路を探し直すとき。
// 着信側はOfferを受信した後。
class SdpReadyToSend extends SdpNegotiationState {
  const SdpReadyToSend({this.lastError});

  // 直前の送信に失敗し、送り直せる場合の原因。
  final Object? lastError;
}

// マイクを準備し、自分のSDPを作成して送信している状態。
class SdpPreparing extends SdpNegotiationState {
  const SdpPreparing();
}

// 相手のSDPを待っている状態。
class SdpWaitingForPeer extends SdpNegotiationState {
  const SdpWaitingForPeer();
}

// 双方のSDPを適用し、通信の形式が決まった状態。
// 通信の経路はICEで決まるため、この状態だけでは音声は流れない。
class SdpStable extends SdpNegotiationState {
  const SdpStable();
}

class SdpFailed extends SdpNegotiationState {
  const SdpFailed(this.error);
  final Object error;
}
