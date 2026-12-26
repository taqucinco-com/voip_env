import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_connection_state.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/feature/call/sdp_negotiation_state.dart';

const sendRetryInterval = Duration(seconds: 2);

// 一時的に途切れただけなら自然に戻ることが多いため、少し待ってから通信経路を探し直す。
const iceRestartDelay = Duration(seconds: 3);

// 監視している間、送信できる状態になったSDPとICE candidateを利用者に代わって送る。
// 手動の場合にボタンを押す操作と同じ処理を呼び出す。途切れた場合は、通信経路を探し直す。
final autoNegotiationProvider = Provider.autoDispose
    .family<void, CallConnectionArgs>((ref, args) {
      final notifier = ref.watch(callConnectionProvider(args).notifier);
      final retryTimers = <Future<void> Function(), Timer>{};
      Timer? restartTimer;
      ref.onDispose(() {
        for (final timer in retryTimers.values) {
          timer.cancel();
        }
        restartTimer?.cancel();
      });

      // 通信できない間に送り直し続けないよう、間隔を空ける。
      void retryLater(Future<void> Function() send) {
        if (!(retryTimers[send]?.isActive ?? false)) {
          retryTimers[send] = Timer(sendRetryInterval, send);
        }
      }

      void sendWhatIsReady(CallConnectionState connection) {
        if (connection.sdp case SdpReadyToSend(:final lastError)) {
          lastError == null ? notifier.sendSdp() : retryLater(notifier.sendSdp);
        }
        if (connection.ice.canSend) {
          connection.ice.sendError == null
              ? notifier.sendIceCandidates()
              : retryLater(notifier.sendIceCandidates);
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

      ref.listen(
        callConnectionProvider(args).select(
          (connection) => (
            isSdpStable: connection.sdp is SdpStable,
            status: connection.ice.status,
          ),
        ),
        (_, next) {
          restartTimer?.cancel();
          final isLost =
              next.status == PeerConnectionStatus.disconnected ||
              next.status == PeerConnectionStatus.failed;
          if (next.isSdpStable && isLost) {
            restartTimer = Timer(iceRestartDelay, notifier.restartIce);
          }
        },
        fireImmediately: true,
      );
    });
