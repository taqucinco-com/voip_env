import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:voip_env/feature/call/peer_session.dart';

// 相手と実際に話せる状態かどうかを示す表示。応答しただけでは音声は流れないため、
// ICEで経路がつながって初めて「通話中」とする。
class CallStatusIndicator extends HookWidget {
  const CallStatusIndicator({
    super.key,
    required this.status,
    required this.reconnectsAutomatically,
    this.isOnHold = false,
    this.isPeerOnHold = false,
  });

  final PeerConnectionStatus status;

  // 途切れた後に、アプリが自動でつなぎ直すかどうか。
  final bool reconnectsAutomatically;

  final bool isOnHold;
  final bool isPeerOnHold;

  @override
  Widget build(BuildContext context) {
    final (:hasConnected, :elapsedSeconds) = _useConnectedTime(status);
    final (color, icon, text) = switch (status) {
      PeerConnectionStatus.connecting || PeerConnectionStatus.failed
          when hasConnected && reconnectsAutomatically =>
        _reconnecting,
      PeerConnectionStatus.notStarted ||
      PeerConnectionStatus.connecting => (Colors.grey, Icons.sync, '接続の準備中'),
      PeerConnectionStatus.connected when isOnHold => _onHold('保留中'),
      PeerConnectionStatus.connected when isPeerOnHold => _onHold(
        '相手が保留にしています',
      ),
      PeerConnectionStatus.connected => (
        Colors.green,
        Icons.call,
        '通話中 ${_format(elapsedSeconds)}',
      ),
      PeerConnectionStatus.disconnected => _reconnecting,
      PeerConnectionStatus.failed => (
        Colors.red,
        Icons.error_outline,
        '接続できませんでした',
      ),
      PeerConnectionStatus.closed => (Colors.grey, Icons.call_end, '通話終了'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 10.0),
      decoration: BoxDecoration(
        color: color.shade700,
        borderRadius: BorderRadius.circular(24.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white),
          const SizedBox(width: 8.0),
          Text(
            text,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Colors.white,
              // 経過時間の数字が変わっても表示の幅が揺れないようにする。
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

(MaterialColor, IconData, String) _onHold(String text) =>
    (Colors.blueGrey, Icons.pause, text);

const _reconnecting = (Colors.orange, Icons.wifi_off, '再接続しています…');

// 一度でもつながったかどうかと、最初につながってからの秒数。一時的に切れて再接続しても、
// 最初から数え続ける。
({bool hasConnected, int elapsedSeconds}) _useConnectedTime(
  PeerConnectionStatus status,
) {
  final elapsedSeconds = useState(0);
  final hasConnected = useRef(false);
  hasConnected.value =
      hasConnected.value || status == PeerConnectionStatus.connected;

  useEffect(() {
    if (!hasConnected.value) {
      return null;
    }
    final timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => elapsedSeconds.value++,
    );
    return timer.cancel;
  }, [hasConnected.value]);

  return (
    hasConnected: hasConnected.value,
    elapsedSeconds: elapsedSeconds.value,
  );
}

String _format(int seconds) {
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${twoDigits(seconds ~/ 60)}:${twoDigits(seconds % 60)}';
}
