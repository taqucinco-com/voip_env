# voip_env

- 全てDockerで構築する
- Firebase Authで認証とユーザー管理を行う
- RealTime DatabaseでServer/Client側がお互いの情報を把握する

# 構成

## Client

それぞれでClient側を制作する。

### Web

検証が簡単なNext.jsで構築する

### iOS

### Android

Flutterで構築する、２台稼働させて別々のアカウントでログインすること。

## Server

```sh
ipconfig getifaddr en0
```

でイントラネット上のIPアドレスを特定する。シグナリングサーバーを手元で動かす場合は、これがサーバーのIPアドレスとなる。

client側のモバイルの接続先は`flutter/.env.local`（.gitignore対象）の`SIGNALING_URL`で管理する。リポジトリルートで以下のどちらかを実行して切り替える。

```sh
# 手元のシグナリングサーバーに接続する（IPアドレスは自動で取得する）
make client-host

# IPアドレスを指定する場合
make client-host SIGNALING_HOST=192.168.0.10

# Cloud Runにデプロイしたシグナリングサーバーに接続する（gcloudへのログインが必要）
make client-cloud
```

値はビルド時にアプリへ埋め込まれるため、変更したら`flutter/`で以下を実行してビルドし直す。VS Codeの起動設定では自動で読み込まれる。

```sh
fvm flutter run --dart-define-from-file=.env.local
```

シグナリングサーバーは、リポジトリルートで以下を実行すると起動する。リポジトリルートの`.env`を環境変数として渡すため、`signaling/`で直接`npm run dev`を実行する代わりにこれを使う。

```sh
# 初回のみ: 依存パッケージのインストールと、.env・サービスアカウントの鍵の生成
npm --prefix signaling install
make secret

make signaling
```

シグナリングサーバーをクラウド（Cloud Run）にデプロイする場合は、リポジトリルートで以下を実行する。必要なロールは[signaling/README.md](./signaling/README.md#cloud-runへのデプロイ)を参照。

```sh
# 初回のみ
gcloud auth login

make deploy
```

### WebRTC

```
WebRTC
├─ シグナリング … SDPやICE Candidateを相手に届ける
├─ SDP          … どの形式で通信するかを決める
└─ ICE          … どの経路で通信するかを決める
    ├─ STUN     … ルーターの外側から見た自分のアドレスを調べる
    └─ TURN     … 直接つながらない場合に通信を中継する
```

ブラウザやアプリ同士で、音声や映像を直接やり取りするための技術一式。それぞれ独立した規格や仕組みを組み合わせて成り立っている。

#### シグナリング

SDPやICE Candidateを相手に届ける仕組み。方法はWebRTCの規格で決められておらず、このプロジェクトではNext.jsとRealTime Databaseで実装する。

```mermaid
%%{init: {"theme": "base", "themeVariables": {
  "actorBkg": "#1e3a5f", "actorBorder": "#7dd3fc", "actorTextColor": "#f8fafc", "actorLineColor": "#94a3b8",
  "signalColor": "#7dd3fc", "signalTextColor": "#f8fafc",
  "noteBkgColor": "#334155", "noteBorderColor": "#fcd34d", "noteTextColor": "#fef3c7"
}}}%%
sequenceDiagram
    participant A as 発信者 (Peer A)
    participant S as シグナリングサーバー
    participant B as 着信者 (Peer B)

    %% 明るい線と文字がライトモードでも読めるように、濃い背景を敷く
    rect rgb(15, 23, 42)
        A->>S: 1. INVITE
        S->>B: 1. INVITE
        B->>S: 2. ACCEPT
        S->>A: 2. ACCEPT

        Note over A: Offer (SDP) 作成
        A->>S: 3. OFFER (SDP)
        S->>B: 3. OFFER (SDP)
        Note over B: Answer (SDP) 作成
        B->>S: 4. ANSWER (SDP)
        S->>A: 4. ANSWER (SDP)

        Note over A,B: 双方でICE収集
        A->>S: 5. ICE CANDIDATE
        S->>B: 5. ICE CANDIDATE
        B->>S: 5. ICE CANDIDATE
        S->>A: 5. ICE CANDIDATE

        Note over A,B: P2Pメディア通信確立 (音声/映像)

        A->>S: 6. BYE
        S->>B: 6. BYE
    end
```

#### SDP

Session Description Protocol

「自分自身がどんな通信を行えるか（利用するコーデック、IPアドレス、ポート番号など）」を記述して相手に伝えるためのテキストフォーマット

Offer / Answer（オファー / アンサー）モデル
SDP を使った条件交渉は、Offer / Answer と呼ばれるやり取りで行われます。

Offer（提案）の送信:
発信者（Peer A）が自分の対応しているすべてのコーデックやIP情報を記載した SDP（Offer）を作成し、相手に送信します。

Answer（回答）の返信:
着信者（Peer B）は Offer を受け取り、自分が対応できるものだけを絞り込んだ SDP（Answer）を作成して返します。

```
v=0
o=- 4611797823528256338 2 IN IP4 127.0.0.1
s=-
t=0 0
m=audio 54321 UDP/TLS/RTP/SAVPF 111 0 8
c=IN IP4 203.0.113.50
a=rtpmap:111 opus/48000/2
a=rtpmap:0 PCMU/8000
a=sendrecv
```

#### ICE

Interactive Connectivity Establishment

端末同士が直接通信できる経路を見つけるための仕組み。端末は通常ルーターの内側にいて、どのアドレスなら相手から届くかは試さないと分からない。そのため、接続先の候補（ICE Candidate）をお互いに出し合い、順に試して使う経路を決める。

SDPのOffer / Answerが「どの形式で通信するか」を決めるのに対し、ICEは「どの経路で通信するか」を決める。

候補は主に3種類ある。

| 種類 | 内容 | 調べ方 |
| --- | --- | --- |
| host | 端末自身のLAN内アドレス。同じネットワーク内なら直接届く | 端末自身が把握している |
| srflx（Server Reflexive） | ルーターの外側から見たグローバルアドレス | STUNサーバー（後述）に問い合わせる |
| relay | 中継サーバー上のアドレス。直接つながらない場合に使う | TURNサーバー（後述）に割り当ててもらう |

1. ICE収集: 双方が自分の候補を集める。
2. ICE Candidateの交換: 見つけた候補を、シグナリングサーバー経由で相手に送る。候補は見つかるたびに送るため、1回の通話で複数回送られる。
3. 接続チェック: 自分と相手の候補の組み合わせを実際に試し、つながったものの中から優先度の高い経路を選ぶ。
4. 選んだ経路で音声や映像の通信を始める。

候補は1件につき1行の文字列で、以下の形で1件ずつ相手に送る。

```json
{
  "candidate": "candidate:3677508794 1 udp 1686052607 203.0.113.10 11509 typ srflx raddr 192.168.0.10 rport 47145 generation 0 ufrag xxxx",
  "sdpMid": "0",
  "sdpMLineIndex": 0
}
```

`candidate`の主な値の意味は、左から順に以下のとおり。

| 値 | 意味 |
| --- | --- |
| `3677508794` | 候補をまとめるための番号 |
| `1` | 用途の番号。1は音声や映像のデータ本体 |
| `udp` | 通信方式 |
| `1686052607` | 優先度。大きいほど優先する |
| `203.0.113.10 11509` | 接続先のアドレスとポート。SDPの`m=audio 9`の`9`は仮のポート番号で、実際の接続先はこの値で伝える |
| `typ srflx` | 候補の種類 |
| `raddr 192.168.0.10 rport 47145` | 元になった、ルーターの内側のアドレスとポート |
| `ufrag xxxx` | SDPの`a=ice-ufrag`と同じ値 |

`sdpMid`と`sdpMLineIndex`は、SDPのどの項目（音声や映像）の候補かを表す。

同じ端末から、hostとsrflxの候補が以下のように対で見つかる。srflxは、端末の`47145`番ポートがルーターの外側からは別のアドレスとポートに見えることを表す。

```
candidate:3418132960 1 udp 2122260223 192.168.0.10 47145 typ host
candidate:3677508794 1 udp 1686052607 203.0.113.10 11509 typ srflx raddr 192.168.0.10 rport 47145
```

##### STUN

Session Traversal Utilities for NAT
端末に自分自身のグローバルIPアドレスとポート番号を教える

このプロジェクトでは、Googleが無料で公開しているSTUNサーバー（`stun:stun.l.google.com:19302`）を使用する。

1. クライアントがインターネット上の STUN サーバーにパケットを送る。
2. STUN サーバーはパケットの送信元を見て、「あなたのグローバルIPとポートは 203.0.113.10:50000 ですよ」と返答する。
3. クライアントはこのアドレス（反射アドレス / Server Reflexive Address）を通信相手に伝え、可能であれば端末同士で直接 P2P 通信を開始する。

STUNサーバーを使うのは、自分の候補を見つけるときだけ。候補の交換はシグナリングサーバーを経由し、音声は端末同士が直接やり取りする。

```mermaid
%%{init: {"theme": "base", "themeVariables": {
  "actorBkg": "#1e3a5f", "actorBorder": "#7dd3fc", "actorTextColor": "#f8fafc", "actorLineColor": "#94a3b8",
  "signalColor": "#7dd3fc", "signalTextColor": "#f8fafc",
  "noteBkgColor": "#334155", "noteBorderColor": "#fcd34d", "noteTextColor": "#fef3c7"
}}}%%
sequenceDiagram
    participant T as STUNサーバー (Google)
    participant A as 端末A
    participant S as シグナリングサーバー
    participant B as 端末B

    %% 明るい線と文字がライトモードでも読めるように、濃い背景を敷く
    rect rgb(15, 23, 42)
        Note over T,B: 1. 自分の候補を見つける (STUNを使うのはここだけ)
        A->>T: どこから来たように見えるか
        T->>A: 203.0.113.10:11509
        B->>T: どこから来たように見えるか
        T->>B: 198.51.100.20:42456

        Note over A,B: 2. 候補を交換する
        A->>S: ICE CANDIDATE (端末Aの候補)
        S->>B: ICE CANDIDATE (端末Aの候補)
        B->>S: ICE CANDIDATE (端末Bの候補)
        S->>A: ICE CANDIDATE (端末Bの候補)

        Note over A,B: 3. 端末同士が直接つながる
        A->>B: 接続チェック、音声
        B->>A: 接続チェック、音声
    end
```

##### TURN

Traversal Using Relays around NAT
P2P通信ができない場合に、すべての通信データを中継する

1. クライアントは TURN サーバーに接続要求を送り、サーバー上に中継用のアドレスを割り当ててもらう。
2. 相手端末へ送る音声や映像データはすべて一度 TURN サーバーへ送信される。
3. TURN サーバーがそのデータを相手端末へリレー（中継）する。

![STUN/TURN](docs/images/STUN-TURN.jpeg)
出典: NTTドコモビジネス

![Server](docs/images/Server.png)
出典: Blog - Interactive Powers

##### 途切れたときのつなぎ直し（ICEリスタート）

通話中にWi-Fiが切れるなどして経路を失うと、これまでの候補ではつながらないことがある。その場合は、同じ通話のまま、候補を集め直して経路を探し直す。

1. 途切れたまま3秒戻らなければ、発信側が新しいOfferを作り、相手に送る。`a=ice-ufrag`と`a=ice-pwd`が新しい値に変わる。
2. 着信側が新しいAnswerを返す。
3. 双方が新しい候補を交換し、接続チェックをやり直す。

VoIPコール（`voip`）で、アプリが自動で行う。理由は`docs/adrs/202612262357-restart-ice-from-caller.md`を参照。

### SIPサーバー

参考までに。
Session Initiation Protocol

#### シーケンス

1. 位置登録 (REGISTER)
端末A・Bが起動時、SIPサーバーへ「自分は内線101（IP: X）です」と登録します。

2. 発信・呼び出し (INVITE / 180 Ringing)
端末Aが「102に電話したい」とSIPサーバーに INVITE を送信。サーバーはDBを参照し、端末Bへ INVITE を転送します。端末Bの呼び出し音が鳴ると 180 Ringing が返ります。

3. 応答・確立 (200 OK / ACK)
端末Bが受話器を上げると 200 OK が返り、端末Aが ACK を返してセッションが確立します。

4. 音声通話 (RTP)
シグナリング完了後、音声パケット（RTP）はSIPサーバーを経由せず、端末Aと端末Bの間で直接 P2P 送受信されます（※NAT環境や録音等がある場合はサーバーを経由します）。

5. 切断 (BYE)
どちらかが電話を切ると BYE メッセージが送信され、通話セッションが終了します。

![SIP](docs/images/SIP.jpeg)
出典: Ozeki VoIP SIP SDK

## Firebase

- Firebase AuthでClientの認証とIDによるユーザー管理を行う
- RealTime Databaseでユーザー管理とどのユーザー同士で通信できるかを決める

```sh
brew update && brew install --cask gcloud-cli
dart pub global activate flutterfire_cli
gcloud auth login
gcloud projects list
gcloud config set project voip-env
gcloud config get-value project
firebase login
firebase projects:list
```

### RealTime Database

#### schema

設計判断の背景は`docs/adrs/202609262054-call-signaling-via-backend-api.md`と`docs/adrs/202609271801-call-room-schema-and-signaling-endpoints.md`を参照。

```jsonc
{
  "groups": {
    "group_101": {
      "members": { "uid_A": true, "uid_B": true }
    }
  },
  "users": {
    "uid_A": { "status": "busy" },
    "uid_B": {
      "status": "busy",
      // callee側のみ・通話中のみ存在。着信ダイアログ表示のトリガー
      // 「能動的に動いた側（caller）はAPIレスポンスで即座に情報を受け取れる」「受動的に待つ側（callee）だけが、自分の決まった場所を見張ることで誰からでも着信に気づける仕組みが要る」
      "incomingCall": { "roomId": "room_xyz123", "callerUid": "uid_A", "groupId": "group_101", "createdAt": 0 }
    }
  },
  "devices": {
    // 着信を通知する端末。キーはFirebaseのインストールID
    "fid_abc": { "uid": "uid_B", "token": "（FCMトークン）", "platform": "android", "updatedAt": 0 }
  },
  "calls": {
    "room_xyz123": {
      "groupId": "group_101", "caller": "uid_A", "callee": "uid_B",
      "mode": "voip",                // "voip" | "manual"。voipはSDPとICE Candidateを自動で、manualは画面のボタンで交換する
      "status": "calling",           // "calling" | "active" | "ended"
      "endedReason": null,           // "rejected" | "cancelled" | "hangup" | "disconnected"（ended時のみ）
      "endedBy": null,               // 終了操作をしたuid（ended時のみ）
      "createdAt": 0, "answeredAt": null, "endedAt": null,
      "offer": { "sdp": "...", "createdAt": 0 },   // callerのみ書き込み可
      "answer": { "sdp": "...", "createdAt": 0 },  // calleeのみ書き込み可
      "iceCandidates": {
        "caller": { "-pushKey": { "candidate": "...", "sdpMid": "0", "sdpMLineIndex": 0, "createdAt": 0 } },
        "callee": { "-pushKey": { "...": "..." } }
      },
      "heldBy": { "uid_A": true }   // 通話を保留にしている参加者。保留にしていなければ存在しない
    }
  }
}
```

- `groups/{groupId}/members`: グループに属するuidの一覧。同じグループのユーザー同士のみ通話可能（`start` APIがチェック）
- `users/{uid}/status`: `online` / `busy`。`busy`の相手には新規発信できない
- `users/{uid}/incomingCall`: 着信通知。calleeが監視し、着信ダイアログの表示に使う
- `devices/{deviceId}`: 着信を通知する端末とFCMトークン。端末ごとに1件とし、別のアカウントでログインすると持ち主が入れ替わる。読み書きはAPIだけが行い、クライアントからは読めない
- `calls/{roomId}`: 通話セッション本体。`status`/`endedReason`/`endedBy`など管理フィールドは`start`/`accept`/`end` APIのみが書き込む（クライアントの直接書き込みは不可）。`offer`/`answer`/`iceCandidates`はcaller/callee本人がクライアントから直接書き込む（詳細は次項）
- `calls/{roomId}/disconnectedAt/{uid}`: 参加者の接続が切れた時刻。アプリが`onDisconnect()`で予約しておき、強制終了や圏外で接続が切れるとRealtime Databaseのサーバーが書き込む。再接続すると消える。相手のアプリは、これが20秒続くと`end` APIを呼んで通話を終わらせる（理由は`docs/adrs/202612262040-end-call-when-peer-disconnects.md`を参照）

#### API（signaling server）

通話開始・応答・終了はクライアントの直接DB書き込みではなく、`signaling/`が提供するAPIを経由する。詳細は`signaling/README.md`を参照。

- `POST /api/calls/start`: 発信（グループ所属確認・busy判定・roomId発行・TURN資格情報発行）
- `POST /api/calls/[roomId]/accept`: 応答（`calling`→`active`）
- `POST /api/calls/[roomId]/hold`: 保留と再開を相手に伝える
- `POST /api/calls/[roomId]/end`: 終了（拒否/発信取消/通話終了のいずれもこの1本に集約。理由はサーバー側で導出）
- `PUT /api/devices/[deviceId]`、`DELETE /api/devices/[deviceId]`: 着信を受ける端末の登録（ログイン時、トークンの更新時）と削除（ログアウト時）

Offer/Answer/ICE Candidateの交換はAPIを経由せず、発行された`roomId`を使ってクライアント同士が`calls/{roomId}`配下に直接読み書きする（セキュリティルールで境界を強制）。

#### rule

Realtime Databaseのセキュリティルールは`database.rules.json`（リポジトリルート）で管理する。`status`等の管理フィールドはAPI（Admin SDK）からのみ書き込み可能（クライアントの直接書き込みは不可）で、`offer`/`answer`/`iceCandidates`はcaller/callee本人のみ直接書き込みできる。デプロイ手順・Admin SDKのセットアップ手順は`signaling/README.md`を参照。

# 確認フロー

1. Aさん(yWo72LEq7TRiHRsPbfhzDh9Bzd13)からBさん(suyMIoEvFOVy2bBYvWhw4KZSQ753)にflutterアプリで"テスト発信(start call)""をタップする
2. RealTime Databaseが書き換わっていることを確認する

```sh

# ユーザーのstatusを確認
firebase database:get /users --project=voip-env --pretty

# roomを削除
firebase database:remove /calls --project=voip-env -f

# busyのままなら手動でonlineへ戻す（本来はendCallで自動的に行われる）
firebase database:set /users/yWo72LEq7TRiHRsPbfhzDh9Bzd13/status -d '"online"' --project=voip-env -f
firebase database:set /users/suyMIoEvFOVy2bBYvWhw4KZSQ753/status -d '"online"' --project=voip-env -f
# callee側のincomingCallを削除
firebase database:remove /users/suyMIoEvFOVy2bBYvWhw4KZSQ753/incomingCall --project=voip-env -f
```
