import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_presence_provider.dart';

const _peer = (roomId: 'room', uid: 'peer');

void main() {
  // 相手の切断時刻の通知を流し込める状態で、時間を進めながら確認する。
  void run(
    void Function(
      FakeAsync async,
      StreamController<int?> disconnectedAt,
      ProviderSubscription<bool> isPeerLost,
    )
    body,
  ) {
    fakeAsync((async) {
      final disconnectedAt = StreamController<int?>();
      final container = ProviderContainer(
        overrides: [
          disconnectedAtProvider(
            _peer,
          ).overrideWith((ref) => disconnectedAt.stream),
        ],
      );
      final isPeerLost = container.listen(peerLostProvider(_peer), (_, _) {});
      body(async, disconnectedAt, isPeerLost);
      container.dispose();
      async.flushMicrotasks();
    });
  }

  test('相手の切断が続くと、猶予時間の後に相手がいなくなったとみなす', () {
    run((async, disconnectedAt, isPeerLost) {
      disconnectedAt.add(1);
      async.elapse(peerLostGracePeriod - const Duration(seconds: 1));
      expect(isPeerLost.read(), isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(isPeerLost.read(), isTrue);
    });
  });

  test('猶予時間のうちに相手が再接続すれば、通話を続ける', () {
    run((async, disconnectedAt, isPeerLost) {
      disconnectedAt.add(1);
      async.elapse(const Duration(seconds: 10));
      disconnectedAt.add(null);
      async.elapse(const Duration(minutes: 5));
      expect(isPeerLost.read(), isFalse);
    });
  });

  test('再接続の後にまた切れた場合は、猶予時間を最初から数え直す', () {
    run((async, disconnectedAt, isPeerLost) {
      disconnectedAt.add(1);
      async.elapse(const Duration(seconds: 15));
      disconnectedAt.add(null);
      disconnectedAt.add(2);
      async.elapse(const Duration(seconds: 15));
      expect(isPeerLost.read(), isFalse);
      async.elapse(const Duration(seconds: 5));
      expect(isPeerLost.read(), isTrue);
    });
  });

  test('相手が接続している間は何も起きない', () {
    run((async, disconnectedAt, isPeerLost) {
      disconnectedAt.add(null);
      async.elapse(const Duration(hours: 1));
      expect(isPeerLost.read(), isFalse);
    });
  });
}
