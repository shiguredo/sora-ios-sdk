# Objective-C からの利用に対応する

- Priority: Low
- Created: 2026-06-06
- Completed:
- Model: Sonnet 4.6
- Branch: feature/add-objc-support
- Polished: 2026-12-12
- Deps-Open: 0206

## 概要

Sora iOS SDK の主要 API を Objective-C から利用できるようにする。既存の Swift 公開 API のソース互換性を保ったまま、Objective-C 向けの `SoraObjC` ラッパーを追加する。Objective-C で書かれた既存アプリと、React Native の Objective-C(++) ネイティブモジュールから SDK を扱えるようにすることが目的である。

## 優先度根拠

Priority Low。現行の主要な利用者は Swift であり、Objective-C からの利用は限定的である。ただし、Objective-C のコードベースを Swift へ全面移行せずに Sora を利用したい需要があり、対応すると SDK の利用範囲が広がる。既存の Swift 利用者への影響を抑えて追加できるため、Low のまま進める。

## 背景

- SDK は Swift で書かれており、公開 API の大半が Objective-C で表現できない型を含む。
  - `Configuration` は構造体である (`Sora/Configuration.swift`)。`Encodable?` / `Any?` のフィールド、`WebRTCConfiguration`、ハンドラクラスを含む。
  - `Sora`、`SoraHandlers`、`CameraVideoCapturer`、`Logger` は `Sendable` な `final class` であり、`NSObject` を継承していない (`Sora/Sora.swift`、`Sora/CameraVideoCapturer.swift`、`Sora/Logger.swift`)。
  - `MediaChannel`、`ConnectionTask`、`MediaChannelHandlers`、`MediaStreamHandlers`、`CameraVideoCapturerHandlers`、`WebSocketChannelHandlers` は `NSObject` を継承していない。
  - `SoraCloseEvent` と `SoraError` は associated values を持つ enum、`VideoFrame` は associated values を持つ enum、`MediaStream` / `VideoRenderer` / `VideoFilter` / `RPCMethodProtocol` は protocol、`RPCResponse` / `SendableRPCResponse` はジェネリクス型である。
  - `MediaChannel` には `setVideoHardMute(_:)`、`startScreenCapture(settings:)`、`stopScreenCapture()`、`getStatsSnapshot()` などの async メソッドがある (`Sora/MediaChannel.swift`)。
  - `VideoView` は `public class VideoView: UIView` であり、`UIView` を継承しているため Objective-C のクラスとして扱える (`Sora/VideoView.swift`)。`VideoViewConnectionMode` は raw value を持たない enum である。
  - `Sora.connect(configuration:webRTCConfiguration:handler:)` は completion handler 版のみを公開している (`Sora/Sora.swift`)。async 版は `0058` で追加予定である。
  - `Sora.finish()` と `Sora.shared` は SDK の lifecycle と接続の入口である (`Sora/Sora.swift`)。
  - `Sora/Sora.h` は ObjC umbrella header だが、`Package.swift` の `Sora` target には `publicHeadersPath` がなく、公開ヘッダーとして宣言されていないため、現在の ObjC consumer の import 経路にはなっていない。
- Objective-C から Swift の API を利用するには、公開 API が Objective-C で表現可能であることと、生成される `-Swift.h` ヘッダー (または同等の取り込み経路) を利用できることが必要になる。
- React Native の iOS ネイティブモジュールは Objective-C++ で書かれることが多く、Swift で実装したモジュールを Objective-C++ の接着層から利用する構成も選べる。Swift で実装する場合は RN モジュール側から Sora (SwiftPM パッケージ) を直接 import できる。Objective-C で書かれたモジュールからは、Sora が ObjC 対応していなければ利用できない。
- SDK は SwiftPM のみで配布されている。CocoaPods での提供は 2025.2.0 で廃止済みである (`CHANGES.md` の `## 2025.2.0` の `[CHANGE] CocoaPods でのライブラリ提供を廃止する`)。

## 前提となる issue

- `0206` (open): Objective-C から SwiftPM パッケージを取り込む経路の調査。SwiftPM の Swift ライブラリターゲットの生成ヘッダー、framework / XCFramework 配布の要否、`Sora/Sora.h` の扱いを確定する。本 issue は 0206 の完了まで着手しない。
- `0058` (open): `Sora.connect()` の async 版。本 issue の対象外だが、0058 の完了後に `SoraObjC` へ async 版を追加するかを再評価する。
- `0070` (open): `WebRTC.xcframework` から `libwebrtc_c.xcframework` への移行。本 issue の着手の前提ではないが、`SoraObjC` の公開 API に raw WebRTC 型を出さないための整合先である。

## 対応方針

### 案の選択

案 B (Objective-C ラッパー) を主軸にする。案 A (`NSObject` 継承 + `@objc`) は、`Sora` / `SoraHandlers` / `CameraVideoCapturer` / `Logger` が `Sendable` であるため、`NSObject` を継承すると `@unchecked Sendable` へ変更する必要があり、Swift 6 の checked な `Sendable` を公開契約として維持できなくなる。`SoraTests/SendableConformanceTests.swift` は `@unchecked Sendable` を付与した型でも通るため、checked であることは差分で担保する方針であり、この方針を壊さない。したがって、既存の Swift 公開クラスへ `NSObject` 継承を追加しない。

`VideoView` は既に `UIView` を継承しており、`NSObject` 継承の追加なしに `@objc` を付与できる。`VideoView` の Objective-C で表現可能なメンバーだけを `@objc` で公開し、それ以外は `SoraObjC` のラッパーで扱う。

### SoraObjC ターゲット

- `SoraObjC` を Swift のターゲットとして追加し、`Sora` を import する。公開クラスは `NSObject` を継承した `@objc` クラスとし、Swift の型を内部に保持する。0206 の結論が ObjC++ ターゲットまたは framework を要求する場合は、その構成に従う。
- `Package.swift` に `.library(name: "SoraObjC", targets: ["SoraObjC"])` を追加し、Objective-C の consumer が `SoraObjC` を product として依存できるようにする。
- `SoraObjC` の Objective-C 向け公開宣言は、生成ヘッダーまたは手書きの umbrella header で配布する。どちらを使うかは 0206 の結論に従う。`VideoView` をそのまま利用できるよう、`SoraObjC` の公開ヘッダーから `VideoView` を再エクスポートするか、利用者に `Sora` と `SoraObjC` の両方の import を求めるかを 0206 の経路に合わせて確定する。
- `SoraObjC` の API は Objective-C の型 (`NSString` / `NSNumber` / `NSArray` / `NSDictionary` / `NSError` / `CVPixelBuffer` など) だけで構成し、raw WebRTC 型 (`RTCVideoFrame` / `RTCVideoCapturer` / `RTCAudioSession` / `RTCAudioTrackSink` など) を公開しない。`0070` の webrtc_c 移行後も API を維持できるようにする。
- 既存の Swift 公開 API に破壊的な変更を加えない。`VideoView` への `@objc` 追加と `objcConnectionMode` プロパティの追加は additive な変更とし、既存の Swift 利用者のコードを変更不要にする。

### Objective-C API の写像

| Swift | SoraObjC | 備考 |
| --- | --- | --- |
| `Sora.shared` / `Sora.finish()` / `Sora.logLevel` / `Sora.mediaChannels` | `SoraObjCSora.shared` / `+finish` / `logLevel` / `mediaChannels` | `Sora` は内部に保持する。`Sora.handlers` は `SoraObjCSoraDelegate` に写像する |
| `Sora.connect(configuration:webRTCConfiguration:handler:)` | `-[SoraObjCSora connectWithConfiguration:webRTCConfiguration:completionHandler:]` | completion handler 版を使う。async 版 (`0058`) は対象外 |
| `ConnectionTask` | `SoraObjCConnectionTask` | `state` は `SoraObjCConnectionState`、`cancel` を公開する |
| `Configuration` | `SoraObjCConfiguration` | 主要フィールドを property で公開する。`Encodable?` / `Any?` は JSON 互換の `NSDictionary` / `NSArray` / `NSString` / `NSNumber` / `NSNull` で受け取り、`JSONValue` 経由で変換する |
| `WebRTCConfiguration` / `ICEServerInfo` | `SoraObjCWebRTCConfiguration` / `SoraObjCICEServerInfo` | ICE server、ICE transport policy、SDP semantics、degradation preference、constraints を公開する |
| `SoraHandlers` / `MediaChannelHandlers` / `MediaStreamHandlers` / `CameraVideoCapturerHandlers` | `SoraObjCSoraDelegate` / `SoraObjCMediaChannelDelegate` / `SoraObjCMediaStreamDelegate` / `SoraObjCCameraVideoCapturerDelegate` | 既存の closure property は delegate の optional method へ写像する。one-shot の完了は completion block も併用する。`CameraVideoCapturer.handlers` は static なため、delegate は class property に写像する |
| `MediaChannel` | `SoraObjCMediaChannel` | `state` は `SoraObjCConnectionState`、接続情報の property、`disconnect`、`sendMessage`、音声 / 映像の mute を公開する。RPC、統計、画面キャプチャ、`subscribeEvents` は対象外 |
| `MediaStream` | `SoraObjCMediaStream` | `streamId`、`creationTime`、`mediaChannel`、`videoEnabled`、`audioEnabled`、`hasVideoTrack`、`hasAudioTrack`、`remoteAudioVolume`、`videoRenderer`、`terminate` を公開する。`videoRenderer` は `VideoView` または `SoraObjCVideoRenderer` を受け取る。`send(videoFrame:)`、`videoFilter`、`addAudioTrackSink`、`removeAudioTrackSink` は対象外 |
| `VideoView` | `VideoView` をそのまま利用 | `clear`、`start`、`stop`、`isRendering`、`backgroundView`、`debugMode`、`onChange(size:)`、`onSwitch(video:)`、`onSwitch(audio:)` を `@objc` で公開する。`currentVideoFrameSize` は `CGSize?` のため、`NSValue * _Nullable` または `SoraObjCVideoFrameSize` で公開する。`connectionMode` は `objcConnectionMode` (NS_ENUM) で公開し、既存の `connectionMode` へ変換する。`render(videoFrame:)` / `onDisconnect(from:)` / `onAdded(from:)` / `onRemoved(from:)` は `SoraObjC` の delegate / `SoraObjCVideoFrame` 経由にする |
| `VideoRenderer` / `VideoFrame` | `SoraObjCVideoRenderer` / `SoraObjCVideoFrame` | `VideoFrame` は `CVPixelBuffer`、幅、高さ、タイムスタンプを持つ。`CVPixelBuffer` へ変換できないフレームは `nil` とする。raw `RTCVideoFrame` は公開しない |
| `CameraVideoCapturer` / `CameraSettings` | `SoraObjCCameraVideoCapturer` / `SoraObjCCameraSettings` | `devices`、`front`、`back`、`current`、`device(for:)`、`format(for:)`、`maxFrameRate`、`start`、`stop`、`restart`、`change`、`flip`、`position`、`device`、`frameRate`、`format` を公開する。`CameraSettings.Resolution` / `FitMode` は NS_ENUM に写像する。`onCapture` によるフレーム変換は対象外 |
| `SoraCloseEvent` / `SoraError` | `SoraObjCCloseEvent` / `NSError` | `SoraCloseEvent` は code / reason / error を持つクラスに写像する。`SoraError` は domain / code / userInfo を持つ `NSError` に写像する |
| `SoraEvent` / `subscribeEvents` | 対象外 | AsyncStream は Objective-C で扱わない。イベントは delegate で提供する |

### コールバックとスレッド

- コールバックの実行スレッドは Swift API と同じく保証しない。Objective-C の利用者が UI を更新する場合は main queue へ移す。`SoraObjC` は独自の queue へ移さない。
- delegate の method は任意のスレッドから呼ばれ得る。delegate の実装が UI や共有状態を触る場合は main queue へ移すか、利用者が排他する。
- `VideoView` の `@objc` メンバーは `UIView` の main actor 隔離に従うため、main thread から呼ぶ。
- delegate の method は `@optional` とし、実装されていない通知は無視する。
- `SoraObjC` のインスタンスは delegate を弱参照し、循環参照を作らない。`SoraObjC` のクラスは `Sendable` に準拠しない。Objective-C の利用者はインスタンスを任意のスレッドから同時に操作しない。Swift API の callback から delegate を読む経路は lock で排他する。
- delegate の読み書きは `NSLock` などで排他し、配送は lock の外で行う。Swift API の handler が任意のスレッドから呼ばれ得るため、delegate の設定と配送が並行してもデータ競合しないようにする。

### 対象範囲

主要な利用フローに必要な API を対象とする。

- 接続・切断: `Sora.shared`、`Sora.connect`、`ConnectionTask`、`MediaChannel.disconnect`、`Sora.finish`、`SoraHandlers` / `MediaChannelHandlers` の接続・切断と、チャネル / ストリームの追加・除去
- 映像の表示: `VideoView`、`MediaStream.videoRenderer`、`VideoRenderer`、`VideoFrame`
- 映像の送信: `CameraVideoCapturer`、`CameraSettings`、`MediaChannel.setVideoHardMute` / `setVideoSoftMute`、`MediaStream.videoEnabled`
- 音声: `Sora.audioEnabled` / `Sora.usesManualAudio`、`MediaChannel.setAudioHardMute` / `setAudioSoftMute`、`MediaStream.audioEnabled`、`MediaStream.remoteAudioVolume`
- メッセージング: `MediaChannel.sendMessage(label:data:)`、`MediaChannelHandlers.onDataChannel` / `onDataChannelOpened` / `onDataChannelMessage` / `onReceiveSignalingJSON`

### 対象外

- `RPC` / `RPCMethodProtocol` / `RPCResponse` / `SendableRPCResponse` / `RPCErrorDetail`
- `getStats` / `getStatsSnapshot` / `Statistics` / `StatisticsSnapshot`
- `startScreenCapture` / `stopScreenCapture` / `ScreenCaptureSettings`
- `SoraEvent` / `subscribeEvents` / `AsyncStream`
- `SoraDispatcher`
- `VideoFilter` / `CameraVideoCapturerHandlers.onCapture` / `MediaStream.send(videoFrame:)`
- `MediaStream.addAudioTrackSink` / `removeAudioTrackSink` / `RTCAudioTrackSink`
- `Sora.setAudioMode` / `Sora.configureAudioSession` / `SoraHandlers.onChangeAudioRoute` / `Sora.setWebRTCLogLevel` / `Logger` の詳細設定
- `WebSocketChannelHandlers` / `Configuration.webSocketChannelHandlers`
- deprecated な handler (`MediaChannelHandlers.onDisconnectLegacy` / `MediaChannelHandlers.onReceiveSignaling`)
- raw WebRTC 型を公開する API (`MediaChannel.native` など)

## 確認事項

- 0206 の結論に従い、`SoraObjC` の生成ヘッダーと配布形態を確定する。SwiftPM のまま Objective-C から import できる場合はその経路を使い、不可の場合は framework / XCFramework のいずれかを選ぶ。
- `VideoView` の `@objc` 追加と `objcConnectionMode` プロパティの追加が、既存の Swift 利用者のソース互換性を壊さないことを `TestConsumers/Swift6Consumer` の `ConsumerCore` / `ConsumerUI` / `ConsumerLegacy` の build で確認する。
- 公開 API baseline を再生成し、`make api-check-fresh` が成功することを確認する。
- `SoraObjC` の追加によるバイナリサイズの増加を、Release build の `Sora` / `SoraObjC` の成果物で計測し、結果を PR に記載する。
- 既存の公開 Swift 型のうち `@objc` を付与するのは `VideoView` の Objective-C 表現可能なメンバーだけであり、他の公開 Swift 型には付与しない。したがって最適化への影響は `VideoView` に限定される。`VideoView` の `@objc` 追加前後で Release build のバイナリサイズと実行速度を比較し、問題がないことを確認する。

## テスト方針

モックやスタブは使用しない。

- 0206 の結論に従い、`TestConsumers` に Objective-C の consumer target (SwiftPM の target または Xcode project) を追加し、`SoraObjC` を import して主要フローを compile する。接続・切断、映像表示、カメラ操作、メッセージングの各 API を実際に呼ぶ。
- `SoraTests` の既存テストがすべて成功することを確認する。
- `make consumer-build SCHEME=ConsumerCore` / `ConsumerUI` / `ConsumerLegacy` が成功することを確認する。
- `make api-check-fresh` が成功することを確認する。
- 実機で Sora サーバーへ接続し、`SoraObjC` 経由で接続・切断、`VideoView` の表示、カメラ映像の送信、DataChannel messaging を確認する。E2E の自動テストを追加できる場合は、既存の `E2ETestBase` を Objective-C から利用する 1 本の smoke test を追加する。
- `SoraObjC` の delegate が呼ばれない場合、delegate を弱参照していること、循環参照がないことを Instruments の Leaks で確認する。

## 完了条件

- 0206 で確定した経路で `SoraObjC` を Objective-C から import し、上記の主要フローを実行できる。
- `SoraObjC` が `Package.swift` の product として公開され、Objective-C の consumer が依存できる。
- `SoraObjC` の公開 API に raw WebRTC 型が含まれていない。
- 既存の Swift 公開 API のソース互換性が保たれ、`TestConsumers/Swift6Consumer` の `ConsumerCore` / `ConsumerUI` / `ConsumerLegacy` が build できる。
- 公開 API baseline が更新され、`make api-check-fresh` が成功する。
- `SoraTests` と追加した Objective-C consumer の検証が成功する。
- `SoraObjC` のバイナリサイズ増加が計測され、PR に記載されている。
- `VideoView` の `@objc` 追加による最適化への影響が確認され、問題がないことが PR に記載されている。

## 根拠

時雨堂やサードパーティ製の iOS アプリには Objective-C で書かれたコードベースが残っており、それらを Swift へ全面移行せずに Sora を利用できるようにする。React Native のネイティブモジュールを Objective-C(++) で実装する場合にも、Sora の ObjC 対応が必要になる。既存の Swift 利用者への影響を抑えるため、既存の Swift 公開 API のソース互換性を保ったまま `SoraObjC` を追加する。
