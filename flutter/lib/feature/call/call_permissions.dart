import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

bool get _needsRequest =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

// 通話に必要な許可を求め、マイクを使えるかどうかを返す。
// 通話中のサービスがマイクを使えるのは開始時点で許可がある場合だけなので、通話を始める前に呼び出す。
Future<bool> requestCallPermissions() async {
  // 許可の要求には画面が必要なため、許可済みなら要求しない。着信画面から応答した直後は、
  // まだアプリの画面がないことがある。
  if (!_needsRequest || await Permission.microphone.isGranted) {
    return true;
  }
  return (await Permission.microphone.request()).isGranted;
}

// 許可がないと、アプリを開いていない間の着信を利用者に知らせられない。
Future<void> requestNotificationPermission() async {
  if (_needsRequest) {
    await Permission.notification.request();
  }
}
