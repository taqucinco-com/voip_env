import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voip_env/feature/call/peer_session.dart';
import 'package:voip_env/widget/call_status_indicator.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    PeerConnectionStatus status, {
    bool reconnectsAutomatically = true,
    bool isOnHold = false,
    bool isPeerOnHold = false,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CallStatusIndicator(
          status: status,
          reconnectsAutomatically: reconnectsAutomatically,
          isOnHold: isOnHold,
          isPeerOnHold: isPeerOnHold,
        ),
      ),
    ),
  );

  testWidgets('ICEがつながるまでは通話中と表示しない', (tester) async {
    await pump(tester, PeerConnectionStatus.notStarted);
    expect(find.text('接続の準備中'), findsOneWidget);
    await pump(tester, PeerConnectionStatus.connecting);
    expect(find.text('接続の準備中'), findsOneWidget);
    expect(find.textContaining('通話中'), findsNothing);
  });

  testWidgets('ICEがつながると通話中と経過時間を表示する', (tester) async {
    await pump(tester, PeerConnectionStatus.connecting);
    // つながる前の時間は経過時間に含めない。
    await tester.pump(const Duration(seconds: 5));
    await pump(tester, PeerConnectionStatus.connected);
    expect(find.text('通話中 00:00'), findsOneWidget);

    for (var i = 0; i < 65; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('通話中 01:05'), findsOneWidget);
  });

  testWidgets('一時的に切れても、再接続後に経過時間を引き継ぐ', (tester) async {
    await pump(tester, PeerConnectionStatus.connected);
    await tester.pump(const Duration(seconds: 1));
    await pump(tester, PeerConnectionStatus.disconnected);
    expect(find.text('再接続しています…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await pump(tester, PeerConnectionStatus.connected);
    expect(find.text('通話中 00:02'), findsOneWidget);
  });

  testWidgets('保留の間は、どちらが保留にしているかを表示し、再開後に経過時間を引き継ぐ', (tester) async {
    await pump(tester, PeerConnectionStatus.connected);
    await pump(tester, PeerConnectionStatus.connected, isPeerOnHold: true);
    expect(find.text('相手が保留にしています'), findsOneWidget);
    await pump(
      tester,
      PeerConnectionStatus.connected,
      isOnHold: true,
      isPeerOnHold: true,
    );
    expect(find.text('保留中'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await pump(tester, PeerConnectionStatus.connected);
    expect(find.text('通話中 00:01'), findsOneWidget);
  });

  testWidgets('自動でつなぎ直す通話では、経路を失っても再接続中と表示する', (tester) async {
    await pump(tester, PeerConnectionStatus.connected);
    await pump(tester, PeerConnectionStatus.failed);
    expect(find.text('再接続しています…'), findsOneWidget);
    await pump(tester, PeerConnectionStatus.connecting);
    expect(find.text('再接続しています…'), findsOneWidget);
  });

  testWidgets('自動でつなぎ直さない通話では、経路を失うと失敗を表示する', (tester) async {
    await pump(
      tester,
      PeerConnectionStatus.connected,
      reconnectsAutomatically: false,
    );
    await pump(
      tester,
      PeerConnectionStatus.failed,
      reconnectsAutomatically: false,
    );
    expect(find.text('接続できませんでした'), findsOneWidget);
  });

  testWidgets('つながらなかった場合は失敗を表示する', (tester) async {
    await pump(tester, PeerConnectionStatus.failed);
    expect(find.text('接続できませんでした'), findsOneWidget);
  });
}
