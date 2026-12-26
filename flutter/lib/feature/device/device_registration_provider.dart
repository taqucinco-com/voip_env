import 'dart:async';

import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/signaling_client_provider.dart';

// この端末で着信を受けられるように、FCMのトークンをサーバーに登録する。
class DeviceRegistrar {
  const DeviceRegistrar(this._ref);
  final Ref _ref;

  static bool get _isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  // 端末の識別に使う。端末のバックアップで別の端末に複製されないよう、
  // 自分で作って保存するのではなく、Firebaseがインストールごとに発行するIDを使う。
  Future<String> get _deviceId => FirebaseInstallations.instance.getId();

  Future<void> register() async {
    if (!_isSupported) {
      return;
    }
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) {
        return;
      }
      final result = await _ref
          .read(signalingClientProvider)
          .registerDevice(deviceId: await _deviceId, token: token);
      if (!result.isSuccess) {
        debugPrint('Failed to register device: ${result.statusCode}');
      }
    } catch (error) {
      debugPrint('Failed to register device: $error');
    }
  }

  // ログアウトの前に呼び出す。サーバーの登録を消せなかった場合もこの端末で鳴らないように、
  // トークン自体も無効にする。
  Future<void> unregister() async {
    if (!_isSupported) {
      return;
    }
    try {
      await _ref
          .read(signalingClientProvider)
          .unregisterDevice(deviceId: await _deviceId);
    } catch (error) {
      debugPrint('Failed to unregister device: $error');
    }
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (error) {
      debugPrint('Failed to delete the messaging token: $error');
    }
  }
}

final deviceRegistrarProvider = Provider<DeviceRegistrar>(DeviceRegistrar.new);

// ログインしている間、トークンが変わるたびに登録し直す。
final deviceRegistrationProvider = Provider<void>((ref) {
  final uid = ref.watch(
    authStateChangesProvider.select((user) => user.value?.uid),
  );
  if (uid == null || !DeviceRegistrar._isSupported) {
    return;
  }
  final registrar = ref.watch(deviceRegistrarProvider);
  unawaited(registrar.register());
  final subscription = FirebaseMessaging.instance.onTokenRefresh.listen(
    (_) => registrar.register(),
  );
  ref.onDispose(subscription.cancel);
});
