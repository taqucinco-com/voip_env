import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_negotiation_provider.dart';

// シグナリング配線の動作確認用パネル。offer/answer/ICE候補の到達状況を表示するだけで、
// 送信処理そのものは行わない。ボタン押下は各onSend*コールバックで呼び出し元へ返す。
class CallSignalingDebugPanel extends ConsumerWidget {
  const CallSignalingDebugPanel({
    super.key,
    required this.roomId,
    required this.isCaller,
    required this.isRunning,
    required this.onSendTestOffer,
    required this.onSendTestAnswer,
    required this.onSendTestIceCandidate,
  });

  final String roomId;
  final bool isCaller;
  final bool isRunning;
  final VoidCallback onSendTestOffer;
  final VoidCallback onSendTestAnswer;
  final VoidCallback onSendTestIceCandidate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final callNegotiation = ref.watch(callNegotiationProvider(roomId));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 24.0),
        const Divider(),
        Text(
          'シグナリング配線テスト（Offer/Answer/ICE候補）',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8.0),
        Text('Offer: ${callNegotiation.offer?.sdp ?? '未送信'}'),
        Text('Answer: ${callNegotiation.answer?.sdp ?? '未送信'}'),
        Text('ICE候補(caller): ${callNegotiation.callerIceCandidates.length}件'),
        Text('ICE候補(callee): ${callNegotiation.calleeIceCandidates.length}件'),
        const SizedBox(height: 8.0),
        Wrap(
          spacing: 8.0,
          runSpacing: 8.0,
          alignment: WrapAlignment.center,
          children: [
            if (isCaller)
              OutlinedButton(
                onPressed: isRunning ? null : onSendTestOffer,
                child: const Text('テストOfferを送る'),
              )
            else
              OutlinedButton(
                onPressed: isRunning ? null : onSendTestAnswer,
                child: const Text('テストAnswerを送る'),
              ),
            OutlinedButton(
              onPressed: isRunning ? null : onSendTestIceCandidate,
              child: const Text('テストICE候補を送る'),
            ),
          ],
        ),
      ],
    );
  }
}
