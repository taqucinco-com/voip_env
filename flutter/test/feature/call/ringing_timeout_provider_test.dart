import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/ringing_timeout_provider.dart';

void main() {
  test('応答がないまま上限の時間が過ぎると時間切れになる', () {
    fakeAsync((async) {
      final container = ProviderContainer();
      final hasTimedOut = container.listen(
        ringingTimeoutProvider('room'),
        (_, _) {},
      );
      async.elapse(ringingTimeout - const Duration(seconds: 1));
      expect(hasTimedOut.read(), isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(hasTimedOut.read(), isTrue);
      container.dispose();
      async.flushMicrotasks();
    });
  });

  test('呼び出しが終わった後に、次の呼び出しへ時間を持ち越さない', () {
    fakeAsync((async) {
      final container = ProviderContainer();
      final first = container.listen(ringingTimeoutProvider('room'), (_, _) {});
      async.elapse(const Duration(seconds: 40));
      first.close();
      // 監視をやめた後のProviderの破棄は、次のイベントループで行われる。
      async.elapse(const Duration(milliseconds: 1));
      final second = container.listen(
        ringingTimeoutProvider('room'),
        (_, _) {},
      );
      async.elapse(const Duration(seconds: 40));
      expect(second.read(), isFalse);
      container.dispose();
      async.flushMicrotasks();
    });
  });
}
