# 通話中に相手の接続が切れたら、残ったアプリが通話を終わらせる

## ステータス

承認済み（`docs/adrs/202609282210-unify-call-writes-through-api.md`の「書き込みはすべてAPI経由」に、`disconnectedAt`だけの例外を設ける）

## コンテキスト

通話中にアプリが強制終了すると、`end` APIが呼ばれないまま`calls/{roomId}`が`calling`や`active`で残り、双方が`busy`のままになって次の発信ができなくなる。

終了する瞬間にアプリからAPIを呼ぶ方法には、次の制約がある。

- Flutterは、Androidの画面が破棄されると`AppLifecycleState.detached`を通知した直後にFlutterEngineを破棄するため、DartからHTTPリクエストを完了する時間がない（[FlutterActivityAndFragmentDelegate.onDetach()](https://github.com/flutter/flutter/blob/3.32.2/engine/src/flutter/shell/platform/android/io/flutter/embedding/android/FlutterActivityAndFragmentDelegate.java)）
- Androidのサービスの`onTaskRemoved()`を使えば履歴からのスワイプは検知できるが、クラッシュ、強制停止、電池切れ、圏外では呼ばれない

## 決定

- 通話の参加者は、Realtime Databaseの`onDisconnect()`で`calls/{roomId}/disconnectedAt/{自分のuid}`への書き込みを予約する。接続が切れると、アプリの状態にかかわらずサーバーが切断した時刻を書き込む。再接続したら消す
- 相手の`disconnectedAt`が20秒続いたら、残ったアプリが`end` APIを呼ぶ。終了理由は、サーバーが`disconnectedAt`をもとに`disconnected`とする
- `disconnectedAt`への書き込みは、通話の参加者本人による現在時刻の書き込みと削除だけを`database.rules.json`で許可する

## 理由

- 切断の検知をサーバーが行うため、アプリが処理を行えない終わり方もすべて扱える
- `onDisconnect()`の書き込みは予約したクライアントの権限で行われ、APIを経由できないため、この項目だけは例外にする必要がある。通話を終わらせる判断と`status`の更新は、これまでどおりAPIが行う
- 20秒の猶予は、Wi-Fiの切り替えなどの一時的な途切れで通話を終わらせないためのもの

## 影響・トレードオフ

- 通話が終わるまでに、切断の検知にかかる時間と20秒の猶予がかかる。圏外や電池切れのように接続が正常に閉じられない場合は、サーバーが切断に気づくまでの時間も加わる
- 双方のアプリが同時に終了した場合や、残ったアプリが通信できない場合は、通話が残る
- 着信中（応答前）の相手が強制終了した場合は検知しない。発信者が取り消す必要がある
