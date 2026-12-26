import 'package:firebase_database/firebase_database.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/auto_negotiation_provider.dart';
import 'package:voip_env/feature/call/call_actions_provider.dart';
import 'package:voip_env/feature/call/call_connection_provider.dart';
import 'package:voip_env/feature/call/call_presence_provider.dart';
import 'package:voip_env/feature/call/system_call_service.dart';

// 参加者が、普通の電話に出るなどして通話を保留にしているかどうか。
final isOnHoldProvider = StreamProvider.autoDispose
    .family<bool, CallParticipant>(
      (ref, participant) => FirebaseDatabase.instance
          .ref('calls/${participant.roomId}/heldBy/${participant.uid}')
          .onValue
          .map((event) => event.snapshot.value == true),
    );

// 監視している間、OSによる保留と再開を、この端末の音声と相手の画面に反映する。
final callHoldProvider = Provider.autoDispose.family<void, CallConnectionArgs>((
  ref,
  args,
) {
  final notifier = ref.watch(callConnectionProvider(args).notifier);
  var isOnHold = false;
  // 相手に伝わっている状態。応答を受け取れず、伝わったか分からない場合はnull。
  bool? isOnHoldForPeer = false;
  var isNotifying = false;

  // 保留と再開が続いても、順番を入れ替えずに最後の状態を届ける。
  Future<void> notifyPeer() async {
    if (isNotifying) {
      return;
    }
    isNotifying = true;
    while (ref.mounted && isOnHold != isOnHoldForPeer) {
      final target = isOnHold;
      final isNotified = await ref
          .read(callActionsProvider)
          .setOnHold(args.roomId, isOnHold: target);
      isOnHoldForPeer = isNotified ? target : null;
      if (!isNotified) {
        await Future<void>.delayed(sendRetryInterval);
      }
    }
    isNotifying = false;
  }

  final subscription = ref.watch(systemCallServiceProvider).events.listen((
    event,
  ) {
    if (event is SystemCallHoldChanged && event.roomId == args.roomId) {
      isOnHold = event.isOnHold;
      notifier.setOnHold(isOnHold);
      notifyPeer();
    }
  });
  ref.onDispose(subscription.cancel);
});
