import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

const ringingTimeout = Duration(seconds: 45);

// 監視を始めてからringingTimeoutが過ぎるとtrueになる。発信者が、相手の応答がない
// 呼び出しを終えるために使う。
class RingingTimeoutNotifier extends Notifier<bool> {
  RingingTimeoutNotifier(this.roomId);

  final String roomId;

  @override
  bool build() {
    final timer = Timer(ringingTimeout, () => state = true);
    ref.onDispose(timer.cancel);
    return false;
  }
}

final ringingTimeoutProvider = NotifierProvider.autoDispose
    .family<RingingTimeoutNotifier, bool, String>(RingingTimeoutNotifier.new);
