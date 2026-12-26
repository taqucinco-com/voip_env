import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

// 通話に必要な許可を求め、マイクを使えるかどうかを返す。
// 通話中のサービスがマイクを使えるのは開始時点で許可がある場合だけなので、通話を始める前に呼び出す。
// 通知は、許可がなくても通話はできるため、結果に含めない。
Future<bool> requestCallPermissions() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return true;
  }
  final statuses = await [
    Permission.microphone,
    Permission.notification,
  ].request();
  return statuses[Permission.microphone]?.isGranted ?? false;
}
