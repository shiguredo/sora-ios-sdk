---
name: sora-ios-sdk
description: 時雨堂の WebRTC SFU Sora 向け iOS クライアント SDK (sora-ios-sdk) の利用ガイド。Sora / Configuration / MediaChannel / MediaStream による接続管理、音声・映像の送受信、ソフトミュート / ハードミュート、ステレオ音声出力、Opus パラメーター、カメラ制御、画面キャプチャ、DataChannel メッセージング、RPC、WebRTC 統計情報取得、サイマルキャスト / スポットライト、AudioSession 操作、Swift 6 の並行性要件に関する質問時に使用。
---

# Sora iOS SDK (sora-ios-sdk)

- **バージョン**: `Sora/PackageInfo.swift` の `SDKInfo.version` を参照 (2026.5.1)
- **リポジトリ**: https://github.com/shiguredo/sora-ios-sdk
- **ドキュメント**: https://sora-ios-sdk.shiguredo.jp/
- **API リファレンス**: https://sora-ios-sdk.shiguredo.jp/_static/api/docs/
- **サンプル集**: https://github.com/shiguredo/sora-ios-sdk-samples
- **クイックスタート**: https://github.com/shiguredo/sora-ios-sdk-quickstart

[WebRTC SFU Sora](https://sora.shiguredo.jp) の iOS クライアントアプリケーションを開発するためのライブラリ。Swift 6 言語モードでビルドしている。

## 動作条件

- iOS 14 以降
- アーキテクチャ arm64 (シミュレーターの動作は未保証)
- Xcode 26.6
- WebRTC SFU Sora 2025.2.0 以降

## インストール

Swift Package Manager を利用する。

```swift
.package(url: "https://github.com/shiguredo/sora-ios-sdk.git", from: "2026.5.1")
```

`import Sora` と `import WebRTC` で利用する。

## 基本的な使い方

### 接続の流れ

1. `Configuration` を生成して接続設定を組み立てる
2. `Sora.shared.connect(configuration:webRTCConfiguration:handler:)` で接続する
3. 接続成功時に `MediaChannel` が返る
4. `SoraHandlers.onAddMediaChannel` で `MediaChannel.handlers` の handler property を設定するか、接続成功後に `MediaChannel.handlers` でストリーム追加などのコールバックを登録する (接続の完了前に届くイベントも受け取る handler は `onAddMediaChannel` で設定する)
5. `MediaChannel.disconnect(error:)` で切断する

`Configuration.mediaChannelHandlers` は接続の開始時にコピーされ、接続ごとに独立した `MediaChannelHandlers` として `MediaChannel.handlers` に設定される。接続の開始前に `Configuration.mediaChannelHandlers` へ設定した handler は、その `Configuration` から作るすべての接続で呼ばれる。接続の開始後に `Configuration.mediaChannelHandlers` を変更しても、接続済みの `MediaChannel.handlers` には反映されない。接続ごとの handler は `SoraHandlers.onAddMediaChannel` の中で `MediaChannel.handlers` の handler property に設定する。`MediaChannel.handlers` に新しい `MediaChannelHandlers` を代入すると保持するインスタンスが差し替わり、`Configuration` からコピーした handler は引き継がれないため、他の handler を維持したい場合は handler property を個別に設定する。

`Sora.shared` はシングルトンだが、接続グループやハンドラーを分けたい場合は `Sora()` でインスタンスを生成できる。

### WebRTC 設定

通常は `Configuration.webRTCConfiguration` に ICE サーバーや ICE トランスポートポリシーなどの WebRTC の設定を置く。`Sora.connect` の `webRTCConfiguration` 引数は、接続単位で別の設定を使う場合だけ使う。

- `nil` (省略または明示的な `nil`) のときは `Configuration.webRTCConfiguration` が使われる
- 非 `nil` を指定した場合は `Configuration.webRTCConfiguration` を使わず、`WebRTCConfiguration` 全体を引数の値で置き換える。フィールド単位のマージはしない (`constraints` / `degradationPreference` なども引数側の値になる)
- 一部のフィールドだけを変えたい場合は、`configuration.webRTCConfiguration` を複製して必要なフィールドだけ変更した値を渡す
- 引数を指定しても `MediaChannel.configuration` は渡した `Configuration` の値を返す
- サーバーが offer の `config` で ICE サーバーまたは ICE トランスポートポリシーを指定した場合は、既存挙動どおりサーバーの値が優先される

### sendrecv (双方向)

```swift
import Sora
import WebRTC

var config = Configuration(
  url: URL(string: "wss://sora.example.com/signaling")!,
  channelId: "sora",
  role: .sendrecv)

config.mediaChannelHandlers.onAddStream = { stream in
  // 受信ストリーム。VideoView に描画するなど
  if stream.streamId != config.publisherStreamId {
    let videoView = VideoView()
    stream.videoRenderer = videoView
  }
}

config.mediaChannelHandlers.onDisconnect = { event in
  switch event {
  case .ok(let code, let reason):
    print("normal disconnect: \(code) \(reason)")
  case .error(let error):
    print("abnormal disconnect: \(error)")
  }
}

let task = Sora.shared.connect(configuration: config) { mediaChannel, error in
  if let error {
    print("connect failed: \(error)")
    return
  }
  guard let mediaChannel else { return }
  print("connected: \(mediaChannel.connectionId ?? "")")
}
```

この例はトップレベルコードを前提としている。UIViewController などの `@MainActor` クラス内でコールバックを登録する場合、Swift 6 ではクロージャが MainActor 隔離を継承して実行時 trap になるため、「Swift 6 と並行性」の `@Sendable` / `nonisolated(unsafe)` のパターンを使う。

### recvonly (視聴のみ)

```swift
let config = Configuration(
  url: URL(string: "wss://sora.example.com/signaling")!,
  channelId: "sora",
  role: .recvonly)

Sora.shared.connect(configuration: config) { mediaChannel, error in
  // ...
}
```

### sendonly (配信のみ)

```swift
let config = Configuration(
  url: URL(string: "wss://sora.example.com/signaling")!,
  channelId: "sora",
  role: .sendonly)

Sora.shared.connect(configuration: config) { mediaChannel, error in
  // ...
}
```

### 接続のキャンセル

```swift
let task = Sora.shared.connect(configuration: config) { mediaChannel, error in
  // キャンセル時は error に SoraError.connectionCancelled が渡る
}
task.cancel()
```

`ConnectionTask.state` は `.connecting` / `.completed` / `.canceled` のいずれかになる。

## 主な型

### Sora

```swift
// シングルトン
Sora.shared

// SDK の終了処理。アプリ終了時に必ず呼ぶ必要はない
Sora.finish()

// ログレベル (デフォルトは .info)
Sora.logLevel = .debug

// libwebrtc のログレベル
Sora.setWebRTCLogLevel(.info)
```

`Sora.finish()` はアプリ終了時に呼ぶ必要はない。接続中・接続試行中、`Sora` の生成中、`setWebRTCLogLevel(_:)` の実行中は `preconditionFailure` になる。`disconnect()` は非同期のため、すべての接続で切断処理が終わり接続の登録が解除されるまで待つ (各接続の `onDisconnect` を待つのが確実)。2 回目以降の呼び出しは何もしない。`finish()` の後は `Sora` の生成 (`Sora.shared` の初回アクセスを含む)、`connect(configuration:webRTCConfiguration:handler:)`、`setWebRTCLogLevel(_:)` を呼ぶと `preconditionFailure` になる。`finish()` は SDK の WebRTC ログ出力を停止する。WebRTC 全体のログ設定は元に戻せない。

SDK の WebRTC ログ出力の既定レベルは `.none` で、`Sora.setWebRTCLogLevel(_:)` を呼ばない場合は libwebrtc のログを出力しない。呼び出し後もログレベルを変更できる。libwebrtc の標準エラー出力は `debugSeverity` の既定値に従う。

libwebrtc のログは `RTCInitializeLogging(_:)` によってプロセスで 1 回だけ初期化され、SDK は `Sora.setWebRTCLogLevel(_:)` の呼び出しまたは `Sora` の生成のうち、先に行われた操作で初期化する。すでにログが初期化されている場合 (同じプロセス内で WebRTC を利用する他のコードが `RTCInitializeLogging(_:)` を呼んだ場合や、WebRTC が既にログを出力した場合) は、SDK は libwebrtc のログを出力できず、SDK の `Logger` に警告を出力する。`Sora` の生成経路ではこの警告を非同期で出力し、`Sora.setWebRTCLogLevel(_:)` の経路では同期で出力する。SDK が先に初期化した場合、同じプロセス内で WebRTC を利用する他のコードが後から `RTCInitializeLogging(_:)` を呼んでも、そのログ設定は反映されない。

いずれの場合も `preconditionFailure` にはならない。

libwebrtc 側で削除された `RTCCallbackLogger` や `RTCSetMinDebugLogLevel()` をアプリが直接利用している場合は、代替として `RTCLoggingConfig` と `RTCInitializeLogging(_:)` を使う。`RTCCallbackLogger` はログをコールバックで受け取る API で、`RTCLoggingConfig` のログ出力先に置き換わる。`RTCSetMinDebugLogLevel()` はデバッグ出力の最小 severity を設定する API で、`RTCLoggingConfig.debugSeverity` に置き換わる。

インスタンス API:

| API | 内容 |
| --- | --- |
| `mediaChannels: [MediaChannel]` | 接続中のメディアチャネル |
| `handlers: SoraHandlers` | 接続・切断・音声ルート変更のコールバック |
| `connect(configuration:webRTCConfiguration:handler:) -> ConnectionTask` | 接続する |
| `usesManualAudio: Bool` | 音声ユニットの手動初期化 |
| `audioEnabled: Bool` | 音声ユニットの使用可否 (`usesManualAudio == true` のとき有効) |
| `configureAudioSession(block:)` | `RTCAudioSession` をロックして設定する |
| `setAudioMode(_:options:) -> Result<Void, Error>` | 音声モード・カテゴリ・出力先を変更する |

### SoraHandlers

| プロパティ | 内容 |
| --- | --- |
| `onConnect: ((MediaChannel?, Error?) -> Void)?` | 接続成功・失敗 |
| `onDisconnect: ((MediaChannel, Error?) -> Void)?` | 接続解除 |
| `onAddMediaChannel: ((MediaChannel) -> Void)?` | メディアチャネル追加 |
| `onRemoveMediaChannel: ((MediaChannel) -> Void)?` | メディアチャネル除去 |
| `onChangeAudioRoute: ((RTCAudioSession, AVAudioSession.RouteChangeReason, AVAudioSessionRouteDescription) -> Void)?` | 音声入出力ルート変更 |

### Configuration

`Configuration` は `struct` であり、接続ごとに値を設定する。

接続:

| プロパティ | 型 | 内容 |
| --- | --- | --- |
| `urlCandidates` | `[URL]` | シグナリング URL の候補 |
| `channelId` | `String` | チャネル ID |
| `clientId` / `bundleId` | `String?` | クライアント ID / バンドル ID |
| `role` | `Role` | `.sendonly` / `.recvonly` / `.sendrecv` |
| `connectionTimeout` | `Int` | 接続タイムアウト秒 (デフォルト 30) |
| `disconnectCleanupTimeout` | `Int` | 切断クリーンアップのタイムアウト秒 (デフォルト 30、0 以下は無効・非推奨) |
| `webRTCConfiguration` | `WebRTCConfiguration` | ICE サーバー・ICE トランスポートポリシー・劣化設定 (詳細は「WebRTC 設定」を参照) |

音声:

| プロパティ | 型 | 内容 |
| --- | --- | --- |
| `audioEnabled` | `Bool` | 音声の可否 (デフォルト `true`) |
| `audioCodec` | `AudioCodec` | `.default` (Opus) / `.opus` / `.pcmu` |
| `audioBitRate` | `Int?` | 音声ビットレート |
| `audioOpusParams` | `Encodable?` | `audioCodec == .opus` のときだけ `audio.opus_params` として送信 |
| `audioStereoOutputEnabled` | `Bool` | 受信音声をステレオ再生 (デフォルト `false`) |
| `initialMicrophoneEnabled` | `Bool` | 接続時のマイク有効化 (デフォルト `true`) |
| `bypassVoiceProcessing` | `Bool` | 音声入力処理をバイパス (デフォルト `false`) |
| `audioStreamingLanguageCode` | `String?` | 音声ストリーミングの言語コード |

映像:

| プロパティ | 型 | 内容 |
| --- | --- | --- |
| `videoEnabled` | `Bool` | 映像の可否 (デフォルト `true`) |
| `videoCodec` | `VideoCodec` | `.default` (VP9) / `.vp8` / `.vp9` / `.h264` / `.h265` / `.av1` |
| `videoBitRate` | `Int?` | 映像ビットレート |
| `cameraSettings` | `CameraSettings` | 解像度・フレームレート・カメラ位置・起動有無・外部カメラの `deviceID`・送信する映像の出力サイズとフィットモード |
| `initialCameraEnabled` | `Bool` | 接続時のカメラ起動 (デフォルト `true`) |
| `videoVp9Params` / `videoAv1Params` / `videoH264Params` / `videoH265Params` | `Encodable?` | コーデック固有パラメーター。`videoCodec` と一致するときだけ送信される |

サイマルキャスト / スポットライト:

| プロパティ | 型 | 内容 |
| --- | --- | --- |
| `simulcastEnabled` | `Bool` | サイマルキャストの可否 |
| `simulcastRequestRid` | `SimulcastRequestRid` | 受信する rid (`.unspecified` / `.none` / `.r0` / `.r1` / `.r2`) |
| `isSpotlightEnabled` | `Bool` | スポットライトの可否 |
| `spotlightNumber` | `Int?` | スポットライトの対象人数 |
| `spotlightFocusRid` / `spotlightUnfocusRid` | `SpotlightRid` | フォーカス時 / 非フォーカス時の rid |

DataChannel / シグナリング:

| プロパティ | 型 | 内容 |
| --- | --- | --- |
| `dataChannelSignaling` | `Bool?` | DataChannel 経由のシグナリング |
| `dataChannels` | `Any?` | メッセージング用 DataChannel の定義 (`JSONSerialization` 可能な形式) |
| `ignoreDisconnectWebSocket` | `Bool?` | DataChannel シグナリング利用時に WebSocket 切断を無視する |
| `signalingConnectMetadata` | `Encodable?` | `type: connect` に含めるメタデータ |
| `signalingConnectNotifyMetadata` | `Encodable?` | `type: connect` に含める通知用メタデータ |

ネットワーク / セキュリティ:

| プロパティ | 型 | 内容 |
| --- | --- | --- |
| `proxy` | `Proxy?` | HTTP プロキシ |
| `caCertificate` | `String?` | サーバー証明書検証用の CA 証明書 (PEM) |
| `insecure` | `Bool` | サーバー証明書検証をスキップする (開発・検証目的のみ) |
| `forwardingFilters` | `[ForwardingFilter]?` | リスト形式の転送フィルター |

イベントハンドラ:

| プロパティ | 型 |
| --- | --- |
| `mediaChannelHandlers` | `MediaChannelHandlers` |
| `webSocketChannelHandlers` | `WebSocketChannelHandlers` |

パブリッシャー (通常は変更不要):

| プロパティ | 内容 |
| --- | --- |
| `publisherStreamId` | 送信ストリーム ID |
| `publisherVideoTrackId` / `publisherAudioTrackId` | 送信トラック ID |

### MediaChannel

接続情報:

| プロパティ | 内容 |
| --- | --- |
| `configuration` | connect に渡した `Configuration` (`webRTCConfiguration` 引数の値は反映されない)。`mediaChannelHandlers` は接続の開始時にコピーされるため、接続後にこの `Configuration` の `mediaChannelHandlers` を変更しても配送には反映されない |
| `state` | `ConnectionState` (`.connecting` / `.connected` / `.disconnecting` / `.disconnected`) |
| `isAvailable` | `state == .connected` |
| `clientId` / `bundleId` / `connectionId` | 接続後に設定される ID |
| `contactUrl` / `connectedUrl` | 最初に `type: connect` を送った URL / 接続中の URL |
| `connectionStartTime` / `connectionTime` | 接続開始時刻 / 接続時間 (秒) |
| `connectionCount` / `publisherCount` / `subscriberCount` | 同チャネルの接続人数。getter は SDK 内部の lock で保護され、任意のスレッドから読める。3 つの getter をまとめて読むスナップショット API はない。同じ notify の 4 値は `onReceiveSignalingJSON` で受信できる |
| `streams` / `mainStream` / `senderStream` / `receiverStreams` | ストリーム |
| `native` | 内部の `RTCPeerConnection` |
| `handlers` | `MediaChannelHandlers` |

操作:

```swift
// 切断する。error に nil を渡すと正常切断
mediaChannel.disconnect(error: nil)

// WebRTC 統計情報を取得する
mediaChannel.getStats { result in
  switch result {
  case .success(let statistics):
    print(statistics.jsonObject)
  case .failure(let error):
    print(error)
  }
}

// DataChannel でメッセージを送信する (label は # 始まり)
let sendMessageError: Error? = mediaChannel.sendMessage(label: "#spam", data: Data("hello".utf8))

// 音声ハードミュート (マイクインジケーターを消灯する)
let audioHardMuteError: Error? = mediaChannel.setAudioHardMute(true)

// 音声ソフトミュート (デジタルサイレンスを送る)
let audioSoftMuteError: Error? = mediaChannel.setAudioSoftMute(true)

// 映像ソフトミュート (黒塗りフレームを送る)
let videoSoftMuteError: Error? = mediaChannel.setVideoSoftMute(true)

// 映像ハードミュート (カメラを停止する)
try await mediaChannel.setVideoHardMute(true)

// 画面キャプチャの開始 / 停止
try await mediaChannel.startScreenCapture(settings: ScreenCaptureSettings(targetFPS: 15))
await mediaChannel.stopScreenCapture()
let active: Bool = mediaChannel.isScreenCaptureActive()

// RPC
let response = try await mediaChannel.rpc(
  method: RequestSimulcastRid.self,
  params: RequestSimulcastRidParams(rid: .r0)
)
```

### MediaChannelHandlers

| プロパティ | 内容 |
| --- | --- |
| `onConnect: ((Error?) -> Void)?` | 接続試行の終了 (成功時は `nil`、接続成立前の切断・失敗時はエラー) |
| `onDisconnect: ((SoraCloseEvent) -> Void)?` | 接続解除 |
| `onAddStream: ((MediaStream) -> Void)?` | ストリーム追加 |
| `onRemoveStream: ((MediaStream) -> Void)?` | ストリーム除去 |
| `onReceiveSignalingJSON: ((String) -> Void)?` | シグナリング受信 (JSON 文字列) |
| `onDataChannel: ((MediaChannel) -> Void)?` | メッセージング用 DataChannel がすべて OPEN |
| `onDataChannelOpened: ((MediaChannel, String) -> Void)?` | ラベルごとの DataChannel OPEN |
| `onDataChannelMessage: ((MediaChannel, String, Data) -> Void)?` | DataChannel メッセージ受信 |

`Configuration.mediaChannelHandlers` に保持される instance は参照型だが、`MediaChannel` は接続の開始時に handler property をコピーした接続ごとの instance を `MediaChannel.handlers` に設定する。このため、一方の接続で `MediaChannel.handlers` に設定した handler が別の接続で呼ばれることはない。

- 接続の開始前の設定: `config.mediaChannelHandlers.onDisconnect = ...` のように設定する。接続の開始時にコピーされるため、その `Configuration` から作るすべての接続の配送で呼ばれる
- 接続ごとの設定: `SoraHandlers.onAddMediaChannel` の中で `mediaChannel.handlers.onDisconnect = ...` のように設定する。この時点は非同期の接続処理より前なので、接続の完了前に届く signaling も取り逃さない
- 接続の開始後に `config.mediaChannelHandlers` を変更しても、接続済みの `mediaChannel.handlers` には反映されない。接続の途中から handler を効かせたい場合は `mediaChannel.handlers` の handler property を設定する (次の配送から反映される)
- `mediaChannel.handlers = ...` に新しい `MediaChannelHandlers` を代入すると保持するインスタンスが差し替わり、`Configuration` からコピーした handler は引き継がれない。他の handler を維持したい場合は handler property を個別に設定する

### MediaStream

`MediaStream` はプロトコルであり、SDK 内部の実装が渡される。

| プロパティ / メソッド | 内容 |
| --- | --- |
| `streamId` / `creationTime` / `mediaChannel` | ストリーム情報 |
| `videoEnabled` / `audioEnabled` | 送受信の可否 (ソフトミュート相当。マイクは止まらない) |
| `hasVideoTrack` / `hasAudioTrack` | トラックの有無 |
| `remoteAudioVolume: Double?` | 受信音量 (0 から 10) |
| `videoFilter` / `videoRenderer` | 映像フィルター / 描画先 |
| `addAudioTrackSink(_:)` / `removeAudioTrackSink(_:)` | 受信 PCM の取得 |
| `send(videoFrame:)` | 映像フレームを送信する |
| `handlers` | `MediaStreamHandlers` (`onSwitchVideo` / `onSwitchAudio`) |
| `terminate()` | 終了処理 |

## 音声

### ステレオ音声出力

`Configuration.audioStereoOutputEnabled` を `true` にすると、受信した Opus 音声をステレオで再生できる。既定値は `false` で、従来のモノラル出力を維持する。

```swift
var configuration = Configuration(
  urlCandidates: [url],
  channelId: channelId,
  role: .recvonly)
configuration.audioStereoOutputEnabled = true
```

役割ごとの音声入力:

- `recvonly` ではマイク入力を初期化しない。マイク権限も必要ない
- `sendonly` と `sendrecv` ではマイク入力を初期化する。`initialMicrophoneEnabled` と `MediaChannel.setAudioHardMute(_:)` で制御できる

制約:

- Voice Processing I/O の代わりに RemoteIO を利用するため、AEC と AGC は利用できない
- `bypassVoiceProcessing` の指定は無視される
- `audioEnabled == false` または `audioCodec == .pcmu` とは併用できない。`.default` でも Answer の受信方向に Opus がなければ接続に失敗する
- SDK が管理する音声接続全体でステレオ接続は 1 つだけ。他の音声接続とは同時に利用できない
- Bluetooth HFP はモノラル。A2DP はステレオ出力を利用できるが、SDK は route を自動で切り替えない
- 接続後に `setAudioMode(.voiceChat(...))` を呼ぶとモノラルへ切り替わる場合がある

`recvonly` のマイク権限不要化と、ステレオ送信側の入力制御には、RemoteIO の手動入力初期化とハードミュートに対応した WebRTC-Build が必要となる。`Package.swift` は m160.8195.0.1 を参照している。

### ミュート

- ソフトミュート: `MediaChannel.setAudioSoftMute(_:)` / `setVideoSoftMute(_:)`。トラックを無効にしてデジタルサイレンス / 黒塗りフレームを送る
- ハードミュート: `MediaChannel.setAudioHardMute(_:)` / `setVideoHardMute(_:)`。マイクやカメラを停止してプライバシーインジケーターを消す
- 接続時の状態: `initialMicrophoneEnabled` / `initialCameraEnabled` で指定する

### AudioSession

```swift
// AVAudioSession をロックして設定する
Sora.shared.configureAudioSession {
  // RTCAudioSession のプロパティを操作する
}

// 音声モードを変更する (接続完了後に呼ぶ)
let result = Sora.shared.setAudioMode(.videoChat)
```

`AudioMode` は `.default(category:output:)` / `.videoChat` / `.voiceChat(output:)`、`AudioOutput` は `.default` / `.speaker`。

### 受信 PCM の取得

`RTCAudioTrackSink` を実装し、`MediaStream.addAudioTrackSink(_:)` で関連付ける。`onData` は libwebrtc の音声処理スレッドで 10 ms ごとに呼ばれるため、時間のかかる処理をしてはいけない。

## 映像

### カメラ設定

`CameraSettings` で解像度・フレームレート・カメラ位置・起動有無・`deviceID`・送信するカメラ映像の出力サイズとフィットモードを指定する。

```swift
config.cameraSettings = CameraSettings(
  resolution: .hd720p,
  frameRate: 30,
  position: .front,
  isEnabled: true,
  width: 720,
  height: 1280,
  fitMode: .contain)
```

`width` / `height` は送信するカメラ映像の出力サイズ (ピクセル) で、カメラ映像を最終的に表示する向きで指定する。両方に 2 以上の偶数を指定した場合だけ有効になり、片方だけの指定、1 以下、奇数は未指定として扱う。`RTCVideoSource` はフレームの寸法を 2 の倍数に丸めるため、奇数や 1 は有効にならない。`resolution` はカメラの取得フォーマットの選択にだけ使い、出力サイズには影響しない。

`fitMode` は `.contain` と `.cover` の 2 種類で、既定値は `.cover`。

- `.contain`: 映像全体が出力サイズに収まるように拡大縮小し、余った領域を黒で埋める
- `.cover`: 出力サイズいっぱいになるように拡大縮小し、はみ出した部分を中央基準で切り取る

出力サイズを指定しない場合は変換せず、カメラの取得フォーマットのサイズをそのまま送信する。これは既定の挙動である。設定は接続時のカメラ起動、ハードミュート解除時の再開、`CameraVideoCapturer.flip(_:completionHandler:)` をまたいで維持される。公開 API の `start` / `restart` / `change` は直近の設定を維持するため、直前の接続で指定した出力サイズとフィットモードが適用される。接続中に出力サイズやフィットモードを変更する API は無い。

`contain` / `cover` とも、変換したフレームは出力サイズの新しいバッファへ実体化してから送信する。変換する場合はフレームごとに出力サイズのバッファを確保する (プールから取得する) ため、変換しない場合より CPU とメモリを使う。`width` / `height` は SDK が変換した直後のサイズであり、最終的なエンコード解像度は送信設定 (`scaleResolutionDownTo` など) でさらに小さくなることがある。

iPadOS 17.0 以降の USB-C 搭載 iPad では、USB 接続の外部カメラ (UVC) を映像入力として使える。外部カメラは `AVCaptureDevice.position` が `.unspecified` になるため、`position` ではなく `CameraVideoCapturer.devices` から取得した `AVCaptureDevice.uniqueID` を `deviceID` に指定する。`deviceID` を指定した場合は `position` より優先される。`deviceID` に一致するカメラが見つからない場合は、`position` にフォールバックせずカメラを起動しない。接続経路ではエラーログだけを出力し、接続自体は成功して映像が送信されない状態になるため、接続前に `CameraVideoCapturer.devices` で `deviceID` を確認する。ハードミュート解除の経路では `SoraError.cameraError` を返す。

```swift
// 外部カメラを uniqueID で選ぶ (USB-C 搭載 iPad の iPadOS 17.0 以降)
// 外部カメラが見つからない場合は既存の設定 (position など) を変更しない
if #available(iOS 17.0, *) {
  if let external = CameraVideoCapturer.devices.first(where: { $0.deviceType == .external }) {
    config.cameraSettings.deviceID = external.uniqueID
  }
}
```

`CameraVideoCapturer.devices` は iPadOS 17.0 以降 (USB-C 搭載 iPad) で外部カメラを含む。外部カメラには front / back の区別がないため、`CameraVideoCapturer.device(for:)` では取得できず、`CameraVideoCapturer.flip(_:completionHandler:)` はエラーを返す。外部カメラを物理的に回転させた場合の回転補正は対象外である。

解像度は `.qvga240p` (320x240) / `.vga480p` (640x480) / `.qhd540p` (960x540) / `.hd720p` (1280x720) / `.hd1080p` (1920x1080) / `.uhd2160p` (3840x2160) / `.uhd3024p` (4032x3024)。

### カメラ操作

```swift
// 利用可能なデバイス
let devices = CameraVideoCapturer.devices
let front = CameraVideoCapturer.front
let back = CameraVideoCapturer.back
let current = CameraVideoCapturer.current

// 解像度に近いフォーマットを取得する
let device = CameraVideoCapturer.device(for: .back)!
let format = CameraVideoCapturer.format(width: 1280, height: 720, for: device, frameRate: 30)!

// 起動 / 停止 / 再起動 / 設定変更
current?.start(format: format, frameRate: 30) { error in /* ... */ }
current?.stop { error in /* ... */ }
current?.restart { error in /* ... */ }
current?.change(format: format, frameRate: 60) { error in /* ... */ }

// フロント / リアを切り替える
CameraVideoCapturer.flip(current!) { error in /* ... */ }
```

`CameraVideoCapturer.handlers.onCapture` で生成フレームを加工できる。

カメラ操作 (`start` / `stop` / `restart` / `change` / `flip`) は SDK 内部で直列化される。`CameraVideoCapturer.current` (static) と instance の `isRunning` / `format` / `frameRate` / `stream` は内部の owner が、`device` は instance の lock 付き storage が、`handlers` は型全体で共有する lock 付き storage が `NSLock` で保護して公開している。

`CameraVideoCapturer.stream` は capturer が `MediaStream` を強参照しないため、利用者が `MediaStream` を保持する必要がある。

### 画面キャプチャ

ReplayKit を利用してアプリ内画面を配信する。他アプリの画面、ホーム画面、全画面は取得できない。

現行の ReplayKit 経路で他アプリの画面を配信するには Broadcast Upload Extension が必要で、SDK はこの構成を提供していない。

```swift
try await mediaChannel.startScreenCapture(
  settings: ScreenCaptureSettings(
    targetFPS: 15,
    videoSampleBufferTransformer: { sampleBuffer in sampleBuffer },
    onRuntimeError: { error in print(error) }))
await mediaChannel.stopScreenCapture()
```

同一送信ストリームでカメラと画面キャプチャは同時に使えない。`initialCameraEnabled = false` にするか、`setVideoHardMute(true)` でカメラを止めてから開始する。

ReplayKit の録画はプロセス全体で共有される。画面キャプチャの開始に失敗した場合でも SDK が録画の停止を試みるため、ホストアプリが同時に `RPScreenRecorder` を使用していると、その録画を停止することがある。ReplayKit には録画の所有者を照会する API がないため、SDK は自身が `startCapture` を発行した後の録画を SDK 所有として扱う。通常の開始経路では、開始要求の時点で既に録画中の場合は停止しない。停止に失敗した場合は、同じ接続の `stopScreenCapture()` による停止に成功するまで、以後の画面キャプチャ開始がエラーになり、`isScreenCaptureActive()` は true を返す。停止に失敗した接続の解放時にも SDK は最後の停止を試み、それにも失敗すると、その接続の recorder の所有権は放棄され、隔離だけが残る。後続の接続の開始要求が recorder の開始処理まで進むと、SDK は残った recorder の停止を開始要求ごとに 1 回だけ試み、録画が停止していることを確認できた場合だけ隔離を解除して開始する。確認できない場合は開始がエラーになり、隔離は維持される。停止に失敗した接続の解放直後は、前の接続の最後の停止試行と所有権の解放が終わるまで、開始が別の接続の使用中として失敗することがある。その場合は開始を再試行する。この回復経路でも、開始要求の時点でホストアプリが開始していた録画を停止することがある。

`videoSampleBufferTransformer` は SDK 内部の送信キュー上で呼ばれる。`targetFPS` による間引きで破棄されるフレームと、送信処理中のために破棄されるフレーム、キャプチャ停止中と切断中のフレームでは呼ばれない。引数と戻り値の `CMSampleBuffer` の所有権は SDK に委ねられ、戻り値の buffer が保持する pixel buffer は送信のために SDK が retain する。戻り値を返した後にその buffer を書き換えないこと。

### 描画

`VideoView` (`UIView`) を `MediaStream.videoRenderer` に設定する。`VideoRenderer` プロトコルを実装した独自ビューも利用できる。`VideoView.connectionMode` で切断時の挙動 (`.auto` / `.autoClear` / `.manual`) を指定する。

`VideoRenderer` の callback (`onAdded` / `render` / `onChange(size:)` / `onSwitch` / `onRemoved` / `onDisconnect`) はすべて main queue で呼ばれる。`videoRenderer` の setter は callback の配送完了を待たない。同じ instance を再設定した場合と `nil` を `nil` へ代入した場合は何も配送せず、別の instance へ交換した場合は以前の renderer に `onRemoved` が 1 回配送される。`videoRenderer` の getter / setter は内部の lock で直列化されるため、どのスレッドから呼んでもよい。`terminate()` の後に新しい renderer を設定しても何も配送されず (`nil` の代入による取り外しは可能)、`onDisconnect` は `terminate()` を呼んだ時点の renderer に配送される。renderer へ配送するフレームは、配送待ちが上限に達すると破棄される。

`VideoFilter` プロトコルを実装して `MediaStream.videoFilter` に設定すると、送信する映像フレームを加工できる。`filter(videoFrame:)` はストリームごとの直列 executor 上で呼ばれるため、同じストリームで同時に 2 つのフレームが filter へ入ることはない。同じ instance を複数のストリームへ設定した場合の排他は利用者の責任となる。

`MediaStream.send(videoFrame:)` はフレームを内部の ingress へ投入して戻る。フィルターの実行と `RTCVideoSource` への配送は非同期に行われ、配送の完了は待たない。呼び出し側はフレームの所有権を SDK へ移し、`send` が戻った後にフレームとそれが保持する画素データを参照・変更してはならない。映像トラックを持たないストリーム (video source が `nil`) ではフレームは配送されず、フィルターも呼ばれない。処理が滞留している場合、上限を超えて到着したフレームは破棄される。`terminate()` の後に到着したフレームも配送されない (`terminate()` は冪等で、`onDisconnect` は 1 回だけ配送される)。

## DataChannel メッセージング

`Configuration.dataChannels` に `JSONSerialization` 可能な形式で定義する。label は `#` 始まりにする。

```swift
config.dataChannelSignaling = true
config.dataChannels = [[
  "label": "#spam",
  "direction": "sendrecv",
  "compress": true,
]]
```

送信は `MediaChannel.sendMessage(label:data:)`、受信は `MediaChannelHandlers.onDataChannelMessage` で行う。対象ラベルが OPEN になるまで送信できないため、`onDataChannelOpened` を待つ。

## RPC

`MediaChannel.rpc(method:params:isNotificationRequest:timeout:)` は async / await で呼ぶ。利用可能なメソッドは `SignalingOffer.rpcMethods` で確認できる。

| メソッド型 | 内容 |
| --- | --- |
| `RequestSimulcastRid` | 受信するサイマルキャスト rid を変更する |
| `RequestSpotlightRid` | スポットライトの rid を指定する |
| `ResetSpotlightRid` | スポットライトの rid をリセットする |
| `PutSignalingNotifyMetadata` | シグナリング通知メタデータを設定する |
| `PutSignalingNotifyMetadataItem` | メタデータの特定キーに値を設定する |

ジェネリックなメソッド (`PutSignalingNotifyMetadata` / `PutSignalingNotifyMetadataItem`) は、actor / Task 境界へ渡す場合に限り Sendable 版の型が別に存在する (`SendablePutSignalingNotifyMetadata` / `SendablePutSignalingNotifyMetadataItem`)。メソッド名は同じで、型パラメータに `Sendable` を要求する。

サーバーがエラー応答を返した場合は `SoraError.rpcServerError(detail:)` が throw される。`detail.data` は JSON-RPC 2.0 の `error.data` を表す `JSONValue?` で、サーバーが返したときだけ入る (省略された場合は `nil`、`null` の場合は `.null`)。

```swift
do {
  _ = try await mediaChannel.rpc(
    method: RequestSimulcastRid.self,
    params: RequestSimulcastRidParams(rid: .r0)
  )
} catch SoraError.rpcServerError(let detail) {
  print(detail.code, detail.message)
  // data は JSON-RPC 2.0 の任意フィールド。省略された場合は nil、null の場合は .null になる
  if case .some(.object(let fields)) = detail.data {
    print(fields)
  }
}
```

### Sendable な RPC

`MediaChannel.sendableRPC(method:params:isNotificationRequest:timeout:)` は、params と result を actor 境界や `Task` の `@Sendable` closure へ渡したい場合に使う。`MediaChannel.rpc` とは別名で、引数と戻り値の形は同じだが、`SendableRPCMethodProtocol` に準拠したメソッドだけを呼べ、戻り値は `SendableRPCResponse<M.Result>?` になる。notification は `nil` を返す。

| Sendable なメソッド型 | 内容 |
| --- | --- |
| `RequestSimulcastRid` / `RequestSpotlightRid` / `ResetSpotlightRid` | 組み込みメソッド。新旧両方の protocol へ準拠している |
| `SendablePutSignalingNotifyMetadata<Metadata>` | `Metadata` が `Codable & Sendable` の場合に使う |
| `SendablePutSignalingNotifyMetadataItem<Metadata, Value>` | `Metadata` が `Decodable & Sendable`、`Value` が `Encodable & Sendable` の場合に使う |

```swift
// 利用者定義の RPC メソッドは SendableRPCMethodProtocol へ準拠させる
struct MyParams: Encodable, Sendable { let message: String }
struct MyResult: Decodable, Sendable { let message: String }

enum MyRPCMethod: SendableRPCMethodProtocol {
  typealias Params = MyParams
  typealias Result = MyResult
  static let name = "2025.2.0/MyRPCMethod"
}

let response = try await mediaChannel.sendableRPC(
  method: MyRPCMethod.self,
  params: MyParams(message: "ping")
)
// response は Sendable のため Task や actor 境界を越えて受け渡せる
if let result = response?.result {
  print(result.message)
}
```

既存の `RPCMethodProtocol` の制約は変えていない。非 Sendable な params / result を使う既存の利用者定義メソッドは、そのまま `MediaChannel.rpc` を使う。

## 統計

```swift
mediaChannel.getStats { result in
  switch result {
  case .success(let statistics):
    for entry in statistics.entries {
      print(entry.type, entry.id, entry.values)
    }
  case .failure(let error):
    print(error)
  }
}
```

actor / Task 境界へ統計を渡す場合は `getStatsSnapshot(handler:)` / `getStatsSnapshot()` を使う。
`getStatsSnapshot(handler:)` が handler へ渡す値と `getStatsSnapshot()` が返す値は immutable で
deep Sendable な `StatisticsSnapshot` で、値は `[String: JSONValue]` として保持される
(`Statistics` は mutable class のため、そのまま境界を越えて渡せない)。

```swift
let snapshot = try await mediaChannel.getStatsSnapshot()
for entry in snapshot.entries {
  print(entry.type, entry.id, entry.values)
}

// 数値は `JSONValue.decimal` として入る (Double 由来の小数は `JSONSerialization` を経由するため、
// `NSDecimalNumber` 経由の値と表記が変わることがある)。`NSNumber` のキャストは使えない。
let outbound = snapshot.entries.first { $0.type == "outbound-rtp" }
if case .decimal(let bytesSent)? = outbound?.values["bytesSent"] {
  print("bytesSent: \(bytesSent)")
}
```

`getStatsSnapshot()` を呼び出している間は `MediaChannel` が保持される。そのため `deinit` による
切断は完了まで遅延し、`await` を終わらせる手段はタスクのキャンセルだけになる (`rpc` のような
timeout はない)。snapshot API では、`MediaChannel` の解放開始後に成功を返さない保証
(`MediaChannel is unavailable`) を `getStatsSnapshot(handler:)` が返す (async 版は呼び出し中
`MediaChannel` を保持するためこの失敗を返さない。legacy の `getStats(handler:)` も同じ失敗を
返す)。

## 切断イベント

`MediaChannelHandlers.onDisconnect` で `SoraCloseEvent` を受け取る。例は接続の開始前に `Configuration.mediaChannelHandlers` へ設定する形である。接続の開始後に設定する場合は `MediaChannel.handlers.onDisconnect` を使う (`Configuration.mediaChannelHandlers` の変更は接続済みの接続には反映されない)。

```swift
config.mediaChannelHandlers.onDisconnect = { event in
  switch event {
  case .ok(let code, let reason):
    // 正常切断 (WebSocket の 1000 など)
  case .error(let error):
    // 異常切断 (SoraError.webSocketError など)
  }
}
```

再接続は SDK では自動で行わない。異常切断を契機にアプリ側で再接続する。

切断要求が SDK 内部の切断処理に引き渡されないまま `Configuration.disconnectCleanupTimeout` (既定 30 秒、
0 以下は無効・非推奨) を経過すると、SDK が強制切断します。この場合は
`.error(SoraError.disconnectCleanupTimeout(original:))` が届き、`original` にはタイムアウト前に
確定していた切断理由が入ります。接続試行中にタイムアウトした場合は `onConnect` にも同じ
エラーが渡されます。タイムアウトの判定は、切断要求が SDK 内部の切断処理に引き渡されるまでの
待ち時間だけを対象にします。通知は MediaChannel の切断準備とカメラ停止の完了後です
(WebSocket のクローズ完了は待ちません)。

## Swift 6 と並行性

SDK 本体は Swift 6 言語モードでビルド・ CI 検証している。`Package.swift` の `swift-tools-version` は 6.3 で、package initializer の `swiftLanguageModes: [.v6]` により Swift 6 言語モードを宣言している。このため SwiftPM で取り込んだ場合もパッケージ側へ適用される言語モードは Swift 6 になり、利用側で言語モードを指定する必要はない。manifest を読むために SwiftPM 6.3 以降 (Xcode 26.6 以降に同梱) が必要になる。利用側のアプリを Swift 6 言語モードでビルドする場合は、次の点に注意する。

### Sendable 準拠

SDK が公開型に `Sendable` 準拠を追加しているため、利用側で独自に `Sendable` 準拠を追加していた場合は削除が必要になる。

- `Sendable`
  - 設定: `MediaConstraints` / `DegradationPreference` / `SDPSemantics` / `ICETransportPolicy` / `Configuration.Spotlight` / `ForwardingFilterRuleField` / `ForwardingFilterRuleOperator` / `ForwardingFilterAction` / `ForwardingFilterRule`
  - 接続と切断: `ConnectionState` / `ConnectionTask.State` / `SoraCloseEvent` / `Sora` / `SoraHandlers`
  - 音声: `AudioMode` / `AudioOutput`
  - カメラ: `CameraSettings` / `CameraSettings.Resolution` / `CameraSettings.FitMode` / `CameraVideoCapturer`
  - ログ: `LogType` / `LogLevel` / `Log` / `Logger.Group` / `Logger`
  - 映像表示: `VideoViewConnectionMode`
  - WebSocket とシグナリング: `WebSocketMessage` / `SignalingAnswer` / `SignalingUpdate` / `SignalingReOffer` / `SignalingReAnswer` / `SignalingSwitched` / `SignalingRedirect` / `SignalingClose` / `SignalingPing` / `SignalingPong` / `SignalingDisconnect`
  - RPC と JSON: `RPCErrorDetail` / `JSONValue` / `SendableRPCResponse` / `RequestSimulcastRidParams` / `RequestSpotlightRidParams` / `ResetSpotlightRidParams` / `RequestSimulcastRidResult` / `RequestSpotlightRidResult` / `ResetSpotlightRidResult` / `PutSignalingNotifyMetadataParams` (`Metadata` が `Sendable` の場合) / `PutSignalingNotifyMetadataItemParams` (`Value` が `Sendable` の場合)
  - 統計: `StatisticsSnapshot` / `StatisticsEntrySnapshot`
  - イベント購読: `SoraEvent` / `SoraEventKind` / `SoraEventError` / `SoraAudioPortSnapshot` / `SoraAudioRouteSnapshot` / `SoraAudioRouteEvent`
  - その他: `Role` / `AudioCodec` / `VideoCodec` / `Rid` / `SimulcastRid` / `SimulcastRequestRid` / `SpotlightRid` / `AspectRatio` / `WebSocketStatusCode` / `TLSSecurityPolicy` / `SignalingRole` / `DeviceInfo` / `Proxy`
- `Sendable` ではない: `Configuration` / `MediaChannel` / `MediaStream` / `MediaChannelHandlers` / `Statistics` / `VideoView` など

`SoraCloseEvent` は `Sendable` だが、`SoraCloseEvent.error` が運ぶ `Error` の実体が `Sendable` であることまでは保証しない。標準ライブラリの `Error: Sendable` に依存するため、可変状態を持つ `Error` を載せた値を actor 境界へ渡す場合は利用側で注意する。

`MediaChannel` や `MediaStream` を `Task` や別 actor へそのまま渡すことはできない。`@MainActor` の型や `Task { @MainActor in ... }` に閉じ込めるなど、利用側で隔離する。

### コールバックのスレッド

コールバックの呼び出し元スレッドは保証されない。UI 更新や共有状態の変更は main queue / main actor へ束ねる。

- `SoraHandlers` / `MediaChannelHandlers` の各コールバック (`onConnect` / `onDisconnect` / `onAddStream` / `onDataChannel` など)
- `Sora.connect(configuration:webRTCConfiguration:handler:)` の引数 handler も、接続を開始したスレッドとは異なるスレッドから呼ばれ得る (接続成功・設定エラー・接続失敗のいずれの経路でも)
- `MediaStreamHandlers` の `onSwitchVideo` / `onSwitchAudio`
- `RTCAudioTrackSink.onData` は libwebrtc の音声処理スレッド (10 ms ごと)
- `CameraVideoCapturer.handlers.onCapture` はカメラキャプチャスレッド
- `VideoRenderer` の callback (`onAdded` / `render` / `onChange(size:)` / `onSwitch` / `onRemoved` / `onDisconnect`) はすべて SDK が main queue へ配送する
- `Logger.onOutputHandler` はログを出力した executor で同期的に呼ばれる (queue への hop は行わない)。複数の executor から並行に呼ばれ得るため、handler 側の排他は利用者の責任になる。handler の中から Logger の設定変更と再出力ができるが、同じログを再出力すると無限再帰になるため、再入の制御は利用者の責任になる
- `Logger` の設定 (`level` / `groups` / `onOutputHandler`) と `Sora.logLevel` は SDK 内部の lock で保護され、任意の executor から読み書きできる。`@MainActor` のクラスの中で `onOutputHandler` を設定する場合は、closure が MainActor 隔離を継承するため隔離を外す必要がある (下の「コールバックを Swift 6 で扱う」を参照)
- ハンドラの設定 (`SoraHandlers` / `MediaChannelHandlers` / `WebSocketChannelHandlers` / `CameraVideoCapturerHandlers` / `MediaStreamHandlers` のイベントハンドラのプロパティと `MediaChannel.handlers` の参照) は SDK 内部の lock で排他され、任意の executor から行える。callback が呼ばれるスレッドの保証は変わらない
- `MediaChannel.handlers` は接続ごとに独立したインスタンスであり、`Configuration.mediaChannelHandlers` は接続の開始時にコピーされる。接続の開始後に `Configuration.mediaChannelHandlers` を変更しても、接続済みの `MediaChannel.handlers` には反映されない。接続の途中から設定したい場合は `MediaChannel.handlers` の handler property を設定する。`MediaChannel.handlers` に新しい `MediaChannelHandlers` を代入すると保持するインスタンスが差し替わり、`Configuration` からコピーした handler は引き継がれない

### コールバックを Swift 6 で扱う

`@MainActor` のクラス (UIViewController など) の中でコールバッククロージャを書くと、クロージャが MainActor 隔離を継承する。SDK はシグナリングスレッドなどからコールバックを呼ぶため、そのままでは Swift 6 の実行時隔離チェックで `EXC_BREAKPOINT` になる。クロージャに `@Sendable` を付けるか、`nonisolated` な関数へ処理を分離して隔離を外す。

非 Sendable な `MediaChannel` を `Task` へ渡す場合は `nonisolated(unsafe) let` を使い、`Task { @MainActor in ... }` で main actor へ移す。

```swift
_ = Sora.shared.connect(configuration: config) { @Sendable [weak self] mediaChannel, error in
  // MediaChannel は非 Sendable のため nonisolated(unsafe) で Task へ渡す
  nonisolated(unsafe) let channel = mediaChannel
  Task { @MainActor in
    guard let self else { return }
    if let channel {
      self.mediaChannel = channel
    }
  }
}
```

`@preconcurrency import Sora` は Sendable 関連の診断を抑止する暫定対応であり、サンプル集とクイックスタートでも使われている。`MediaChannel` / `MediaStream` の参照は非 Sendable のため、legacy の handler API を使う間はこの暫定対応が必要になる。イベントは `Sora.subscribeEvents(bufferingPolicy:)` / `MediaChannel.subscribeEvents(bufferingPolicy:)` が Sendable な `SoraEvent` として配送するため、購読側では暫定対応が不要になる。

`MediaChannelHandlers` のコールバックも同じ考え方で扱う。

```swift
// UIViewController などの @MainActor クラス内
config.mediaChannelHandlers.onAddStream = { @Sendable [weak self] stream in
  // MediaStream は非 Sendable のため nonisolated(unsafe) で Task へ渡す
  nonisolated(unsafe) let stream = stream
  Task { @MainActor in
    guard let self else { return }
    self.attach(stream: stream)
  }
}

config.mediaChannelHandlers.onDisconnect = { @Sendable [weak self] event in
  Task { @MainActor in
    guard let self else { return }
    self.handleDisconnect(event)
  }
}
```

### イベントの購読

接続と `Sora` インスタンスのイベントを `AsyncStream` で購読できる。legacy の handler API は互換のために維持され、新しい購読 API は同じ配送点から対応するイベントを配送する。

| 購読 | 配送されるイベント |
| --- | --- |
| `Sora.subscribeEvents(bufferingPolicy:)` | `mediaChannelAdded` / `mediaChannelRemoved` / `audioRouteChanged` と、このインスタンスが開始した接続の `connected` / `connectFailed` / `disconnected` |
| `MediaChannel.subscribeEvents(bufferingPolicy:)` | `connected` / `connectFailed` / `streamAdded` / `streamRemoved` / `videoEnabledChanged` / `audioEnabledChanged` / `signalingReceivedJSON` / `dataChannelOpened` / `dataChannelAvailable` / `dataChannelMessage` / `disconnected` |

- 購読者ごとに独立した `AsyncStream` を返す。buffer / drop 方針 / 終端は購読者ごとに独立し、1 つの購読を解除しても他の購読者へ影響しない
- buffer は既定で `SoraEvent.defaultBufferSize` 件で、あふれた場合は最も古いイベントが破棄される。`SoraEvent.sequence` で欠落を検出できる
- 購読を開始する前に配送されたイベントは届かない (buffer は購読ごとに作られる)。接続前に購読を開始すれば `mediaChannelAdded` と接続結果を取り逃さない
- 購読の解除は、購読している `Task` の cancel、購読に使った `AsyncStream` への参照の解放、接続の終了 (`MediaChannel`)、または `Sora` インスタンスの解放
- `MediaChannel` の購読は、接続の終了で `disconnected` を配送してから終端する。終端後の購読には終端済みの stream を返す
- `SoraEvent` は `Sendable` のため actor / Task 境界へ渡せる。payload はすべて値として確定し、配送後も保持できる (`MediaChannel` / `MediaStream` / raw WebRTC object は含まれない)
- 購読している `Task` の loop の中から getter や `disconnect` などの同期 API を呼べる (配送は排他区間の外で行うため deadlock しない)
- イベントの配送 executor は発生元によって異なる (libwebrtc の callback スレッド、signaling の受信スレッド、呼び出し元の executor など)。AsyncStream の再開後に動く購読者のコードは購読している `Task` の executor 上で実行されるため、UI 更新は main actor / main queue へ束ねる。同時に配送されたイベントは、配送順と `sequence` の順序が一致しない場合がある
- `MediaChannel` の `connected` / `connectFailed` は接続の完了と同じ配送点で発行される。接続の結果を購読する場合は `Sora` の購読を接続前に開始する
- `SoraEventKind` は `RawRepresentable` な struct のため、種別の `switch` には `default` を書く。SDK が種別を追加しても利用側の既存コードが build できなくならない

```swift
// 接続前に購読する (mediaChannelAdded / connected を取り逃さないため)
let soraEvents = Sora.shared.subscribeEvents()
Task {
  for await event in soraEvents {
    switch event.kind {
    case .connected:
      print("connected: \(event.connectionId ?? "-")")
    default:
      break
    }
  }
}

_ = Sora.shared.connect(configuration: config) { mediaChannel, error in
  guard let mediaChannel, error == nil else { return }
  // 購読を開始してから Task へ渡す (購読を開始する前のイベントは届かない)
  let events = mediaChannel.subscribeEvents()
  Task {
    for await event in events {
      switch event.kind {
      case .streamAdded:
        print("stream added: \(event.streamId ?? "-")")
      case .disconnected:
        print("disconnected")
      default:
        break
      }
    }
  }
}
```

購読を解除する場合は、購読している `Task` を cancel するか、`AsyncStream` への参照を解放する。

legacy handler と新しいイベントの対応は次のとおり。対応は「同じ配送点から配送される」ことを示す。legacy handler の配送 executor / 順序 / 発火回数は、新しい購読 API の追加では変わらない。

| legacy handler | 新しいイベント |
| --- | --- |
| `SoraHandlers.onConnect` / `Sora.connect(...)` の引数 handler | `Sora` の `connected` / `connectFailed` |
| `SoraHandlers.onDisconnect` | `Sora` の `disconnected` |
| `SoraHandlers.onAddMediaChannel` | `mediaChannelAdded` |
| `SoraHandlers.onRemoveMediaChannel` | `mediaChannelRemoved` |
| `SoraHandlers.onChangeAudioRoute` | `audioRouteChanged` |
| `MediaChannelHandlers.onConnect` | `MediaChannel` の `connected` / `connectFailed` |
| `MediaChannelHandlers.onDisconnect` | `MediaChannel` の `disconnected` |
| `MediaChannelHandlers.onAddStream` | `streamAdded` |
| `MediaChannelHandlers.onRemoveStream` | `streamRemoved` |
| `MediaChannelHandlers.onReceiveSignalingJSON` | `signalingReceivedJSON` |
| `MediaChannelHandlers.onDataChannel` | `dataChannelAvailable` |
| `MediaChannelHandlers.onDataChannelOpened` | `dataChannelOpened` |
| `MediaChannelHandlers.onDataChannelMessage` | `dataChannelMessage` |
| `MediaStreamHandlers.onSwitchVideo` | `videoEnabledChanged` |
| `MediaStreamHandlers.onSwitchAudio` | `audioEnabledChanged` |
| `WebSocketChannelHandlers.onReceive` | 対象外。生の `WebSocketMessage` を受け取る経路は legacy handler だけ。シグナリングの JSON 文字列は `signalingReceivedJSON` が配送する |
| `CameraVideoCapturerHandlers.onCapture` / `onStart` / `onStop` | 対象外。カメラ状態の所有と frame の lifetime は別の owner が扱う |
| `VideoRenderer` の callback | 対象外。main queue へ配送される UI 専用経路 |

### 非同期 API

`async` / `await` に対応するのは `MediaChannel.rpc` / `sendableRPC` / `getStatsSnapshot` / `setVideoHardMute` / `startScreenCapture` / `stopScreenCapture`。それ以外のミュートや `getStats` / `sendMessage` は同期 API で、結果を戻り値やコールバックで受け取る。イベントは `Sora.subscribeEvents(bufferingPolicy:)` / `MediaChannel.subscribeEvents(bufferingPolicy:)` が返す `AsyncStream` を `for await` で消費する。

### 現状の制約

- イベントは `Sora.subscribeEvents(bufferingPolicy:)` / `MediaChannel.subscribeEvents(bufferingPolicy:)` が Sendable な `SoraEvent` として配送する。統計の値は `getStatsSnapshot(handler:)` / `getStatsSnapshot()` が Sendable な `StatisticsSnapshot` を返す。一方 `MediaChannel` / `MediaStream` の参照は非 Sendable のままで、境界で扱うには `nonisolated(unsafe)` や actor 隔離が必要 (`@MainActor` 隔離の文脈から `getStatsSnapshot()` を呼ぶ場合や `MediaChannel` の参照を `@Sendable` closure / `Task` へ渡す場合も同様。同期 API の `getStats(handler:)` / `getStatsSnapshot(handler:)` の呼び出しはそのまま可能)
- サンプル集とクイックスタートは Swift 6 言語モードだが、`@preconcurrency import Sora` と `nonisolated(unsafe)` の暫定対応を含む。Swift 6 の模範例ではなく、暫定対応を含む参考実装として扱う

## 非推奨 API

| 非推奨 | 代替 |
| --- | --- |
| `Configuration.multistreamEnabled` | 指定しない |
| `Configuration.simulcastRid` | `Configuration.simulcastRequestRid` |
| `Configuration.spotlightEnabled` (enum) | `Configuration.isSpotlightEnabled` (Bool) |
| `MediaChannelHandlers.onDisconnectLegacy` | `MediaChannelHandlers.onDisconnect` |
| `MediaChannelHandlers.onReceiveSignaling` | `MediaChannelHandlers.onReceiveSignalingJSON` |
| `ICEServerInfo.tlsSecurityPolicy` / `TLSSecurityPolicy` | `Configuration.insecure` |
| `MediaChannelConfiguration` | 廃止 (`Configuration` を利用する) |

## クイックリファレンス

| やりたいこと | API |
| --- | --- |
| 接続 | `Sora.shared.connect(configuration:webRTCConfiguration:handler:)` |
| 切断 | `MediaChannel.disconnect(error:)` |
| 接続キャンセル | `ConnectionTask.cancel()` |
| 受信ストリームの描画 | `stream.videoRenderer = VideoView()` |
| 音声ソフトミュート | `MediaChannel.setAudioSoftMute(_:)` |
| 音声ハードミュート | `MediaChannel.setAudioHardMute(_:)` |
| 映像ソフトミュート | `MediaChannel.setVideoSoftMute(_:)` |
| 映像ハードミュート | `try await MediaChannel.setVideoHardMute(_:)` |
| ICE サーバー設定 | `Configuration.webRTCConfiguration` |
| ステレオ音声出力 | `Configuration.audioStereoOutputEnabled = true` |
| Opus パラメーター | `Configuration.audioOpusParams` |
| カメラ切り替え | `CameraVideoCapturer.flip(_:completionHandler:)` |
| 画面キャプチャ | `try await MediaChannel.startScreenCapture(settings:)` |
| メッセージ送信 | `MediaChannel.sendMessage(label:data:)` |
| メッセージ受信 | `MediaChannelHandlers.onDataChannelMessage` |
| RPC | `try await MediaChannel.rpc(method:params:)` |
| Sendable な RPC | `try await MediaChannel.sendableRPC(method:params:)` |
| 統計取得 | `MediaChannel.getStats(handler:)` |
| Sendable な統計取得 | `try await MediaChannel.getStatsSnapshot()` |
| イベント購読 | `Sora.subscribeEvents(bufferingPolicy:)` / `MediaChannel.subscribeEvents(bufferingPolicy:)` |
| 受信音量 | `MediaStream.remoteAudioVolume` |
| 受信 PCM | `MediaStream.addAudioTrackSink(_:)` |
