# libwebrtc を m160 に更新する

- Created: 2026-12-08
- Completed: 2026-12-17
- Branch: feature/update-libwebrtc-m160
- Polished: 2026-12-08

## 目的

現在の libwebrtc m156.8078.5.1 を、m160 系の最新ビルドである m160.8195.0.1 に更新する。

m160 では ObjC のログ API が `RTCCallbackLogger` から `RTCLoggingConfig` に置き換えられた。SDK は `Sora/Sora.swift` の `SoraLoggerOwner` で `RTCCallbackLogger` を直接利用しているため、更新にはログ出力の移行が必須である。また、m160 ではエンコード完了後の packetization が network thread 上で非同期に実行されるようになり、Apple の H.265 エンコーダーがエンコード結果のバッファの所有権を `NSData` に渡すよう webrtc-build 側で修正された。H.265 送信の回帰確認も必要になる。

## 現状

- `Package.swift` の `libwebrtcVersion` は `m156.8078.5.1`、`WebRTC` の `checksum` は `c98b26dcd21d7eda49ffb819c2f7ac3fd9344e6b26efe54e52e9a3e4032787a2` である。
- `Sora/PackageInfo.swift` の `WebRTCInfo` は `M156` / `8078` / `5` / `1` / `2a990ce0ccd00a3ad449f2201a8e5c2dad53177d` である。
- `README.md` の libwebrtc バッジは `156.8078` で、`branch-heads/8078` を参照している。
- `skills/sora-ios-sdk/SKILL.md` は `m156.8078.5.1` を参照し、`Sora.finish()` が WebRTC の callback logger を停止すると記載している。
- `Sora/Sora.swift` の `SoraLoggerOwner` は `RTCCallbackLogger` を保持し、`Sora.setWebRTCLogLevel(_:)` で severity を変更し、`Sora.finish()` で停止する。
- `SoraTests/SoraLoggerOwnerTests.swift` は `SoraLoggerOwner` の generation 管理を検証している。
- `CHANGES.md` の `2026.5.0` に m156.8078.5.1 への更新が記録されている。

m156.8078.5.1 は `M156.8078@{#5}` である。m157.8103.0.0、m158.8127.1.0、m159.8154.0.0 のリリースは経由していない (m160 にはこれらの上流変更が含まれる)。m158 では `RTCFieldTrials.h` から `kRTCFieldTrialH264HighProfileKey` が削除されたが、SDK はこのキーを利用していない。

m160.8195.0.1 は 2026-12-07 にリリースされた `M160.8195@{#0}` で、`WEBRTC_COMMIT` は `af168e84bf68c2224eb4646cb142d0552276cf8e` である。`WebRTC.xcframework.zip` は 498,958,263 bytes、SHA-256 は `00ac223ad879ab559e4a73918acac737ecf40a8225f255fefb5e20200b123c95` である。

## 変更点と影響範囲

| 変更 | 該当する SDK の箇所 | 影響 |
| --- | --- | --- |
| ObjC のログ API の置き換え (m160) | `Sora/Sora.swift` の `SoraLoggerOwner`、`Sora.setWebRTCLogLevel(_:)`、`Sora.finish()` | `RTCCallbackLogger` と `RTCSetMinDebugLogLevel()` が削除され、`RTCLoggingConfig` と `RTCInitializeLogging(_:)` が追加された。`SoraLoggerOwner` はそのままではコンパイルできない |
| `RTCInitializeLogging(_:)` の制約 (m160) | `SoraLoggerOwner` | プロセスで 1 回だけ有効で、sink は追加のみ、severity は初期化時に固定される。現在の「実行中に severity を変更できる」「`Sora.finish()` 後に出力しない」契約を維持するには、初期化時に sink を登録し、Swift 側で現在の severity と、sink の登録を無効化するためだけに進める generation を判定する必要がある |
| C++ `worker_thread()` の削除 (m160) | なし | `PeerConnectionFactory::worker_thread()` が削除された。専用 worker thread の廃止は m156 で済んでおり、ObjC の `RTCPeerConnectionFactory.workerThread` は network thread を返す。webrtc-build の `ios_audio_pause_resume.patch` が提供する `runOnWorker:` の経路も変わらない |
| `RTCPeerConnection` delegate の optional 化と `senderWithKind:streamId:` の削除 (m160) | `Sora/PeerChannel.swift` の `peerConnection(_:didAdd:)` / `peerConnection(_:didRemove:)` | `didAddStream` / `didRemoveStream` は実装済みで、optional 化されても実装していれば呼ばれるため挙動は変わらない。`senderWithKind:streamId:` は利用していない |
| `RTCSetMinDebugLogLevel()` の削除 (m160) | `Sora/Sora.swift` のコメント | 挙動への影響はないが、参照しているコメントを修正する |
| `kRTCFieldTrialH264HighProfileKey` の削除 (m158) | なし | SDK はこのキーを利用していないため影響なし |
| H.265 エンコーダーのバッファ所有権の修正 (m160、webrtc-build) | `WrapperVideoEncoderFactory` 経由の H.265 送信 | m160 からエンコード完了コールバックの返却後に packetization が network thread 上で実行されるため、コールバック後もバッファが有効である必要がある。webrtc-build がバッファの所有権を `NSData` に渡すよう修正済みで、SDK 側のコード変更は不要 |
| packetization の非同期化 (m160) | 映像送信全般 | キーフレーム、フレーム順序、送信統計に回帰がないことを確認する |
| `RTCPeerConnectionFactory` / `RTCPeerConnection` の dealloc (m160) | `NativePeerChannelFactory`、`MediaChannel` の後始末 | 自分のスレッド上で解放された場合に、別タスクでネイティブオブジェクトを破棄する実装になった。callback 中の解放でクラッシュしないことを確認する |
| m158 のパッチ追従 (TURN-TLS、`unsafe_buffers` など) | ビルドと TURN-TLS / プロキシの接続経路 | `TurnPort::Create` が `CreateRelayPortArgs` を受け取る形に変わった。SDK の公開 API は変わらないが、TURN-TLS とプロキシの接続を確認する |

### 公開 API への影響

`Sora.setWebRTCLogLevel(_:)` のシグネチャは変わらず、既存の呼び出しは変更不要である。SDK が出力する libwebrtc ログの形式も変わらない。ただし、WebRTC のログ初期化はプロセスで 1 回だけ有効であるため、次の制約が生じる。

- libwebrtc 側で削除された `RTCCallbackLogger` や `RTCSetMinDebugLogLevel()` をアプリが直接利用している場合は、代替として `RTCLoggingConfig` と `RTCInitializeLogging(_:)` へ移行する必要がある。
- 同じプロセス内で WebRTC を利用する他のコードが先にログを初期化している場合 (`RTCInitializeLogging(_:)` を呼んだ場合や、WebRTC が既定のログ設定を初期化した場合) は、SDK は sink を登録できない。この場合は WebRTC のログを SDK から出力できない。
- SDK が先にログを初期化した場合は、同じプロセス内で WebRTC を利用する他のコードが後から `RTCInitializeLogging(_:)` を呼んでも、そのログ設定は反映されない。

どちらの場合も `preconditionFailure` にはせず、挙動と制約をドキュメントに記載する。`Sora.finish()` は SDK の sink からの出力を停止する (WebRTC 全体のログ設定は戻せない)。

## 設計方針

- `Package.swift`、`Sora/PackageInfo.swift`、`README.md`、`skills/sora-ios-sdk/SKILL.md`、`CHANGES.md` のバージョン表記と checksum を m160.8195.0.1 に揃える。
- `CHANGES.md` では、m160.8195.0.1 への更新を `[UPDATE]` とし、ログ初期化がプロセス全体で 1 回だけである制約と `Sora.finish()` の説明の変更を同じ項目に含める。既存の `## develop` にある `[CHANGE] Sora.finish()` の「`finish()` は WebRTC の callback logger も停止してから cleanup を実行する」と、`[UPDATE] Sora` と `SoraHandlers` を `Sendable` に対応させた項目の `webRTCCallbackLogger` の記述は、m160 のログ移行後の中間状態を残さないよう、新しい実装に合わせて更新する。
- `SoraLoggerOwner` を `RTCCallbackLogger` から `RTCLoggingConfig` / `RTCInitializeLogging(_:)` に移行する。
  - `RTCLoggingConfig` は `minSeverity = .verbose`、`logThreads = false`、`logTimestamps = false` で初期化する。`debugSeverity` は WebRTC の stderr 出力の閾値で、SDK の既定 severity (`.none`) とは別である。既定値から変更せず、release ビルドの既定値 (none) を維持する。
  - sink は process-wide に 1 回だけ登録する。sink の handler は `SoraLoggerOwner.shared` を弱参照し、登録時の generation を保持する。`SoraLoggerOwner.shared` の現在の severity と、保持した generation が現在の generation と一致する場合だけ出力する。generation は sink の登録を無効化するためだけに使い、`Sora.setWebRTCLogLevel(_:)` では進めず、`Sora.finish()` (`SoraLoggerOwner.stop()`) でだけ進める。これにより、severity の実行中の変更と、`stop()` 後の出力抑止を両立する。テスト用に生成した `SoraLoggerOwner` のインスタンスを sink の登録先にしない。
  - `RTCLogSinkHandler` が受け取るメッセージは `RTCCallbackLogger` と同じ `DefaultLogLine()` 形式なので、SDK の出力形式は変更しない。
  - `RTCInitializeLogging(_:)` は `Sora.initialize()` の `RTCInitializeSSL()` より前と、`Sora.setWebRTCLogLevel(_:)` の入口で呼ぶ。
  - `SoraLoggerOwner` に process 内で 1 回だけ初期化する状態を持ち、`RTCInitializeLogging(_:)` は 1 回だけ呼ぶ。初回の戻り値だけを外部衝突として扱う。
  - 初回の `RTCInitializeLogging(_:)` が `false` を返した場合 (同じプロセス内で WebRTC を利用する他のコードが先にログを初期化した場合) は、SDK から WebRTC ログを出力できない。この場合は `preconditionFailure` にせず、SDK の `Logger` に警告を出し、ドキュメントに制約を記載する。
- `SoraLoggerOwner` の generation 管理は、sink の登録を無効化する契約として維持する。`setSeverity` は generation を進めず、`stop` で進める。停止後に届いた sink のメッセージは generation の不一致で出力しない。`SoraLoggerOwnerTests` の generation の期待値は、この契約に合わせて更新する (`setSeverity` で generation が進むことを期待するテストは削除するか、進まないことを検証するテストに置き換える)。
- `Sora/AudioDeviceModuleWrapper.swift` と `Sora/NativePeerChannelFactory.swift` のコメントは m156 の時点で network thread を前提にしており、m160 でも正しいため変更しない。
- 上記以外の SDK のソースコード変更は行わない。検証で修正が必要と判明した場合だけ、本 issue で対応する。
- `THIRD_PARTY_LICENSES.md` を新しい `LICENSE.md` と比較して更新する。
- 対象は m160.8195.0.1 だけとし、m160 系の将来のビルドは対象外とする。

## 完了条件

- `Package.swift` の `libwebrtcVersion` が `m160.8195.0.1`、`WebRTC` の `checksum` が `00ac223ad879ab559e4a73918acac737ecf40a8225f255fefb5e20200b123c95` になっていること
- `Sora/PackageInfo.swift` の `WebRTCInfo` が `M160` / `8195` / `0` / `1` / `af168e84bf68c2224eb4646cb142d0552276cf8e` になっていること
- `README.md` の libwebrtc バッジが `160.8195`、リンクが `branch-heads/8195` になっていること
- `skills/sora-ios-sdk/SKILL.md` が `m160.8195.0.1` を参照し、ログ出力の制約と `Sora.finish()` の説明が新しい実装に一致していること
- `swift package resolve` で `WebRTC.xcframework.zip` を取得でき、`Package.swift` の `checksum` が `00ac223ad879ab559e4a73918acac737ecf40a8225f255fefb5e20200b123c95` と一致し、`.build/artifacts/sora-ios-sdk/WebRTC/WebRTC.xcframework/build_info.json` の `branch` / `commit` / `revision` / `maint` が `M160` / `0` / `af168e84bf68c2224eb4646cb142d0552276cf8e` / `1` であること
- `make build` とユニットテストが成功すること
- `make consumer-build SCHEME=ConsumerCore` と `make api-check-fresh` が成功し、公開 API に差分がないこと
- `RTCCallbackLogger` への参照が SDK とテストからなくなり、`Sora.setWebRTCLogLevel(_:)` が既定の非出力、実行中の severity 変更 (sink の登録後に複数回変更しても generation が変わらず出力が継続する)、`Sora.finish()` 後に SDK の sink から出力されないことを満たすこと
- 初回の `RTCInitializeLogging(_:)` が `false` を返した場合の挙動と、同じプロセス内で WebRTC を利用する他のコードとの初期化順序の制約が定義され、ドキュメントに記載されていること
- `.github/workflows/e2e-test.yml` と同じ手順の E2E と TSAN が成功すること
- 実機で「検証内容」の各項目を確認し、結果と検証環境を「解決方法」に記録していること
- `THIRD_PARTY_LICENSES.md` が新しい `LICENSE.md` (`.build/artifacts/sora-ios-sdk/WebRTC/WebRTC.xcframework/LICENSE.md`) の全ライセンスを反映していること
- `CHANGES.md` に m160.8195.0.1 への更新とログ移行の制約が記録され、既存の callback logger / `webRTCCallbackLogger` の記述が新しい実装に一致していること

## 解決方法

libwebrtc を m156.8078.5.1 から m160.8195.0.1 に更新し、2026-12-17 に closed にした。更新と検証の結果は commit `2b71fec1` に記録した。

- `Package.swift` の `libwebrtcVersion` を `m160.8195.0.1`、`WebRTC` の checksum を `00ac223ad879ab559e4a73918acac737ecf40a8225f255fefb5e20200b123c95` に更新し、`Sora/PackageInfo.swift` の `WebRTCInfo` を `M160` / `8195` / `0` / `1` / `af168e84bf68c2224eb4646cb142d0552276cf8e` に更新した。
- `SoraLoggerOwner` を `RTCCallbackLogger` から `RTCLoggingConfig` と `RTCInitializeLogging(_:)` に移行した。ログ初期化の失敗時は SDK の `Logger` に警告を出力し、`Sora.setWebRTCLogLevel(_:)` の実行中 severity 変更と `Sora.finish()` 後の出力停止を維持した。
- `Sora` の static 初期化中に `Logger` の出力 handler が再入して deadlock またはクラッシュする問題を修正し、初期化ログと失敗警告を安全なタイミングへ移した。
- `SoraTests/SoraLoggerOwnerTests.swift` を severity と generation の契約に合わせて更新し、再入の回帰テストを実施した。
- `README.md`、`skills/sora-ios-sdk/SKILL.md`、`CHANGES.md`、`THIRD_PARTY_LICENSES.md` を更新した。

### 検証環境

- 端末: iPhone 14 (iPhone14,7)、iPad Air (5th generation) (iPad13,16)
- OS: iOS 27.2.1 (24B156)、iPadOS 27.2.1 (24B156)
- Xcode: 27.0 (27A266a)、iPhoneOS 27.0 SDK
- Sora iOS SDK: 2027.1.0-canary.0
- libwebrtc: m160.8195.0.1 (`M160` / `8195` / `0` / `1` / `af168e84bf68c2224eb4646cb142d0552276cf8e`)
- CI: Xcode 26.6 (17F113)、iphoneos26.5、iPhone 17 Pro Simulator OS 26.5

### 実機で確認した結果

iPhone 14 と iPad Air (5th generation) の両方で検証内容の実機確認項目を確認し、問題なかった。主な確認項目は WebRTC ログ、録音の pause / resume とハードミュート、ステレオ出力、スポットライト、コーデック (H.265 を含む)、TURN-TLS / プロキシ、接続と解放の繰り返し (dealloc)、音声、統計である。

### 自動テスト (CI)

- ユニットテスト: 708 件実行、43 件スキップ、0 件失敗 (Xcode 27.0 / iPhone 17 Pro Simulator OS 26.5)
- Build: success (Xcode 26.6 / iphoneos26.5)
- Consumer Test: success (`make consumer-build`、`api-check-fresh` を含む)
- E2E Test: success (Xcode 26.6 / iPhone 17 Pro Simulator OS 26.5、e2e / tsan の両ジョブ)
- `api-baseline` の再生成で差分なし、`make api-check` も成功
- `swift package resolve` で取得した `WebRTC.xcframework` の checksum と `build_info.json` の値が一致

## 検証内容

### 1. ビルドとメタデータ

- `swift package resolve` で m160.8195.0.1 の zip を取得でき、checksum が一致すること
- `.build/artifacts/sora-ios-sdk/WebRTC/WebRTC.xcframework/build_info.json` の `branch` / `commit` / `revision` / `maint` が `M160` / `0` / `af168e84bf68c2224eb4646cb142d0552276cf8e` / `1` であること
- `make build` が成功すること
- `make consumer-build SCHEME=ConsumerCore` と `make api-check-fresh` が成功すること
- `xcodebuild -version` と SDK のバージョンを記録すること

### 2. WebRTC のログ

- 既定の状態 (`setWebRTCLogLevel` を呼ばない) では WebRTC のログが出力されないこと
- `Sora.setWebRTCLogLevel(.info)` で `yyyy-MM-dd HH:mm:ss libwebrtc INFO: ...` の形式のログが出力されること
- `.verbose` / `.warning` / `.error` / `.none` に実行中に変更でき、変更後のレベルに応じて出力が絞り込まれること
- severity を複数回変更しても sink の登録時の generation が変わらず、変更後の severity で出力が継続すること
- `Sora.finish()` の後に sink が呼ばれても出力されず、`stop()` で generation が進むこと
- release ビルドで stderr に同じログが二重に出力されないこと
- `Sora.setWebRTCLogLevel(_:)` を `Sora.shared` より先に呼ぶ経路、`Sora.shared` を先に初期化してから `Sora.setWebRTCLogLevel(_:)` を呼ぶ経路、同じプロセス内で WebRTC を利用する他のコードが先に `RTCInitializeLogging(_:)` を呼ぶ経路の 3 つを確認し、ドキュメントの記載と一致すること
- `SoraTests/SoraLoggerOwnerTests.swift` が成功すること

### 3. 録音の pause / resume とハードミュート

- `SoraTests/AudioDeviceModuleWrapperTests.swift` が成功すること
- 実機で `initialMicrophoneEnabled = false` として接続し、録音インジケーターが消灯していること
- 実機で `MediaChannel.setAudioHardMute(false)` によりマイクが復帰し、`setAudioHardMute(true)` で停止すること
- ミュート / 解除を繰り返しても録音インジケーターと音声送信が追随し、失敗しないこと
- `runOnWorker:` が network thread 上で実行されることをログまたはスタックで確認すること

### 4. ステレオ

- `SoraTests/StereoAudioSDPTests.swift`、`SoraTests/StereoAudioOutputTests.swift`、`SoraTests/StereoAudioOutputE2ETests.swift` が成功すること
- 実機で `audioStereoOutputEnabled = true` の送受信ができ、ヘッドホンで左右が分離して聞こえること
- `bypassVoiceProcessing` との組み合わせで SDP と音声が期待どおりになること

### 5. Simulcast と送信パラメーター

- `SoraTests/SimulcastE2ETests.swift` が成功すること
- answer に 3 層の rid が反映され、`degradationPreference` / `networkPriority` が `sender.parameters` に残ること
- 帯域制限でレイヤーが落ちても切断しないこと

### 6. re-offer とスポットライト

- `SoraTests/PeerChannelRedirectInvalidationTests.swift` の re-offer 経路が成功すること
- 実サーバーでスポットライトを切り替え、映像が止まらないこと
- 受信コーデックが変わってもデコードが継続し、キーフレーム要求が増えていないこと
- ICE が disconnected / failed にならないこと

### 7. コーデック (H.265 を含む)

- VP8 / VP9 / AV1 / H.264 / H.265 の送受信が成功すること
- H.265 の送信で、エンコード完了後の packetization によりフレームが破損しないこと
- H.265 の送受信で `framesEncoded` / `framesDecoded` / `keyFramesEncoded` / `keyFramesDecoded` が増えること
- VP8 でパケットロスを発生させ、破損フレームを描画しないこと

### 8. 音声

- 音声の送受信とステレオ、AEC / AGC の効き、遅延に問題がないこと
- ミュート / 解除、手動音声 (`usesManualAudio`)、AudioSession の割り込みが従来どおり動作すること

### 9. 統計

- `SoraTests/StatisticsSnapshotE2ETests.swift` が成功すること
- 音声を受信していない状態で `media-playout` が現れないこと
- 映像送信の統計で `packetsSent` / `bytesSent` が不自然に止まらないこと

### 10. TURN-TLS とプロキシ

- プロキシを設定した接続が成功すること
- TURN-TLS の CA 証明書を設定した接続が成功すること
- TURN-TLS の証明書検証を無効にした接続が成功すること

### 11. E2E 全体

- `.github/workflows/e2e-test.yml` と同じ手順 (iPhone 17 Pro Simulator、OS 26.5) で E2E と TSAN を実行し、成功すること
- 自動テストで再現できない項目は手動確認とし、端末、iOS、Xcode、Sora のバージョンを記録すること

### 12. 後始末と dealloc

- 接続の確立と切断を繰り返し、`MediaChannel` の解放でクラッシュしないこと
- delegate callback 中に `MediaChannel` を切断して解放してもクラッシュしないこと
- `RTCPeerConnectionFactory` を signaling thread / network thread 上で解放する経路を確認すること
- `SoraTests/PeerChannelMessagingRaceTests.swift` が成功すること

## 参考

- [webrtc-build m160.8195.0.1](https://github.com/shiguredo-webrtc-build/webrtc-build/releases/tag/m160.8195.0.1)
- [webrtc-build の VERSION](https://github.com/shiguredo-webrtc-build/webrtc-build/blob/m160.8195.0.1/VERSION)
- [webrtc-build の CHANGES.md](https://github.com/shiguredo-webrtc-build/webrtc-build/blob/m160.8195.0.1/CHANGES.md)
- [RTCLoggingConfig.h (M160)](https://webrtc.googlesource.com/src/+/af168e84bf68c2224eb4646cb142d0552276cf8e/sdk/objc/api/logging/RTCLoggingConfig.h)
- [RTCCallbackLogger.h (M156)](https://webrtc.googlesource.com/src/+/2a990ce0ccd00a3ad449f2201a8e5c2dad53177d/sdk/objc/api/logging/RTCCallbackLogger.h)
- [RTCPeerConnectionFactory.mm (M160)](https://webrtc.googlesource.com/src/+/af168e84bf68c2224eb4646cb142d0552276cf8e/sdk/objc/api/peerconnection/RTCPeerConnectionFactory.mm)
- [RTCPeerConnection.h (M160)](https://webrtc.googlesource.com/src/+/af168e84bf68c2224eb4646cb142d0552276cf8e/sdk/objc/api/peerconnection/RTCPeerConnection.h)
