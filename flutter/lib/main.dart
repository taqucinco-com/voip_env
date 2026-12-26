import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:voip_env/feature/auth/auth_provider.dart';
import 'package:voip_env/feature/call/background_message_handler.dart';
import 'package:voip_env/feature/call/call_coordinator_provider.dart';
import 'package:voip_env/feature/call/system_call_service.dart';
import 'package:voip_env/feature/device/device_registration_provider.dart';
import 'package:voip_env/firebase_options.dart';
import 'package:voip_env/page/home_page.dart';
import 'package:voip_env/page/login_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  // google-services.jsonにWeb OAuthクライアントが含まれていればAndroidでは引数不要
  // (https://pub.dev/packages/google_sign_in_android#configuration)
  await GoogleSignIn.instance.initialize();

  final container = ProviderContainer();
  container
    ..listen(systemCallEventsProvider, (_, _) {})
    ..listen(callCoordinatorProvider, (_, _) {})
    ..listen(deviceRegistrationProvider, (_, _) {});
  if (!kIsWeb) {
    FirebaseMessaging.onBackgroundMessage(handleBackgroundMessage);
    FirebaseMessaging.onMessage.listen(
      (message) => handleForegroundMessage(
        container.read(systemCallServiceProvider),
        message,
      ),
    );
  }
  // 通信を待つ間も画面を表示できるよう、完了を待たない。
  unawaited(resumeLeftoverCalls(container));
  runApp(UncontrolledProviderScope(container: container, child: const MyApp()));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'voip_env',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends HookConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authStateChangesProvider);

    return authState.when(
      data: (user) => user == null ? const LoginPage() : const HomePage(),
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, stackTrace) =>
          Scaffold(body: Center(child: Text('エラーが発生しました: $error'))),
    );
  }
}
