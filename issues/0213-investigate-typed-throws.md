# 公開 API のエラー型を SoraError に統一する方針と typed throws の導入可否を検討する

- Created: 2026-12-21
- Completed: {YYYY-MM-DD}
- Branch: feature/investigate-typed-throws
- Polished: 2026-12-24

## 目的

Sora iOS SDK の公開 API の `throws` を `throws(SoraError)` にしてエラーのダウンキャストをなくし、`Error` / `Error?` を返す・受け取る公開 API と `Result<T, Error>` を使う公開 API、および SDK 内部のエラー伝播も可能な範囲で `SoraError` に統一することを検討する。Swift の typed throws (SE-0413: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0413-typed-throws.md) を適用できる範囲と、公開 API のソース互換性・実際に到達し得るエラー型への影響を整理し、導入可否と方針を決定する。

## 現状

- develop ブランチのコミット `bb1e741fb37c7fcbebe3bfdf47583a5a4496bccb` 時点の `issues/` と `CHANGES.md` に、typed throws の導入または公開 API のエラー型を `SoraError` に統一する issue・変更履歴はない。
- `Package.swift` は `swift-tools-version:6.3`、`swiftLanguageModes: [.v6]` で、`README.md` のシステム条件は Xcode 26.6 以降である。typed throws は Swift 6.0 で導入された言語機能であり、現行 toolchain でも利用できる見込みである (対象 toolchain での確認は未実施)。
- `Sora/MediaChannel.swift` の `setVideoHardMute(_:)` は `async throws` で、doc には `SoraError.cameraError` または `SoraError.mediaChannelError` を投げると書かれている。ただし実装では、`Sora/VideoMute.swift` の `startCameraVideoCapture` が `CameraVideoCapturer.startForSDK` から受け取った `RTCCameraVideoCapturer.startCapture` のエラーをそのまま伝播する経路があり、`SoraError` 以外のエラーも到達し得る。
- 公開 API のうち、SDK 固有の処理で `throws` を宣言しているメソッドは、`MediaChannel` の `rpc(method:params:isNotificationRequest:timeout:)`、`sendableRPC(method:params:isNotificationRequest:timeout:)`、`getStatsSnapshot()`、`setVideoHardMute(_:)`、`startScreenCapture(settings:)` の 5 つである (`Codable` の要件と `Optional.unwrap(ifNone:)` は除く)。`getStatsSnapshot()` と RPC は `CancellationError` も投げ、`startScreenCapture(settings:)` は ReplayKit のエラーがそのまま失敗になる経路を持つ。
- `Error?` を返す・受け取る公開 API は、`MediaChannel.sendMessage(label:data:)`、`setAudioHardMute(_:)`、`setAudioSoftMute(_:)`、`setVideoSoftMute(_:)`、`disconnect(error:)`、`Sora.connect(configuration:webRTCConfiguration:handler:)` の handler、`SoraHandlers.onConnect`、`SoraHandlers.onDisconnect`、`MediaChannelHandlers.onConnect`、`MediaChannelHandlers.onDisconnectLegacy`、`CameraVideoCapturer` の `flip(_:completionHandler:)`、`start(format:frameRate:completionHandler:)`、`stop(completionHandler:)`、`restart(completionHandler:)`、`change(format:frameRate:completionHandler:)` である。
  - `sendMessage` と各ミュート API が返すのは `SoraError` だけである。
  - 接続系の handler には `RTCPeerConnection.offer` が返したエラーをそのまま伝播する経路がある。`disconnect(error:)` には利用者が任意の `Error` を渡せる。
  - `CameraVideoCapturer` の完了 handler には `RTCCameraVideoCapturer.startCapture` のエラーがそのまま届く経路がある。
- `ScreenCaptureSettings.onRuntimeError` は `Error?` ではなく `((Error) -> Void)?` であり、初期化子 `ScreenCaptureSettings.init(targetFPS:videoSampleBufferTransformer:onRuntimeError:)` も非 Optional の `Error` を受け取る closure を引数に取る。
- `Result<..., Error>` を使う公開 API は、`MediaChannel.getStats(handler:)`、`MediaChannel.getStatsSnapshot(handler:)`、`Sora.setAudioMode(_:options:)`、`Signaling.decode(_:)` である。統計の 2 つは失敗が `SoraError` のみ、`setAudioMode` は `AVAudioSession` のエラー、`Signaling.decode` は `JSONDecoder` のデコードエラーに加え、`Signaling.init(from:)` が未知の `type` に対して投げる `SoraError.unknownSignalingMessageType` を返す。
- `SoraCloseEvent.error(Error)` と `SoraError.webSocketError(Error)` は任意の `Error` を保持する公開 API である。`MediaChannelHandlers.onDisconnect` と `MediaChannel.subscribeEvents` の `.disconnected` イベントが持つ `SoraEvent.closeEvent` は `SoraCloseEvent` を受け渡し、`SoraError.disconnectCleanupTimeout(original:)` が保持する `SoraCloseEvent` にも任意の `Error` が入り得る。`SoraEvent.error` は `SoraEventError` へ写した snapshot であり、元の `Error` 型は保持しない。
- `SoraError` の case を網羅 switch している利用者は case の追加でソース互換性が失われる。typed throws で網羅 switch を可能にした場合も、`SoraError` の case を追加する変更の影響は残る。
- 公開 API の変更は `TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` の baseline 更新と `make api-check-fresh` での検証が必要になる。
- このリポジトリの検証環境は Xcode 27.0 / Swift 6.4 である。現行の対象 Xcode である Xcode 26.6 / `iphoneos26.5` と、`0208` 完了後の Xcode 27.2 / `iphoneos27.2` では確認していない。

## 仮検証 (Xcode 27.0 / Swift 6.4)

- `throws(MyError)` と `CheckedContinuation<T, MyError>` は、`arm64-apple-ios14.0` 向けの型検査でコンパイルできた。
- typed throws の関数は `() throws -> Void` へ代入できた。
- untyped の `throws` を typed throws の関数から呼ぶと "thrown expression type 'any Error' cannot be converted to error type 'MyError'" でコンパイルできない。内部の untyped な throw 経路は写像が必要になる。
- `@objc` を付けた typed throws のメソッドは "typed 'throws' instance method cannot be represented in Objective-C" でコンパイルできない。

## 調査項目

- 対象 toolchain (Xcode 26.6 / `iphoneos26.5`。`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) と deployment target (iOS 14 以上。`0216` 完了後は iOS 18 以上) で、typed throws のコンパイルと実行に追加の要件が生じないことを確認する。
- 公開 API を `throws(SoraError)` にした場合のソース互換性を、呼び出し側の `catch`、`try?`、関数型への代入、`Task` の Failure 推論、Objective-C 相互運用への影響を含めて確認する。
- `Error` を `SoraError`、`Error?` を `SoraError?`、`Result<..., Error>` を `Result<..., SoraError>` に変える対象と、任意の `Error` を扱う必要があるため変えられない対象を分類する。`CancellationError`、ReplayKit、`AVAudioSession`、`RTCPeerConnection.offer`、`RTCCameraVideoCapturer`、利用者が `disconnect(error:)` へ渡すエラーを、写像するかそのままにするかを決める。
- `setVideoHardMute(_:)` の doc は `SoraError.cameraError` と `SoraError.mediaChannelError` だけを列挙しているが、実際には WebRTC や OS のエラーが伝播する経路がある。ほかの throwing API も含め、doc の記載と実際に到達し得るエラー型が一致しない箇所を洗い出し、境界での写像が必要な箇所を特定する。
- 公開 API の型変更、新しい名前の API の追加、内部の型付けだけを行う案を比較する。後者 2 つは、既存 API との重複、API baseline の増加、利用者が typed throws の利点を受けられるかを評価する。
- `SoraError` の case 追加を伴う案を比較する場合は、`0147` の粒度の方針と整合させる。
- `Sora/PeerChannel.swift`、`Sora/CameraVideoCapturer.swift`、`Sora/ScreenCapture.swift` など SDK 内部の `Error?` / `(Error?) -> Void` / `Result<..., Error>` の伝播を境界で `SoraError` に写す場合の変更範囲と、原因の説明が失われないかを確認する。
- `Codable` の `init(from:)` / `encode(to:)` と `Optional` の汎用 utility は、標準ライブラリの要件・汎用 API のため対象外とすることを確認する。
- `SoraError.webSocketError(Error)`、`SoraCloseEvent.error(Error)`、`SoraEvent.closeEvent`、`SoraEventError` について、型で保証できる範囲と任意の `Error` を保持する必要がある箇所を区別する。

## 検証方法

- リポジトリ外の一時ディレクトリで、対象 Xcode の `swiftc` に typed throws の構文、`CheckedContinuation` の typed failure、typed throws と untyped throws の相互変換、`@objc` メソッド、`Codable` の witness をコンパイルさせて確認する。使用した Xcode / Swift / SDK と実行コマンドを記録する。
- 公開 API の変更案を最小の module でコンパイルし、`TestConsumers/Swift6Consumer` の scenario と `make api-check-fresh` 相当で baseline の差分を確認する。
- `TestConsumers/Swift6Consumer`、`skills/sora-ios-sdk/SKILL.md`、サンプル集、クイックスタートの利用例から、型を明示している箇所と `catch` の書き方を確認する。
- 内部の型付けだけを変える案は `SoraTests` と `make build` で検証する。

## 完了条件

- 公開 API の `throws` / `Error` / `Error?` / `Result<..., Error>` の一覧と、各失敗経路で実際に到達し得るエラー型が記録されていること。
- typed throws のコンパイル検証結果と、ソース互換性、Objective-C 相互運用、API baseline、対象 toolchain への影響が記録されていること。
- 導入可否と方針が決まり、導入する場合は対象 API、`SoraError` への写像方針、破壊的変更の扱い、実装用の別 issue が用意されていること。導入しない場合はその根拠が記録されていること。
- 調査結果と導出した方針を、利用者向けの説明文面としてこの issue に記録すること。

## 関連 issue

- `0147`: `SoraError` の粒度の方針。typed throws で網羅 switch を可能にする場合の case の粒度・追加方針と整合させる。
- `0062`: Objective-C 向け API の検討。`@objc` メソッドは typed throws にできないため、方針に制約を与える。
- `0152`: 公開 Sendable な設定型 `ConfigurationSnapshot` の追加。`ConfigurationSnapshot.init(configuration:) throws` は `SoraError.configurationError` に写すため、typed throws の対象になり得る。
- `0192`: ScreenCaptureKit 対応。画面キャプチャの公開 API を追加するため、エラー型の方針と整合させる。
- `0208`: Xcode 27 以降の toolchain への更新。検証対象の Xcode / SDK が変わるため、完了後は本 issue の検証をその版に読み替える。
- `0210`: 公開 API の所有権契約を明示する方針を検討する issue。完了条件に利用者向けの説明文面の記録を含む。
- `0216`: 対応する最低 iOS を 18 に上げる issue。完了後は deployment target の前提を iOS 18 以上に読み替える。
