import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_connection_state.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';

const iceSendRetryInterval = Duration(seconds: 2);

// 監視している間、送信できる状態になったSDPとICE candidateを利用者に代わって送る。
// 手動の場合にボタンを押す操作と同じ処理を呼び出す。
final autoNegotiationProvider = Provider.autoDispose
    .family<void, CallConnectionArgs>((ref, args) {
      final notifier = ref.watch(callConnectionProvider(args).notifier);
      Timer? retryTimer;
      ref.onDispose(() => retryTimer?.cancel());

      void sendWhatIsReady(CallConnectionState connection) {
        if (connection.sdp is SdpReadyToSend) {
          notifier.sendSdp();
        }
        if (!connection.ice.canSend) {
          return;
        }
        if (connection.ice.sendError == null) {
          notifier.sendIceCandidates();
        } else {
          // 通信できない間に送り直し続けないよう、間隔を空ける。
          retryTimer?.cancel();
          retryTimer = Timer(iceSendRetryInterval, notifier.sendIceCandidates);
        }
      }

      ref.listen(callConnectionProvider(args), (_, connection) {
        // Providerの初期化中は他のProviderの状態を変更できないため、完了を待ってから送る。
        Future.microtask(() {
          if (ref.mounted) {
            sendWhatIsReady(connection);
          }
        });
      }, fireImmediately: true);
    });
