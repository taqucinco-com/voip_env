import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/call/call_actions_provider.dart';
import 'package:voip_env/feature/call/call_message.dart';
import 'package:voip_env/feature/call/system_call_service.dart';
import 'package:voip_env/firebase_options.dart';

// アプリが終了している間も動く処理。main()は実行されないため、必要な初期化をここで行う。

Future<void> _initializeFirebase() async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
}

@pragma('vm:entry-point')
Future<void> handleBackgroundMessage(RemoteMessage message) async {
  final callMessage = CallMessage.parse(message.data);
  if (callMessage == null) {
    return;
  }
  // 終了していたアプリの起動には時間がかかるため、着信画面に必要のない準備を待たずに表示する。
  // 拒否を受け取る処理は、利用者が操作する前に間に合うよう、表示と同時に登録を始める。
  final service = CallkitSystemCallService();
  await Future.wait([
    service.handleMessage(callMessage),
    FlutterCallkitIncoming.onBackgroundMessage(handleBackgroundCallEvent),
  ]);
  await _initializeFirebase();
  // 通知は1件ずつ処理され、ここで待つと、後から届いた取り消しが待たされる。しばらく使っていない
  // アプリでは、Realtime Databaseへの再接続に10秒以上かかることがある。
  unawaited(_stopIfNoLongerRinging(service, callMessage));
}

// アプリを開いている間に届いた知らせ。
Future<void> handleForegroundMessage(
  SystemCallService service,
  RemoteMessage message,
) async {
  final callMessage = CallMessage.parse(message.data);
  if (callMessage == null) {
    return;
  }
  await service.handleMessage(callMessage);
  await _stopIfNoLongerRinging(service, callMessage);
}

// 着信画面を出した後に、まだ呼び出し中かを確かめる。通知が遅れて届き、発信がすでに
// 取り消されている場合があるため。確かめる前に出すのは、FCMの高優先度メッセージでは
// 通信より先に利用者に見える表示を行う必要があるため。
Future<void> _stopIfNoLongerRinging(
  SystemCallService service,
  CallMessage message,
) async {
  if (message is! IncomingCallMessage) {
    return;
  }
  try {
    final snapshot = await FirebaseDatabase.instance
        .ref('calls/${message.roomId}/status')
        .get();
    if (snapshot.value != 'calling') {
      await service.handleMessage(
        StopRingingMessage(
          roomId: message.roomId,
          callerUid: message.callerUid,
          isMissed: snapshot.value != 'active',
        ),
      );
    }
  } catch (error) {
    debugPrint('Failed to verify the incoming call: $error');
  }
}

// 応答した場合はアプリが起動し、main()が処理を引き継ぐ。
@pragma('vm:entry-point')
Future<void> handleBackgroundCallEvent(CallEvent event) async {
  if (event case CallEventActionCallDecline(:final callKitParams)) {
    await _initializeFirebase();
    // 保存されているログイン情報の読み込みを待つ。待たないと、APIの認証に使うIDトークンを取れない。
    await FirebaseAuth.instance.authStateChanges().first;
    final container = ProviderContainer();
    await container.read(callActionsProvider).decline(callKitParams.id);
    container.dispose();
  }
}
