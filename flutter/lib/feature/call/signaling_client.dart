import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, debugPrint;
import 'package:http/http.dart' as http;
import 'package:voip_env/feature/auth/auth_facade.dart';
import 'package:voip_env/feature/call/call_record.dart';

// 接続先は環境ごとに異なるため、ソースに含めずビルド時に`--dart-define-from-file=.env.local`で渡す。
// .env.localは`make client-host`（手元のサーバー）か`make client-cloud`（Cloud Run）で生成する。
// https://dart.dev/libraries/core/environment-declarations
const _signalingUrl = String.fromEnvironment('SIGNALING_URL');

// 通信できない間の呼び出しは、応答がないまま数分待つことがあるため、打ち切って送り直せるようにする。
// Cloud Runの起動を待つ時間を見込む。
const _requestTimeout = Duration(seconds: 15);

String _signalingBaseUrl() {
  if (_signalingUrl.isNotEmpty) {
    return _signalingUrl;
  }
  // AndroidエミュレータからはホストのDockerコンテナへ`localhost`で到達できないため、
  // エミュレータ専用のループバックアドレス`10.0.2.2`を使う。
  // https://developer.android.com/studio/run/emulator-networking
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:3000';
  }
  return 'http://localhost:3000';
}

class SignalingApiResult {
  SignalingApiResult({required this.statusCode, required this.body});

  final int statusCode;
  final Map<String, dynamic> body;

  bool get isSuccess => statusCode >= 200 && statusCode < 300;
}

abstract interface class SignalingClient {
  Future<SignalingApiResult> startCall({
    required String calleeUid,
    required String groupId,
    required CallMode mode,
  });

  Future<SignalingApiResult> acceptCall({required String roomId});

  // onlyWhileCallingがtrueの場合、呼び出し中でなければ何も変えない。
  Future<SignalingApiResult> endCall({
    required String roomId,
    bool onlyWhileCalling = false,
  });

  Future<SignalingApiResult> setOnHold({
    required String roomId,
    required bool isOnHold,
  });

  Future<SignalingApiResult> registerDevice({
    required String deviceId,
    required String token,
  });

  Future<SignalingApiResult> unregisterDevice({required String deviceId});

  Future<SignalingApiResult> submitOffer({
    required String roomId,
    required String sdp,
  });

  Future<SignalingApiResult> submitAnswer({
    required String roomId,
    required String sdp,
  });

  Future<SignalingApiResult> submitIceCandidate({
    required String roomId,
    required String candidate,
    String? sdpMid,
    int? sdpMLineIndex,
  });
}

class SignalingClientImpl implements SignalingClient {
  SignalingClientImpl({required AuthorizationFacade authorizationFacade})
    : _authorizationFacade = authorizationFacade;

  final AuthorizationFacade _authorizationFacade;

  Future<SignalingApiResult> _post({
    required String path,
    Map<String, dynamic>? body,
  }) => _send(method: 'POST', path: path, body: body);

  Future<SignalingApiResult> _send({
    required String method,
    required String path,
    Map<String, dynamic>? body,
  }) async {
    final idToken = await _authorizationFacade.getIdToken();
    if (idToken == null) {
      throw StateError('idToken is not available. User is not signed in.');
    }

    final request =
        http.Request(method, Uri.parse('${_signalingBaseUrl()}$path'))
          ..headers.addAll({
            'Authorization': 'Bearer $idToken',
            'Content-Type': 'application/json',
          });
    if (body != null) {
      request.body = jsonEncode(body);
    }
    final response = await request
        .send()
        .then(http.Response.fromStream)
        .timeout(_requestTimeout);

    debugPrint(
      'Signaling API response ($path): ${response.statusCode} ${response.body}',
    );

    return SignalingApiResult(
      statusCode: response.statusCode,
      body: jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  @override
  Future<SignalingApiResult> startCall({
    required String calleeUid,
    required String groupId,
    required CallMode mode,
  }) {
    return _post(
      path: '/api/calls/start',
      body: {'calleeUid': calleeUid, 'groupId': groupId, 'mode': mode.name},
    );
  }

  @override
  Future<SignalingApiResult> acceptCall({required String roomId}) {
    return _post(path: '/api/calls/$roomId/accept');
  }

  @override
  Future<SignalingApiResult> endCall({
    required String roomId,
    bool onlyWhileCalling = false,
  }) {
    return _post(
      path: '/api/calls/$roomId/end',
      body: {'onlyWhileCalling': onlyWhileCalling},
    );
  }

  @override
  Future<SignalingApiResult> setOnHold({
    required String roomId,
    required bool isOnHold,
  }) {
    return _post(path: '/api/calls/$roomId/hold', body: {'isOnHold': isOnHold});
  }

  @override
  Future<SignalingApiResult> registerDevice({
    required String deviceId,
    required String token,
  }) {
    return _send(
      method: 'PUT',
      path: '/api/devices/$deviceId',
      body: {'token': token, 'platform': 'android'},
    );
  }

  @override
  Future<SignalingApiResult> unregisterDevice({required String deviceId}) {
    return _send(method: 'DELETE', path: '/api/devices/$deviceId');
  }

  @override
  Future<SignalingApiResult> submitOffer({
    required String roomId,
    required String sdp,
  }) {
    return _post(path: '/api/calls/$roomId/offer', body: {'sdp': sdp});
  }

  @override
  Future<SignalingApiResult> submitAnswer({
    required String roomId,
    required String sdp,
  }) {
    return _post(path: '/api/calls/$roomId/answer', body: {'sdp': sdp});
  }

  @override
  Future<SignalingApiResult> submitIceCandidate({
    required String roomId,
    required String candidate,
    String? sdpMid,
    int? sdpMLineIndex,
  }) {
    return _post(
      path: '/api/calls/$roomId/ice-candidates',
      body: {
        'candidate': candidate,
        'sdpMid': sdpMid,
        'sdpMLineIndex': sdpMLineIndex,
      },
    );
  }
}
