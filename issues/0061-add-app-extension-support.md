# App Extension に対応する

- Priority: Low
- Created: 2026-06-06
- Completed:
- Model: Sonnet 4.6
- Branch: feature/add-app-extension-support
- Polished: 2026-09-24

## 目的

SDK を `APPLICATION_EXTENSION_API_ONLY = YES` の設定でビルドできるようにし、App Extension からカメラキャプチャ以外の Sora の API を利用できるようにする。カメラキャプチャは App Extension では提供しない。App Extension で利用できる API の範囲は、`RTCCameraVideoCapturer` に依存しない範囲とする。

## 優先度根拠

App Extension 内で WebRTC 接続を行うユースケース（例: CallKit Extension、Notification Service Extension など）の需要が現状確認されていない。また現在の ScreenCapture 実装（`RPScreenRecorder` ベースのアプリ内画面キャプチャ）は Broadcast Upload Extension とは別のアーキテクチャであり、Extension 対応を追加しても ScreenCapture 機能が Extension 内で動作するようになるわけではない。これらの理由から Low とする。

## 現状

`APPLICATION_EXTENSION_API_ONLY = YES` は Xcode の Extension ターゲットで `-application-extension` を有効にし、`NS_EXTENSION_UNAVAILABLE_IOS` が付いた API の参照をコンパイルエラーにする。現行の `Sora` ターゲットでこの設定を有効にすると、少なくとも次の 1 点がエラーになる。実ビルドで全エラーを列挙すること。

- `Sora/CameraVideoCapturer.swift` の `RTCCameraVideoCapturer` 参照。`WebRTC.xcframework` の `RTCCameraVideoCapturer.h` はクラス宣言に `NS_EXTENSION_UNAVAILABLE_IOS("Camera not available in app extensions.")` を持ち、`CameraNativeStorage` の `native` プロパティ、`CameraVideoCapturer.devices`、`CameraVideoCapturer.format`、`CameraVideoCapturer.init(device:)` などがこの型を直接参照している。

以前の issue 本文で候補に挙げていた次の API は、`iPhoneOS26.5.sdk` のヘッダーに `NS_EXTENSION_UNAVAILABLE_IOS` が付いていないため、`-application-extension` のコンパイルエラーにはならない。

- `Sora/DeviceInfo.swift` の `currentSystemInfo()` が使う `UIDevice`
- `Sora/ScreenCapture.swift` の `ScreenCaptureController` が使う `RPScreenRecorder`
- `Sora/VideoView.swift` の `UIView` と `RTCMTLVideoView`。`RTCEAGLVideoView` はコメント中にのみ現れ、コードでは使っていない
- `Sora/AspectRatio.swift` の `CGSize` / `CGFloat`
- `Sora/AudioMode.swift` / `Sora/AudioSessionCoordinator.swift` / `Sora/Sora.swift` / `Sora/SoraEvent.swift` が使う `AVAudioSession`

`WebRTC.xcframework` の `RTCEAGLVideoView.h` にも `NS_EXTENSION_UNAVAILABLE_IOS` があるが、`Sora` のコードは `RTCMTLVideoView` だけを使っているため、この型はエラーにならない。

`Package.swift` は `APPLICATION_EXTENSION_API_ONLY` を直接設定できない。`-application-extension` を `Sora` ターゲットのコンパイルに確実に渡すには、`xcodebuild` の `OTHER_SWIFT_FLAGS` に追加するか、`swiftc -typecheck -application-extension` を使う。Extension ターゲットに SwiftPM の `Sora` を組み込むだけでは、`Sora` ターゲットにこのフラグが渡る保証がないため、ビルドログの `Sora` のコンパイル行に `-application-extension` が含まれることを確認する。

`WebRTC.xcframework` はバイナリターゲットであり、`APPLICATION_EXTENSION_API_ONLY` の設定はバイナリから確認できない。Extension に同梱して App Store の validation を通るかは別途確認が必要である。

## 設計方針

`RTCCameraVideoCapturer` は App Extension では利用できないため、これを含むカメラキャプチャの実装を Extension 向けのビルドから外す必要がある。単一の `Sora` ターゲットのまま `lazy var` や実行時の条件分岐で回避することはできない。`NS_EXTENSION_UNAVAILABLE_IOS` は参照の位置で診断されるため、初期化のタイミングを遅らせてもエラーは消えない。

実装方法は次のいずれかを選択する。現時点ではどれが適切かの設計判断が付いていないため、本 issue は pending とする。

- 案 A: `Sora` を extension-safe なコアとカメラキャプチャのターゲットに分割し、App Extension 向けにはカメラキャプチャを含まない product を提供する。`CameraVideoCapturer` / `CameraSettings` / `CameraStateOwner` / `VideoMute` など、カメラに依存する公開 API の扱いを決める必要がある。
- 案 B: App Extension 向けの product ではカメラキャプチャを提供しないことを明示し、カメラ関連の公開型を Extension の product に含めない。既存のアプリ向け `Sora` product の API と挙動は変えない。
- 案 C: `WebRTC.xcframework` の `RTCCameraVideoCapturer.h` から `NS_EXTENSION_UNAVAILABLE_IOS` を外すパッチを `webrtc-build` に追加する。ただし App Extension でカメラが実際に使えないことは変わらないため、ビルドを通すだけの回避策となり、採用は推奨しない。

どの案でも、`UIDevice` / `RPScreenRecorder` / `UIView` / `AspectRatio` の置き換えは不要である。`DeviceInfo.systemName` / `systemVersion` はシグナリングの `environment` に使われているため、置き換える場合でも `PeerChannel` の `makeSignalingConnect` が生成する文字列表現を変えないこと。

## pending にした理由

2026-12-12 時点で、`APPLICATION_EXTENSION_API_ONLY = YES` でビルドできない実際の原因は、`Sora/CameraVideoCapturer.swift` が `RTCCameraVideoCapturer` を参照していることである。`WebRTC.xcframework` の `RTCCameraVideoCapturer.h` は `NS_EXTENSION_UNAVAILABLE_IOS("Camera not available in app extensions.")` を持ち、`CameraNativeStorage` の `native`、`CameraVideoCapturer.devices`、`CameraVideoCapturer.format`、`CameraVideoCapturer.init(device:)` など複数の箇所でこの型を直接使っている。

カメラキャプチャは `CameraVideoCapturer` / `CameraSettings` / `CameraStateOwner` / `VideoMute` / `MediaChannel` にまたがって実装されており、単一の `Sora` ターゲットのまま参照を除去できない。Extension 向けの product を分けるか、カメラ関連の公開 API を利用できない形にするか、`webrtc-build` 側で注釈を外すかの設計判断が必要である。`UIDevice` / `RPScreenRecorder` / `UIView` / `AspectRatio` は `iPhoneOS26.5.sdk` のヘッダーに `NS_EXTENSION_UNAVAILABLE_IOS` がなく、これらを置き換えても実際のエラーは解消しない。

さらに、`WebRTC.xcframework` はバイナリターゲットであり、`APPLICATION_EXTENSION_API_ONLY` の設定はバイナリから確認できない。Extension に同梱して App Store の validation を通るか、または `webrtc-build` 側で Extension 向けの設定が必要かも未確認である。

設計判断が付き、Extension 向けに提供する API の範囲と `WebRTC.xcframework` の扱いが確定した時点で reopened にする。

## 完了条件

- `-application-extension` を付けた `Sora` ターゲットのビルドで、`RTCCameraVideoCapturer` を含むコンパイルエラーが 0 件になること
- Extension 向けに提供する API の範囲が決まり、カメラキャプチャを提供しないことがドキュメントに明記されていること
- Extension に `WebRTC.xcframework` を同梱する場合、App Store の validation を通ることを確認するか、同梱しない構成を明記すること
- 既存の非 Extension 環境での動作が変わらないこと（カメラキャプチャ・画面共有・音声の各機能が引き続き動作すること）
- 公開 API を変更する場合は、`TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` と `iphoneos26.5.info.txt` を同じ変更で再生成し、`make api-check-fresh` が成功すること
- `CHANGES.md` の `## develop` に、変更内容に応じた `[ADD]` / `[UPDATE]` / `[CHANGE]` のエントリを追記すること
