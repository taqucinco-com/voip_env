import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_connection_state.dart';
import 'package:voip_env/feature/call/call_negotiation.dart';
import 'package:voip_env/feature/call/call_negotiation_provider.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';

// シグナリングの動作確認用パネル。SDPとICE candidateの交換の進み具合と、
// 到達状況を表示するだけで、送信処理そのものは行わない。
// ボタン押下はコールバックで呼び出し元へ返す。
class CallSignalingDebugPanel extends ConsumerWidget {
  const CallSignalingDebugPanel({
    super.key,
    required this.roomId,
    required this.isCaller,
    required this.connection,
    required this.onSendSdp,
    required this.onSendIceCandidates,
  });

  final String roomId;
  final bool isCaller;
  final CallConnectionState connection;
  final VoidCallback onSendSdp;
  final VoidCallback onSendIceCandidates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final callNegotiation = ref.watch(callNegotiationProvider(roomId));
    final (mySdpLabel, peerSdpLabel) = isCaller
        ? ('Offer', 'Answer')
        : ('Answer', 'Offer');
    final CallConnectionState(:sdp, :ice) = connection;
    final sdpStatusText = switch (sdp) {
      SdpReadyToSend() => '$mySdpLabelを送信できます',
      SdpPreparing() => '$mySdpLabelを準備中…',
      SdpWaitingForPeer() => '相手の$peerSdpLabelを待っています…',
      SdpStable() => '交換完了 (stable)',
      SdpFailed(:final error) => '失敗: $error',
    };
    final iceStatusText = switch (ice.status) {
      PeerConnectionStatus.notStarted => '未接続',
      PeerConnectionStatus.connecting => '経路を確認中…',
      PeerConnectionStatus.connected => '接続完了 (connected)',
      PeerConnectionStatus.disconnected => '一時的に切断',
      PeerConnectionStatus.failed => '失敗（つながる経路がありません）',
      PeerConnectionStatus.closed => '終了',
    };
    final peerCandidates = isCaller
        ? callNegotiation.calleeIceCandidates
        : callNegotiation.callerIceCandidates;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 24.0),
        const Divider(),
        Text(
          'SDP: $sdpStatusText',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8.0),
        _SdpTile(label: 'Offer', message: callNegotiation.offer),
        _SdpTile(label: 'Answer', message: callNegotiation.answer),
        const SizedBox(height: 8.0),
        Text(
          'ICE: $iceStatusText',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8.0),
        Text('自分の候補: ${ice.foundCount}件（送信済み ${ice.sentCount}件）'),
        Text('相手の候補: ${peerCandidates.length}件'),
        if (ice.sendError case final error?) Text('候補の送信に失敗: $error'),
        const SizedBox(height: 8.0),
        Wrap(
          spacing: 8.0,
          runSpacing: 8.0,
          alignment: WrapAlignment.center,
          children: [
            OutlinedButton(
              onPressed: sdp is SdpReadyToSend ? onSendSdp : null,
              child: Text('$mySdpLabelを送る'),
            ),
            OutlinedButton(
              onPressed: ice.canSend ? onSendIceCandidates : null,
              child: const Text('ICE候補を送る'),
            ),
          ],
        ),
      ],
    );
  }
}

// SDPは数十行になるため、通常は行数だけを表示し、開いたときに全文を表示する。
class _SdpTile extends StatelessWidget {
  const _SdpTile({required this.label, required this.message});

  final String label;
  final SdpMessage? message;

  @override
  Widget build(BuildContext context) {
    final sdp = message?.sdp;
    if (sdp == null) {
      return ListTile(title: Text('$label: 未受信'));
    }
    return ExpansionTile(
      title: Text('$label: ${sdp.trim().split('\n').length}行'),
      childrenPadding: const EdgeInsets.symmetric(horizontal: 16.0),
      children: [
        SelectableText(
          sdp,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 11.0),
        ),
      ],
    );
  }
}
