# WebRTC.xcframework から libwebrtc_c.xcframework (webrtc_c) への完全移行

- Priority: High
- Created: 2026-06-15
- Completed:
- Model: Opus 4.7
- Branch: feature/change-migrate-to-webrtc-c-xcframework
- Polished: 2026-12-12

## 本 issue の性質と進行方針

本移行は工事規模が極端に大きく（`import WebRTC` を含む影響範囲 28 ファイル、`Sora/` 配下計 25,191 行（2026-12-12 時点））、1 issue = 1 branch = 1 PR の規約では収まらない。そのため本 issue は **移行全体の方針を保持する親 issue** として扱う。本 issue の `Branch:` で実施するのは **Phase 0（PoC）のみ**。Phase 1〜5 は Phase 0 完了後に個別 issue として新規起票し、それぞれを独立した 1 issue = 1 branch = 1 PR の単位で `shiguredo-issues` / `shiguredo-git` 規約に従って進める。

本 issue の close 条件は Phase 0 完了基準を満たし、PoC 結果から Phase 1〜5 の起票が可能と判断できる状態（または「移行は得策ではない」という結論）に到達すること。Phase 1〜5 の進捗は本 issue ではなく個別 issue で管理する。

「親 issue」は時雨堂 issue 規約には明示されていない概念だが、本 issue の規模に応じた特例として本セクションで明文化する。次節「進行ステータス」も合わせて参照。

### 進行ステータス

本 issue は `issues/` 直下（open）で扱うが、設計判断と外部リポジトリ合意が多数残るため `/auto-resolve` の対象外とする。Phase 0 着手はユーザー指示で `Branch:` のブランチを手動で切って進める。Phase 0 完了時に本 issue を `issues/closed/` に移し、Phase 1〜5 は新規起票された個別 issue で別途追跡する。`Polished:` は磨き上げ完了の記録であり、`/auto-resolve` の実行可否は本文のこの方針で判断する。

着手前に以下を確認する。これらは Phase 0 の完了条件と重なるが、着手前に必要なのは初期合意・方針案・仮検証のレベルであり、本計測と最終確定は Phase 0 で行う。初期合意・方針案・仮検証が得られない場合は `issues/pending/` に移動し、合意成立後に再 active 化する。

- `shiguredo/webrtc-rs` メンテナと「webrtc_c に追加が必要な API」リストの初期合意
- iOS deployment target（`.v14` 維持 / `.v16` 引き上げ）の方針案
- `@_implementationOnly` の Swift 6 動作仮検証

2026-12-12 時点の現状は次のとおりで、いずれも未確認である。Phase 0 着手時に再確認する。

- webrtc-rs の open issue は 0 件で、追加 API の合意は記録されていない
- `README.md` は iOS 14 以降、Flutter SDK は `.iOS("16.0")`、webrtc-rs 0.160.0 の `Cargo.toml` は `cmake-osx-deployment-target = "16.0"` であり、方針案は未確定
- 現行 `Package.swift` は `swiftLanguageModes: [.v6]` を宣言しているが、`CWebrtc` モジュールを Swift 6 モードで取り込む検証は未実施

`Branch:` の運用: Phase 0 完了時の Go 判定なら `Package.swift` 差し替えと 1 ファイル書き換えを `develop` にマージする（`feature/change-` 整合）。No-Go 判定なら本ブランチを破棄して `Sora/` への変更は入れない（`feature/debug-` 相当の運用）。

## 目的

sora-ios-sdk が依存している libwebrtc iOS SDK（`WebRTC.xcframework` / `import WebRTC` / `RTC*` プレフィックス）は Google 側で実質メンテナンスされておらず、Google 自身の内部プロダクトでの利用も公表されていない。結果として以下の問題が継続的に発生する。

- libwebrtc 本体に追加された API が ObjC SDK のラッパーに露出されない（例: `0069-add-priority-to-rtp-encoding` の `RTCRtpEncodingParameters.priority` 系の対応で発生する追従コスト）
- iOS SDK 内部のバグ（VideoToolbox / AudioSession / Metal renderer まわり）が Google 側で修正されない
- 新しい iOS バージョン対応も時雨堂が肩代わりせざるを得ない

時雨堂のスタックでは libwebrtc を `webrtc-build` で自前ビルドし、薄い C ラッパー `webrtc_c` を `shiguredo/webrtc-rs` で開発して `libwebrtc_c.xcframework` として配布している。sora-flutter-sdk は既にこの C ラッパー経由で libwebrtc を利用しており、iOS 向けの実装が存在する。sora-cpp-sdk は libwebrtc の C++ API を直接利用しており（webrtc_c は利用していない）、webrtc_c 基盤を共有するのは Flutter SDK と iOS SDK になる。

sora-ios-sdk だけが Google ObjC SDK にぶら下がっている現状は、時雨堂スタックの中で最もメンテ停滞しているコンポーネントへの構造的依存になっている。本 issue ではこの依存を完全に解消し、`libwebrtc_c.xcframework` 経由で libwebrtc を直接利用する形に移行する。これにより sora-flutter-sdk / sora-ios-sdk が同じ webrtc_c 基盤を共有する状態になる。

## 優先度根拠

- 戦略的重要性: sora-flutter-sdk / sora-ios-sdk を webrtc_c で共通化する取り組みの最後のピース。iOS だけ取り残されると、新機能・新 API 追従の二重作業が継続する。
- リスク回避: ObjC SDK のメンテ停滞は現在進行形の問題であり、放置するほど libwebrtc 本体との API 差が広がり追従コストが増大する。
- 時間的コスト構造: 移行は静的な工事費用だが、放置コストは時間とともに膨らむ。早く着手するほど総コストが小さい。
- 実証: sora-flutter-sdk が同一スタックで iOS 向けに webrtc_c を利用しており、技術的な実現可能性は確認済み。

## 現状

### 依存定義

`Package.swift` で `m156.8078.5.1` 版の `WebRTC.xcframework` を `binaryTarget` として取り込んでいる（2026-12-12 時点の develop）。

```swift
// Package.swift の libwebrtcVersion 定数と WebRTC の binaryTarget 定義
let libwebrtcVersion = "m156.8078.5.1"
.binaryTarget(
    name: "WebRTC",
    url: "https://github.com/shiguredo-webrtc-build/webrtc-build/releases/download/\(libwebrtcVersion)/WebRTC.xcframework.zip",
    checksum: "c98b26dcd21d7eda49ffb819c2f7ac3fd9344e6b26efe54e52e9a3e4032787a2"
)
```

`Package.swift` は `swift-tools-version:6.3` で、`swiftLanguageModes: [.v6]` を宣言している。`issues/0205-update-libwebrtc-m160.md`（open）は `m160.8195.0.1` への更新を扱っており、本 issue の移行先 `libwebrtc_c.xcframework` のバージョンは 0205 の完了状況に追随させる必要がある（「関連 issue」参照）。

### `import WebRTC` の分布

`Sora/` 配下（`Sora/*.swift` および `Sora/Extensions/*.swift` を含む）で `import WebRTC` しているファイルは 28 個。`Sora/` 全体は計 25,191 行（`Sora/*.swift` 計 24,962 行 + `Sora/Extensions/*.swift` 計 229 行、2026-12-12 時点の develop で計測）。`import WebRTC` を含むファイルを行数順に列挙する（行数は 2026-12-12 時点の develop で計測）:

| ファイル | 行数 | 主に使う `RTC*` 識別子 |
|---|---|---|
| `MediaChannel.swift` | 3,031 | `RTCAudioDevice`, `RTCAudioDeviceModule`, `RTCPeerConnection` |
| `PeerChannel.swift` | 2,914 | `RTCAudioSession`, `RTCDataChannel`, `RTCDataChannelDelegate`, `RTCIceCandidate`, `RTCIceCandidateErrorEvent`, `RTCIceConnectionState`, `RTCIceGatheringState`, `RTCIceTransportState`, `RTCMediaConstraints`, `RTCMediaStream`, `RTCPeerConnection`, `RTCPeerConnectionDelegate`, `RTCPeerConnectionState`, `RTCRtpParameters`, `RTCRtpSender`, `RTCRtpTransceiverDirection`, `RTCSessionDescription`, `RTCSignalingState`, `RTCVideoSource` |
| `CameraVideoCapturer.swift` | 2,131 | `RTCCameraVideoCapturer`, `RTCDispatcher`, `RTCVideoCapturer`, `RTCVideoCapturerDelegate`, `RTCVideoFrame`, `RTCVideoSource` |
| `Signaling.swift` | 1,531 | `RTCPriority`, `RTCResolutionRestriction`, `RTCRtpEncodingParameters` |
| `Sora.swift` | 1,115 | `RTCAudioSession`, `RTCAudioSessionDelegate`, `RTCCallbackLogger`, `RTCCleanupSSL`, `RTCEnableMetrics`, `RTCInitializeSSL`, `RTCLoggingSeverity`, `RTCSetMinDebugLogLevel`, `RTCShutdownInternalTracer` |
| `StreamFrameOwner.swift` | 634 | `RTCVideoCapturer`, `RTCVideoFrame`, `RTCVideoSource` |
| `MediaStream.swift` | 597 | `RTCAudioTrack`, `RTCAudioTrackSink`, `RTCMediaStream`, `RTCVideoSource`, `RTCVideoTrack` |
| `Configuration.swift` | 581 | `RTCAudioDevice`, `RTCAudioDeviceModule` |
| `ConnectionConfigurationSnapshot.swift` | 485 | `RTCAudioDevice`, `RTCConfiguration`, `RTCCryptoOptions`, `RTCIceServer`, `RTCMediaConstraints` |
| `VideoView.swift` | 460 | `RTCEAGLVideoView`, `RTCMTLVideoView`, `RTCVideoRenderer` |
| `CameraVideoPixelBuffer.swift` | 420 | `RTCCVPixelBuffer` |
| `NativePeerChannelFactory.swift` | 398 | `RTCAudioDevice`, `RTCAudioDeviceModule`, `RTCAudioSource`, `RTCAudioTrack`, `RTCDefaultVideoDecoderFactory`, `RTCDefaultVideoEncoderFactory`, `RTCMediaConstraints`, `RTCMediaStream`, `RTCPeerConnection`, `RTCPeerConnectionDelegate`, `RTCPeerConnectionFactory`, `RTCProxyType`, `RTCSSLCertificateVerifier`, `RTCVideoCodecInfo`, `RTCVideoEncoder`, `RTCVideoEncoderFactory`, `RTCVideoEncoderFactorySimulcast`, `RTCVideoSource`, `RTCVideoTrack` |
| `DataChannel.swift` | 389 | `RTCDataBuffer`, `RTCDataChannel`, `RTCDataChannelDelegate`, `RTCDataChannelState`, `RTCPeerConnection` |
| `CameraVideoFit.swift` | 350 | `RTCCVPixelBuffer`, `RTCVideoFrame`, `RTCVideoFrameBuffer`, `RTCVideoRotation`, `RTCVideoSource` |
| `AudioSessionCoordinator.swift` | 217 | `RTCAudioSessionConfiguration` |
| `Utilities.swift` | 195 | `import` のみで RTC 利用無し |
| `WebRTCConfiguration.swift` | 170 | `RTCDegradationPreference`, `RTCMediaConstraints`, `RTCSdpSemantics` |
| `Statistics.swift` | 165 | `RTCPeerConnection`, `RTCStatistics`, `RTCStatisticsReport` |
| `IOSCertificateVerifier.swift` | 161 | `RTCSSLCertificateVerifier` |
| `Extensions/RTC+Description.swift` | 123 | `RTCDataChannelState`, `RTCDegradationPreference`, `RTCDegradationPreferenceDisabled`, `RTCDegradationPreferenceMaintainFramerateAndResolution`, `RTCIceConnectionState`, `RTCIceConnectionStateCount`, `RTCIceGatheringState`, `RTCPeerConnectionState`, `RTCPriority`, `RTCRtpEncodingParameters`, `RTCRtpParameters`, `RTCSessionDescription`, `RTCSignalingState` |
| `VideoRenderer.swift` | 93 | `RTCVideoFrame`, `RTCVideoRenderer`, `RTCVideoSource` |
| `ConnectionState.swift` | 74 | `RTCPeerConnectionState` |
| `AudioDeviceModuleWrapper.swift` | 72 | `RTCAudioDeviceModule`, `RTCAudioSession`, `RTCPeerConnectionFactory` |
| `VideoFrame.swift` | 67 | `RTCCVPixelBuffer`, `RTCVideoCapturer`, `RTCVideoFrame`, `RTCVideoRotation`, `RTCVideoSource` |
| `ICETransportPolicy.swift` | 61 | `RTCIceTransportPolicy` |
| `ICECandidate.swift` | 42 | `RTCIceCandidate` |
| `SoraDispatcher.swift` | 22 | `RTCDispatcher`, `RTCDispatcherQueueType` |
| `VideoCapturer.swift` | 17 | `import` のみで RTC 利用無し |

`Utilities.swift` と `VideoCapturer.swift` は `import WebRTC` だけが残っており実利用がないため、Phase 2 では `import` 文の削除だけで済む。`ICEServerInfo.swift`（113 行）は 2026-12-12 時点で `import WebRTC` をしておらず、Phase 2 の削除対象ではない。`DummyAudioDevice.swift` は `Sora/` から `SoraTests/DummyAudioDevice.swift`（734 行）へ移動しており、Phase 4 ではなく Phase 5 のテスト再構築で扱う。

`ScreenCapture.swift`（1,267 行）は `import WebRTC` していないが、`MediaStream.send(videoFrame:)` を経由して `RTCVideoSource.capturer(_:didCapture:)` に間接依存しており、Phase 4 で `AdaptedVideoTrackSource` へ書き換える対象に含まれる。

`SoraTests/` 配下にも 24 ファイル（`SoraTests/SoraTests.swift` を含む）が `import WebRTC` している（2026-12-12 時点。`SoraTests/` 全体は計 30,636 行）。`SoraTests/SoraTests.swift` は Xcode のテンプレート（性能計測の空実装）であり、Phase 4 完了時の `WebRTC.xcframework` 削除と同時に `SoraTests/` 配下すべての `import WebRTC` を取り外す。テスト本体の再構築は Phase 5 で行う。

`Sora/Sora.h`（9 行）は ObjC umbrella header。`#import <UIKit/UIKit.h>` とプロジェクトバージョンのエクスポート宣言のみだが、Swift Package Manager の binaryTarget + `CWebrtc` モジュール（C モジュール）併用時に `module.modulemap` の構成変更が必要になる可能性があるため Phase 0 で確認する。この確認は `issues/0206-investigate-objc-import-path.md`（open）の調査範囲と重なるため、Phase 0 着手時に 0206 の結果を確認し、重複作業をしない。

### webrtc_c 側の準備状況

`shiguredo/webrtc-rs` リポジトリの `webrtc/src/webrtc_c.h` が公開する主要 API（2026-12-12 時点の develop、0.160.0 リリース後で確認）:

- PeerConnection 系: `api/peer_connection_interface.h`, `api/jsep.h`, `api/set_local_description_observer_interface.h`, `api/set_remote_description_observer_interface.h`
- RTP 系: `api/rtp_parameters.h`, `api/rtp_sender_interface.h`, `api/rtp_receiver_interface.h`, `api/rtp_transceiver_interface.h`, `api/rtp_transceiver_direction.h`, `api/priority.h`
- メディア: `api/media_stream_interface.h`, `api/media_types.h`, `api/video/*`（`adapted_video_track_source.h` / `i420_buffer.h` / `nv12_buffer.h` を含む）, `api/audio/*`（`audio_options.h` を含む）, `api/audio_codecs/*`, `api/video_codecs/*`
- Stats: `api/stats/rtc_stats_collector_callback.h`, `api/stats/rtc_stats_report.h`
- ベース: `api/environment/environment.h` / `api/environment/environment_factory.h`, `api/ref_count.h`, `api/rtc_error.h`, `api/field_trials.h`, `api/frame_transformer_interface.h`, `rtc_base/{thread, logging, ssl_*, crypto_random, time_utils}.h`, `pc/connection_context.h`
- iOS 連携: `sdk/objc/components/audio/audio_session.h`（webrtc_c.h からは公開されず直接インクルードする）, `sdk/objc/components/video_codec/RTCDefaultVideo{Encoder,Decoder}Factory.h`, `sdk/objc/native/api/video_{encoder,decoder}_factory.h`, `objc.h`（`AVAudioSessionCategory` / `AVAudioSessionMode` / `AVAudioSessionCategoryOption` の定数）
- カスタム ADM: `api/audio/audio_device.h` の `webrtc_CreateAudioDeviceModuleWithCallback` / `webrtc_AudioDeviceModule_cbs`
- ログ: `rtc_base/logging.h` の `webrtc_LogSink` / `webrtc_LoggingConfig` / `webrtc_LogMessage_InitializeLogging`
- Simulcast: `media/engine/simulcast_encoder_adapter.h` の `webrtc_SimulcastEncoderAdapter_new` と、`api/video_codecs/video_encoder_factory.h` の `webrtc_VideoEncoderFactory_new`

`webrtc/src/whip.c` / `webrtc/src/whep.c` は 2026-12-12 時点の develop には存在しない（webrtc-rs で削除済み）。現在の参照実装は `examples/whip/src/main.rs`（1,007 行）と `examples/whep/src/main.rs`（773 行）の Rust 実装であり、C のみの組み立て例ではない。C のみの完全な PeerConnection 組み立て例も 2026-12-12 時点では存在しない。sora-flutter-sdk の `apple_bridge.c` は Observer トランポリン / `AppleRenderingSink` / AudioSession ヘルパの C 実装であり、PeerConnection の組み立て例ではない。Phase 0 の PoC では、これらを参考に C ブリッジと Swift の組み立てを分けて実装する。

`PeerConnectionFactoryDependencies` は `webrtc_PeerConnectionFactoryDependencies_set_network_thread` と `_set_signaling_thread` を持ち、`webrtc_CreateModularPeerConnectionFactory` / `_WithContext` で factory を生成する。m156 で専用 worker thread が廃止され、m160 でも `worker_thread()` は存在しないため、自前で起動するスレッドは network / signaling の 2 本である（`issues/closed/0194-update-libwebrtc-m156.md` と `issues/0205-update-libwebrtc-m160.md` 参照）。ADM / AudioCodec Factory / VideoCodec Factory の注入、`PeerConnectionObserver` の C コールバック実装、SDP オファー/アンサー生成、ICE 候補処理は C API で実装できる。

### `libwebrtc_c.xcframework` の配布

`https://github.com/shiguredo/webrtc-rs/releases/download/<version>/libwebrtc_c.xcframework.zip` でリリースされている（例: sora-flutter-sdk が実取り込み中の 0.150.3、最新は 0.160.0（2026-12-08 リリース））。sora-flutter-sdk の `ios/sora_sdk/Package.swift` で `binaryTarget` として実取り込み中。

各リリースが同梱する libwebrtc のバージョンは、webrtc-rs の `Cargo.toml` の `package.metadata.external-dependencies.webrtc-build.version` で確認できる。2026-12-12 時点の対応は次のとおり。

| webrtc-rs | libwebrtc | 位置づけ |
|---|---|---|
| 0.150.3 | m150.7871.3.1 | sora-flutter-sdk が取り込み中 |
| 0.154.0 | m154.8037.1.1 | 0070 起票時の最新 |
| 0.155.0 | m155.8059.4.1 | |
| 0.156.2 | m156.8078.5.1 | 現行 sora-ios-sdk の WebRTC と一致 |
| 0.157.0 | m157.8103.4.0 | |
| 0.160.0 | m160.8195.0.1 | 0205 の更新先と一致 |

Phase 0 では、着手時点の `Package.swift` の `libwebrtcVersion` と一致する webrtc-rs を選ぶ。2026-12-12 時点では 0.156.2 が `m156.8078.5.1` と一致する。0205 が完了して `m160.8195.0.1` になった場合は 0.160.0 を使う。iOS の最低バージョンは、Flutter SDK の `.iOS("16.0")` と webrtc-rs 0.160.0 の `cmake-osx-deployment-target = "16.0"` から 16.0 が下限になる見込みで、現行の `.iOS(.v14)` 維持可否は Phase 0 で実測する。

### 参考となる Flutter SDK の iOS 実装

`shiguredo/sora-flutter-sdk` リポジトリの `ios/sora_sdk/` 配下の構成が本移行の雛形になる:

| ファイル | 行数 | 役割 |
|---|---|---|
| `Sources/CWebrtc/apple_bridge.c` | 1,393 | C ブリッジ。AudioSession 設定 / VideoFrame ヘルパ / `AppleRenderingSink` (`VideoSinkInterface` 実装) / `SoraObserverBridge` (PeerConnectionObserver トランポリン) / `DcBridgeContext` (DataChannelObserver トランポリン) |
| `Sources/CWebrtc/CWebrtc/CWebrtc.h` | 79 | C モジュールヘッダ。`apple_rendering_sink_*` / `sora_video_frame_*` / `sora_bgra_to_i420` / `sora_full_range_nv12_to_i420` / `sora_apple_set_system_tls_cert_verifier` を公開する |
| `Sources/CWebrtc/CWebrtc/module.modulemap` | 4 | Swift 連携 |
| `Sources/CWebrtc/push_audio_device.cc` | 258 | `webrtc_CreateAudioDeviceModuleWithCallback` を使うカスタム ADM。PCM を注入する |
| `Sources/CWebrtc/system_tls_certificate_verifier.c` | 169 | Apple の Security framework で `webrtc_SSLCertChain` を検証する `VerifyChain` 実装 |
| `Sources/sora_sdk/SoraCameraCapturer.swift` | 727 | `AVCaptureSession` から I420 を作って `AdaptedVideoTrackSource` に push |
| `Sources/sora_sdk/SoraVideoRendererSink.swift` | 141 | `apple_rendering_sink` から `CVPixelBuffer` を受けて `FlutterTexture` 描画（sora-ios-sdk では `MTKView` 描画に置換） |
| `Sources/sora_sdk/SoraMediaAccess.swift` | 285 | カメラ / マイク権限 |
| `Sources/sora_sdk/SoraAudioDevices.swift` | 30 | `AVAudioSession` の入力 / 出力デバイス列挙 |
| `Sources/sora_sdk/SoraScreenCapturer.swift` | 1,168 | ReplayKit の画面キャプチャ。BGRA / FullRange NV12 を I420 へ変換して `AdaptedVideoTrackSource` に push |
| `Sources/sora_sdk/SoraSdkPlugin.swift` | 34 | Flutter plugin の登録。Flutter 固有で sora-ios-sdk には移植しない |
| `Sources/sora_sdk/SoraFlutterMessageHandler.swift` | 782 | Flutter の method channel handler。Flutter 固有で sora-ios-sdk には移植しない |
| `Sources/sora_sdk/Resources/PrivacyInfo.xcprivacy` | - | Flutter SDK が同梱するプライバシーマニフェスト。sora-ios-sdk の `Sora/PrivacyInfo.xcprivacy` と同様に扱う |
| `exported_symbols.exp` | - | 公開シンボル一覧 |

Flutter SDK に雛形があるため、本移行で新規に書かないもの:

- ReplayKit 連携の `CMSampleBuffer` → I420 変換と `AdaptedVideoTrackSource` 投入（`SoraScreenCapturer.swift`）
- TURN-TLS の `VerifyChain` 実装（`system_tls_certificate_verifier.c`）
- `DummyAudioDevice` 相当のカスタム ADM（`push_audio_device.cc`。ただし `DummyAudioDevice` の API 契約は `RTCAudioDevice` プロトコルなので、C コールバックへの写像を Phase 0 で評価する）

以下は Flutter SDK に雛形が無いため、本移行では新規に書く:

- `RTCMTLVideoView` 相当の Metal レンダリング（`MTKView` への接続、YUV → RGB シェーダ、`contentMode` の `scaleAspectFit/Fill` 再現）
- `AVAudioSession` の `interruptionNotification` / `routeChangeNotification` / `mediaServicesWereResetNotification` の通知購読
- `RTCVideoEncoderFactorySimulcast` 相当のサイマルキャスト Factory（C API の `webrtc_VideoEncoderFactory_new` と `webrtc_SimulcastEncoderAdapter_new` で実装する）
- `RTCAudioDeviceModule` の `pauseRecording()` / `resumeRecording()` と `bypassVoiceProcessing` を伴う iOS ADM の生成
- `RTCCallbackLogger` 相当のログ sink（`webrtc_LoggingConfig` / `webrtc_LogSink` で実装する）
- `RTCDispatcher` 相当の dispatch（GCD 直接利用へ置き換える）

### webrtc_c でカバーできない・追加が必要な API（カテゴリと優先度）

Phase 0 PoC で必要性を実測し、`shiguredo/webrtc-rs` リポジトリで各カテゴリの追加検討 issue を起票して合意してから sora-ios-sdk 側の Phase 1 に着手する。webrtc-rs 側が「追加しない」と判断した API は sora-ios-sdk 側の代替戦略を確定する。既に webrtc_c に存在し追加依頼が不要と確認できたものは **[公開済み]** として併記する（2026-12-12 時点の develop で確認）。

優先度タグ: **[Blocker]** = Phase 1 着手のブロッカー、**[Workaroundable]** = sora-ios-sdk 側または C ブリッジ側で代替実装可能、**[Optional]** = 削除可。

- **Stats**（`api/stats/rtc_stats_report.h`）
  - [Blocker] エントリー単位の `id` / `type` / `timestamp_us` / `values` 列挙 API（または代替案として `webrtc_RTCStatsReport_ToJson` の JSON 文字列ベースに `Statistics.entries` を作り直し、`StatisticsEntry` クラスを廃止する）。2026-12-12 時点でも `webrtc_RTCStatsReport` は `ToJson` だけを公開している
- **PeerConnection**（`api/peer_connection_interface.h`）
  - [Blocker] `GetTransceivers` / `GetSenders` / `GetReceivers` 相当の C API（再 offer / mid マッピング。`webrtc_PeerConnectionObserver_cbs` の `OnTrack` 経由の transceiver 取得とは別に、現在の transceiver / sender / receiver 一覧を取得する API が無い）
  - [公開済み] `PeerConnectionObserver.OnSignalingChange`。2026-10-05 に webrtc-rs へ追加され、`webrtc_PeerConnectionObserver_cbs` に `OnSignalingChange` がある。`PeerChannel.swift` の `peerConnection(_:didChange:)`（`RTCSignalingState`）はこの C コールバックへ置き換える
  - [Workaroundable] `OnIceCandidatesRemoved`（`PeerChannel.swift` の `peerConnection(_:didRemove candidates:)` で利用、削除可否を Phase 0 で判定）
  - [Workaroundable] レガシー Plan B の `OnAddStream` / `OnRemoveStream`（`PeerChannel.swift` の `peerConnection(_:didAdd stream:)` / `peerConnection(_:didRemove stream:)` で利用）は Unified Plan の `OnTrack` ベース実装へ置き換える
  - [Optional] `OnRenegotiationNeeded`（`peerConnectionShouldNegotiate` としてデバッグログ用途で利用）
- **RtpTransceiver / RtpSender**（`api/rtp_transceiver_interface.h` / `api/rtp_sender_interface.h`）
  - [Blocker] RtpTransceiver: `mid()` / `sender()` / `direction()` / `current_direction()` / `SetDirection(WithError)` / `Stop()`。2026-12-12 時点の `RtpTransceiverInterface` のメソッドとしては `SetCodecPreferences` と `receiver()` だけを公開しており、これらは無い（`RtpTransceiverInit` の setter はあるが、既存 transceiver の操作には使えない）
  - [Blocker] RtpSender: `track()` / `SetStreamIds(_:)`（`GetParameters` / `SetParameters` / `SetTrack` / `SetFrameTransformer` は公開済み）
- **AudioSession**（`sdk/objc/components/audio/audio_session.h`。webrtc_c.h からは公開されず直接インクルードする）
  - [公開済み] `webrtc_objc_RTCAudioSession_sharedInstance` / `_lockForConfiguration` / `_unlockForConfiguration` / `_setConfiguration_active_error` / `_setActive_error` / `_initializeInput`、`webrtc_objc_RTCAudioSessionConfiguration_webRTCConfiguration` / `_setWebRTCConfiguration` / `_setCategory` / `_setMode` / `_setCategoryOptions`（2026-12-12 時点の develop で確認）
  - [Workaroundable] `useManualAudio` / `isAudioEnabled` / `overrideOutputAudioPort(_:)` は C API に無い。代替案として `AVAudioSession.sharedInstance()` を Swift 側から直接叩く（libwebrtc 内部 ADM との排他確保策が別途必要）
  - 通知（`interruptionNotification` 等）の購読は webrtc_c では公開しない方針。Swift 側で `NotificationCenter` 直接購読を実装する
- **AudioDeviceModule**（`api/audio/audio_device.h` 配下）
  - [Blocker] `bypassVoiceProcessing` 指定で iOS の ADM を生成する C API（時雨堂 `webrtc-build` パッチ `ios_stereo_audio_output.patch` 由来、Configuration の公開 API）。2026-12-12 時点の `webrtc_CreateAudioDeviceModule(env, audio_type)` に bypass 指定が無い
  - [Blocker] `pauseRecording()` / `resumeRecording()` 相当（`AudioDeviceModuleWrapper.swift` で利用。`webrtc_AudioDeviceModule_*` には `StartRecording` / `StopRecording` のみで `PauseRecording` / `ResumeRecording` が無い。`ios_audio_pause_resume.patch` は ObjC 側にだけ追加している）
  - [公開済み] ステレオ再生: `webrtc_AudioDeviceModule_SetStereoPlayout` / `StereoPlayoutIsAvailable`。現行の `RTCAudioDeviceModule::setStereoPlayoutEnabled`（`NativePeerChannelFactory.swift`）はこれへ置き換える
  - [公開済み] カスタム ADM: `webrtc_CreateAudioDeviceModuleWithCallback` / `webrtc_AudioDeviceModule_cbs`。sora-flutter-sdk の `push_audio_device.cc` が実装例。`DummyAudioDevice` の再実装案を Phase 0 で評価する
- **DataChannel**（`api/data_channel_interface.h` 周辺）
  - [Workaroundable] `OnBufferedAmountChange` コールバック（`DataChannel.swift` の `dataChannel(_:didChangeBufferedAmount:)` で現在ログ目的のみ、削除可否を Phase 0 で判定。`webrtc_DataChannelObserver_cbs` には `OnStateChange` / `OnMessage` / `OnDestroy` のみ）
- **Logger**（`rtc_base/logging.h`）
  - [公開済み] `webrtc_LogSink_new`（`OnLogMessage_log_line_ref` コールバック）、`webrtc_LoggingConfig_AddSink`、`webrtc_LoggingConfig_set_min_severity`、`webrtc_LogMessage_InitializeLogging`（2026-12-12 時点の develop で確認）。`RTCCallbackLogger` 相当はこれで実装できる。`webrtc_LogMessage_InitializeLogging` は bool を返し、0205 で確認した ObjC の `RTCInitializeLogging(_:)` と同じくプロセスで 1 回だけ有効と想定される。Phase 0 で実測する
- **VideoEncoderFactory**（`media/engine/simulcast_encoder_adapter.h` / `api/video_codecs/video_encoder_factory.h`）
  - [Workaroundable] `RTCVideoEncoderFactorySimulcast(primary:fallback:)` 相当。`webrtc_VideoEncoderFactory_new` の `webrtc_VideoEncoderFactory_cbs` で `Create` を実装し、その中で `webrtc_SimulcastEncoderAdapter_new(env, primary_factory, fallback_factory, format)` を返す C ブリッジを書けば、PeerConnectionFactory に渡せる `VideoEncoderFactory` を作れる。`RTCVideoEncoderFactorySimulcast` の C API を webrtc-rs に追加する必要はない
- **SSLCertificateVerifier**（`rtc_base/ssl_certificate.h` 周辺）
  - [公開済み] `webrtc_SSLCertificateVerifier_cbs`（`VerifyChain` / `OnDestroy`）と `webrtc_SSLCertificateVerifier_new`（2026-12-12 時点の develop で確認）。TURN-TLS で iOS の CA を使う検証は、sora-ios-sdk 側で `VerifyChain` コールバック（`SecTrust` 評価）を実装する。sora-flutter-sdk の `system_tls_certificate_verifier.c` が実装例。追加依頼は不要だが、webrtc_c 経由の TURN-TLS でこの verifier が適用されることを Phase 0 で実測する
- **AudioSource.volume**（`api/media_stream_interface.h`）
  - [Workaroundable] `AudioSourceInterface.SetVolume(_:Double)` / `GetVolume() -> Double` 相当（`MediaStream.remoteAudioVolume` の維持に必要）。2026-12-12 時点の C API は `webrtc_AudioSourceInterface` の refcounted 宣言だけで、`SetVolume` / `GetVolume` は無い
- **Dispatcher**（webrtc_c 全般）
  - [Workaroundable] `RTCDispatcher.dispatchAsync` / `RTCDispatcherQueueType` 相当。`Sora/SoraDispatcher.swift` の公開 enum は `issues/0117-remove-sora-dispatcher.md`（open）で削除予定（前提は `0116` の非推奨化）。production code での残存利用は `CameraVideoCapturer.swift` の `RTCDispatcher.dispatchAsync(on: .typeCaptureSession)` の 1 か所のみ。代替案として GCD 直接利用に切り替え（`0117` と重複作業にしないよう、本 issue 側で対応するのは webrtc_c 移行で消える `RTCDispatcher` 依存の置き換えのみ）

webrtc_c 側に依頼する C API 関数名は `webrtc-rs` の `RULES.md` 命名規則（`webrtc::Xxx` の `Yyy` 関数を `webrtc_Xxx_Yyy` に対応させる。メソッド名は C++ 側の綴りを維持し、`webrtc_PeerConnectionInterface_GetStats` のように PascalCase になる）に従う。具体的な関数シグネチャは webrtc-rs 側の起票 issue で確定する。

### 関連 issue

本 issue は以下の issue と相互作用する。着手前後の調整方針も合わせて明記する（状態は 2026-12-12 時点）。

- `issues/closed/0008-add-network-priority-to-rtp-encoding.md` (closed 2026-07-02): `RTCRtpEncodingParameters.networkPriority` への反映は実装済み。本 issue の Phase 3 で `RTCRtpEncodingParameters` 自体が消えるため、`networkPriority` 相当の設定（`webrtc::RtpEncodingParameters::network_priority`）を webrtc_c 側の RtpSender / RtpParameters 経由で維持する必要がある。あわせて encoding デコードの `networkPriority` 対応と `RTCPriority` のログ文字列表現も移行先で再実装する（`0113` で `RTCPriority` の文字列化は `Sora/Extensions/RTC+Description.swift` の `WebRTCEnumDescription` へ移し、`RTCRtpParameters.description` から `Optional(...)` を除去した。Phase 3 では C API の型を引数に取る formatter として再実装する）。
- `issues/closed/0194-update-libwebrtc-m156.md` (closed 2026-11-12): 現行の `m156.8078.5.1` への更新。専用 worker thread の廃止を含む。本 issue の移行先は、Phase 0 着手時点の `libwebrtcVersion` と一致する webrtc-rs を選ぶ（2026-12-12 時点では 0.156.2）。
- `issues/0205-update-libwebrtc-m160.md` (open): `m160.8195.0.1` への更新。webrtc-rs 0.160.0 が同じ `m160.8195.0.1` を同梱する。0205 が完了してから本 issue の Phase 0 を始める場合は 0.160.0 を使い、0205 より先に始める場合は 0.156.2 を使って後で追随する。どちらの場合も、PoC の結果にバージョンを明記する。
- `issues/0032-investigate-libwebrtc-package-update-automation.md` (open, Polished 2026-12-09): 現行 `WebRTC.xcframework` のバージョン更新自動化。0032 の現行本文は「0070 の Phase 0 が完了して移行が確定した時点で、自動化対象を `libwebrtc_c.xcframework` に読み替える必要があるかを再評価する」としており、0070 着手時に pending へ移す前提は取らない。本 issue の Phase 0 完了後に 0032 と再調整する。
- `issues/closed/0034-add-onicecandidateerror-log.md` (closed 2026-11-17): `RTCPeerConnectionDelegate.peerConnection(_:didFailToGatherIceCandidate:)` を追加済み。本 issue の Phase 3 で `OnIceCandidateError` の C コールバックベースに置き換える際、ログの内容（`url` / `errorCode` / `errorText` / `address` / `port`）と既定ログレベルでの抑止を維持する。0034 は closed のため、実装分担の調整は不要。
- `issues/0035-add-audio-session-event-handlers.md` (open): `SoraHandlers.onChangeAudioRoute` の追加。本 issue の AudioSession 通知独自実装と直接競合する。第 1 引数型 `RTCAudioSession` の変更は破壊的変更として確定する（互換性方針参照）。
- `issues/closed/0066-investigate-notice-file.md` (closed 2026-09-11): 結論は NOTICE ファイル不要・`THIRD_PARTY_LICENSES.md` 追加（libwebrtc と同梱 22 ライブラリのライセンス全文を記載）。本 issue で依存先が `webrtc-build` から `webrtc-rs` の `libwebrtc_c.xcframework` に変わるため、`THIRD_PARTY_LICENSES.md` の記載対象を同梱ライセンスに合わせて見直す。
- `issues/closed/0067-add-dummy-video-source.md` (closed 2026-06-24) / `issues/closed/0068-add-dummy-audio-source.md` (closed 2026-08-07): いずれも実装済み。`SoraTests/DummyVideoCapturer.swift` は `RTCVideoFrame` / `RTCCVPixelBuffer` 依存、`SoraTests/DummyAudioDevice.swift`（734 行）は `RTCAudioDevice` プロトコル実装（ObjC SDK 依存）。いずれも Phase 5 で webrtc_c ベースへ追従させる（`DummyAudioDevice` は `webrtc_AudioDeviceModule_cbs` ベースのカスタム ADM として再実装する案を Phase 0 で評価する）。
- `issues/pending/0009-add-stereo-audio-input.md`: `RTCAudioDeviceModule` にステレオ録音の公開 API が無いことが原因で pending（2026-09-09 に再確認）。webrtc_c では `webrtc_AudioDeviceModule_SetStereoRecording` / `StereoRecordingIsAvailable` が公開済みのため、pending 解除の検討材料になる。
- `issues/closed/0010-add-stereo-audio-output.md` (closed 2026-09-05): ステレオ音声出力は実装済みで `RTCAudioDeviceModule::setStereoPlayoutEnabled` に依存。webrtc_c では `webrtc_AudioDeviceModule_SetStereoPlayout` が公開済みのため、Phase 3 / Phase 4 で同機能を維持する。
- `issues/pending/0049-add-disable-builtin-ssl-certificates.md`: `IOSCertificateVerifier` + `webrtc-build` パッチを前提とした issue。`libwebrtc_c.xcframework` に同パッチが取り込まれるかを Phase 0 で確認する。
- `issues/pending/0059-add-vp9-hwa-decode.md`: `RTCDefaultVideoDecoderFactory.initWithH265:vp9Profile0:vp9Profile2:vp9VTB:av1:` 前提。webrtc_c で同等の Factory 初期化経路があるかを Phase 0 で確認する。
- `issues/pending/0064-add-turn-tls-client-certificate.md`: 「ObjC SDK が API を公開していない」が Pending 理由。本 issue で webrtc_c に移行すれば libwebrtc C++ レイヤーに直接アクセスできるため、Pending 解除候補。
- `issues/0116-change-deprecate-sora-dispatcher.md` (open) / `issues/0117-remove-sora-dispatcher.md` (open): `SoraDispatcher` の非推奨化と削除。`0116` の現状確認では production code からの `SoraDispatcher` 利用は 0 件で、残るのは `CameraVideoCapturer.swift` の `RTCDispatcher.dispatchAsync(on: .typeCaptureSession)` の 1 か所。本移行で `RTCDispatcher` 自体が使えなくなるため、同箇所の GCD 置き換えとの重複作業に注意する（`SoraDispatcher.swift` の削除は `0117` の責務）。
- `issues/pending/0069-add-priority-to-rtp-encoding.md`: ObjC SDK が露出していない libwebrtc API への対応事例。本 issue 完了後はこの種の追従コストが下がる。
- `issues/0206-investigate-objc-import-path.md` (open): SwiftPM の `Sora` を Objective-C から import する経路の調査。`Sora/Sora.h` と `module.modulemap` の構成、`CWebrtc` モジュールとの共存の確認が重なる。Phase 0 着手時に 0206 の結果を確認し、重複作業をしない。

## 設計方針

### 全体方針

1. `Package.swift` の `binaryTarget` を `WebRTC.xcframework` から `libwebrtc_c.xcframework` に差し替える。Phase 0〜4 の間は両 xcframework を Package.swift に併存させ、Phase 4 完了時点で `WebRTC.xcframework` を削除する。
2. C ヘッダ群を `CWebrtc` モジュールとして公開し、Swift から `@_implementationOnly import CWebrtc` で利用する。`@_implementationOnly` は Swift コンパイラの非公式属性であり、現行 `Package.swift` が宣言している Swift 6 言語モード（`swiftLanguageModes: [.v6]`）での安定動作確認は Phase 0 の必須項目とする。代替案として `package` access level / `internal import` の採用可否も Phase 0 で評価する。
3. Swift 側で `OpaquePointer` を保持する所有クラスを作り、`deinit` で C 側の `Release` / `delete` を呼ぶ。
4. PeerConnection / DataChannel の Observer は C 側にトランポリンを書き、Swift クロージャに `Unmanaged.passRetained(self).toOpaque()` 経由で `user_data` を渡す（`shiguredo/sora-flutter-sdk` の `apple_bridge.c` 内 `SoraObserverBridge` / `DcBridgeContext` を雛形として移植）。
5. iOS 固有の追加実装（カメラ / レンダラ / 権限 / AudioSession 通知 / ReplayKit 連携 / Simulcast Factory / TURN-TLS 検証 / カスタム ADM）は Flutter SDK の Swift / C ブリッジを雛形として移植する。ReplayKit 連携と TURN-TLS 検証は `SoraScreenCapturer.swift` と `system_tls_certificate_verifier.c`、カスタム ADM は `push_audio_device.cc` が雛形になる。雛形が無い領域は新規に書く（前節「参考となる Flutter SDK の iOS 実装」末尾参照）。
6. SDK のバージョンを major bump し、`RTC*` 型を公開していた public API は破壊的変更を許容する（次節「既存ユーザーへの互換性方針」参照）。

### 既存ユーザーへの互換性方針

本移行は内部実装の刷新だけでなく、`Sora/*.swift` の public API シグネチャに `RTC*` 型が直接露出している箇所が多数あるため、後方互換性を完全に維持することは不可能である。本 SDK の major バージョンを 1 つ上げ、以下の public API について破壊的変更を許容する方針とする。各 API について「ラップ用 Swift 型を新設する」「廃止する」「`internal` に降格する」のどれを採用するかは、Phase 0 完了時に最終確定する。

破壊的変更が確定または濃厚な public API（シグネチャに `RTC*` 型が露出しているもの）:

- `VideoFrame.native(capturer: RTCVideoCapturer?, frame: RTCVideoFrame)`（`VideoFrame.swift`）
- `MediaChannel.native: RTCPeerConnection?`
- `MediaStream.addAudioTrackSink(_: RTCAudioTrackSink)` / `removeAudioTrackSink(_:)`（`RTCAudioTrackSink` 露出）
- `MediaStream.remoteAudioVolume`（`AudioSource.volume` 利用、webrtc_c 側の API 追加結果に依存）
- `SoraHandlers.onChangeAudioRoute: ((RTCAudioSession, AVAudioSession.RouteChangeReason, AVAudioSessionRouteDescription) -> Void)?`（第 1 引数 `RTCAudioSession` を `AVAudioSession` に変更）
- `Sora.setWebRTCLogLevel(_: RTCLoggingSeverity)`（現行 m156 は `RTCCallbackLogger` を利用し、0205 の m160 対応で `RTCLoggingConfig` / `RTCInitializeLogging(_:)` へ置き換わる。webrtc_c には `webrtc_LogSink` / `webrtc_LoggingConfig_AddSink` / `webrtc_LoggingConfig_set_min_severity` / `webrtc_LogMessage_InitializeLogging` が公開済みのため、webrtc_c ベースへ置き換えてシグネチャを維持できる可能性が高い）
- `SignalingOffer.Encoding.rtpEncodingParameters: RTCRtpEncodingParameters`（`Signaling.swift`）
- `SignalingOffer.Encoding.scaleResolutionDownTo: RTCResolutionRestriction?`（`Signaling.swift`）
- `WebRTCInfo`（`PackageInfo.swift`、現状は `enum` の namespace で `version` / `branch` / `commitPosition` / `maintenanceVersion` / `revision` を `static let` で公開。取得経路はハードコードを継続するか `webrtc_c` の C 関数経由に切り替えるかを Phase 0 で確定）
- `Statistics` / `StatisticsEntry`（`RTCStatisticsReport` 経由）: webrtc_c の Stats API が追加されなければ `Statistics.entries` プロパティを廃止し `Statistics.jsonString: String` ベースに変更、`StatisticsEntry` クラス自体を削除する候補

挙動が変わる可能性がある public API（シグネチャに `RTC*` を含まないが内部実装が変わる）:

- `Sora.usesManualAudio` / `audioEnabled` / `configureAudioSession(block:)` / `setAudioMode(_:options:)`: `RTCAudioSession` 直接呼び出しに依存する内部実装が `AVAudioSession` 直接利用または webrtc_c 経由に変わる。シグネチャは維持されるが libwebrtc 内部 ADM との排他確保策の変更に伴って挙動差が出得る。
- `CameraVideoCapturer.captureSession: AVCaptureSession` / `devices: [AVCaptureDevice]`: `RTCCameraVideoCapturer` 由来の値が `AVFoundation` 直接利用に変わる。シグネチャは維持。

### スタック構成

移行前:

```
[Sora (Swift)]
  └─ import WebRTC（ObjC SDK ヘッダ）
       ↓
     WebRTC.xcframework（libwebrtc + ObjC ラッパー）
```

移行後:

```
[Sora (Swift)]
  ├─ 既存の Swift コード（PeerChannel / MediaChannel / Sora / ...）を C API 呼び出しに書き換え
  ├─ Swift ⇔ C 基盤（OpaquePointer 所有クラス / @convention(c) トランポリン / エラー変換）
  ├─ iOS 固有実装（カメラ / レンダラ / 権限 / AudioSession 通知）
  └─ CWebrtc (C モジュール) ─── apple_bridge.c (Observer トランポリン / RenderingSink / ヘルパ)
                                  ↓
                                libwebrtc_c.xcframework (libwebrtc + C ラッパー + ObjC SDK の一部)
```

### Swift ⇔ C 境界の基本パターン

- `webrtc_PeerConnectionInterface_refcounted*` などの参照カウント型は Swift クラスが所有し、`deinit` で `Release` を呼ぶ。
- C 関数ポインタには `@convention(c)` トランポリンを使い、`Unmanaged.passRetained(self).toOpaque()` で `user_data` を渡す。
- C 構造体は Swift 側でミラー定義し、コンバータで相互変換する。
- エラーは `webrtc_RTCError` を Swift `Error` 型に変換する。
- すべての変換層は共通モジュール（仮称 `CWebrtcSupport.swift` 等）に集約する。
- スレッドモデル: C API で network / signaling の 2 スレッドを自前起動する（m156 で専用 worker thread が廃止され、m160 でも `worker_thread()` は無い）。callback がどのスレッドで呼ばれるか、既存 `SoraDispatcher.swift` の dispatch queue 設計、`@MainActor` 隔離、将来の `@MainActor` 隔離を持つ描画 protocol の追加との整合を Phase 0 で確認する。

## 完了条件

本 issue の完了条件は **Phase 0 完了基準を満たすこと**。Phase 1 以降の完了条件は各 Phase の個別 issue で定義する。本セクション末尾には Phase 1〜5 完了時の総合条件（最終ゴール）も参考として記載する。

### Phase 0 完了基準

PoC で必ず実施する **必須項目**:

- `Package.swift` を `libwebrtc_c.xcframework` の `binaryTarget` に差し替えてビルドが通る（両 xcframework の併存を許容）。移行後の `Package.swift` 最小スニペットを Flutter SDK 版から不要部分を削除した形で作成し、本 issue の「## 解決方法」セクションに記載する。
- 採用する `libwebrtc_c.xcframework` のバージョンを確定し、同梱される libwebrtc のバージョンが Phase 0 着手時点の `Package.swift` の `libwebrtcVersion` と一致するか確認する。2026-12-12 時点では現行 `m156.8078.5.1` に対して webrtc-rs 0.156.2、0205 完了後の `m160.8195.0.1` に対して webrtc-rs 0.160.0 が対応する。checksum 取得手順（`swift package compute-checksum libwebrtc_c.xcframework.zip` 等）を実例として残す。
- `Sora/ConnectionState.swift` を 1 本だけ webrtc_c の C API 経由に書き換えてビルドと単体テストを確認する。`WebRTCConfiguration.swift` は `MediaConstraints` の C API が無く、`ICECandidate.swift` は `serverUrl` の取得経路が C API に無いため、最初の 1 本には `ConnectionState.swift`（`RTCPeerConnectionState` → `webrtc_PeerConnectionInterface_PeerConnectionState` の定数）を選ぶ。
- PoC 範囲として「PeerConnection 生成 → AddTransceiver → 簡単な offer/answer 交換 → AddIceCandidate → GetStats → Logger コールバック → ConnectionClose」までの最小 E2E ループを `Sora/` 外の使い捨てサンプル（候補: リポジトリルート直下の `tools/` または `examples/` 配下、もしくはローカル限定ブランチで管理する形。配置場所は Phase 0 着手時に決定）として 1 本書き、libwebrtc_c.xcframework だけで実機（iPhone 実機 1 台 / iOS Simulator 1 台）で動作することを確認する。スレッドモデル・Observer 配線・Stats 取得・Logger コールバックの摩擦点を実測する。
- `@_implementationOnly import CWebrtc` を Swift 6 言語モードで安定動作させられるかを確認する。現行 `Package.swift` は `swiftLanguageModes: [.v6]` を宣言済みであり、sora-flutter-sdk も `@_implementationOnly import CWebrtc` を使っている。不可なら `package` access level / `internal import` 等の代替方針を確定する。
- iOS deployment target の必要バージョンを確認する（現行 `.iOS(.v14)`、Flutter SDK は `.iOS("16.0")`、webrtc-rs 0.160.0 の `Cargo.toml` は `cmake-osx-deployment-target = "16.0"`）。`libwebrtc_c.xcframework` の最低 iOS バージョンを実測し、`.iOS(.v14)` 維持可否を判断する。維持不可と判明した場合、最低バージョン引き上げを本移行の major bump に含めるか別の major bump を切るかを判断する。
- `WebRTCInfo` の version / commitPosition 等のメタデータの入手経路を確認する（現行は `Sora/PackageInfo.swift` に `M156` / `8078` / `5` / `1` / `2a990ce0ccd00a3ad449f2201a8e5c2dad53177d` をハードコードしている。ハードコード継続か `webrtc_c` の C 関数経由かを確定する）。
- 「webrtc_c でカバーできない・追加が必要な API」のカテゴリごとに `shiguredo/webrtc-rs` リポジトリで追加検討 issue を起票し、合意結果と起票 issue リンクを本 issue の解決方法に転記する。webrtc-rs 側が「追加しない」とした項目には sora-ios-sdk 側の代替戦略を併記する。
- 「既存ユーザーへの互換性方針」セクションの破壊リストの最終版を確定する（Phase 0 結果を踏まえて項目を追加・削除）。
- `sora-ios-sdk-samples` 側で `import WebRTC` を直接使っている箇所の有無を調査し、対応 PR の予定を本 issue に追記する。
- `shiguredo/webrtc-rs` の `webrtc/RULES.md` を精読する。C API stability / semver 方針の記載は無いことを確認済み（2026-12-12 に再確認）。webrtc-rs メンテナと合意する。
- `Sora/Sora.h` の ObjC umbrella header と `CWebrtc` モジュールの共存可否を確認し、`module.modulemap` 新設の要否を判定する。`issues/0206-investigate-objc-import-path.md` の調査結果と重複しないよう、Phase 0 着手時に 0206 の結果を確認する。
- `webrtc_c` の現行 API で解消済みの項目（`OnSignalingChange`、`webrtc_LoggingConfig`、`webrtc_VideoEncoderFactory_new`、`webrtc_CreateAudioDeviceModuleWithCallback`）を前提に、「追加が必要な API」リストを更新する。特に `OnSignalingChange` は 2026-10-05 に追加済みのため、[Blocker] から外す。
- Phase 1〜5 の個別 issue の分割粒度・順序・依存関係を確定する。

Phase 0 で **情報収集する項目**（Go/No-Go 判定の参考値）:

- `.ipa` サイズ delta と起動時間 delta の計測（両 xcframework 併存中の値であり最終形を代表しないため、Phase 4 で再計測する前提）
- `apple_bridge.c` 由来のスタックトレースの Crashlytics 等でのシンボリック解決確認

Go/No-Go 基準: Phase 0 着手時に `shiguredo/sora-flutter-sdk` の webrtc_c 移行実績を調査して数値ターゲットを再校正する（sora-cpp-sdk は webrtc_c を利用していないため対象外）。校正前の暫定ターゲットは:

- PoC で書き換えた範囲の Swift コード行数が **元コードの 2 倍以内** であること（2 倍超過なら本格着手を中止し別案を検討）。
- 「webrtc_c に追加が必要な API」の [Blocker] のうち、webrtc-rs 側で追加 NG となった項目が **0 件** であること。[Workaroundable] は 2026-12-12 時点で 7 件（`OnIceCandidatesRemoved`、`OnAddStream` / `OnRemoveStream`、AudioSession の manual audio、`OnBufferedAmountChange`、`AudioSource.volume`、`RTCDispatcher`、`RTCVideoEncoderFactorySimulcast`）あり、暫定ターゲットの `3 件以内` を超える。Phase 0 着手時に sora-flutter-sdk の実績で数値ターゲットを再校正し、各項目の代替戦略が立つことを確認する。暫定ターゲットをそのまま適用して 3 件以下でなければ No-Go とする、という運用はしない。
- 数値ターゲットの根拠は Phase 0 着手時の調査結果に基づき本 issue に追記して確定する。

PoC の期限: 着手から **4 週間以内** に Go/No-Go を判断する。期限内に終わらない項目は「情報収集」へ降格させて記録する。

Phase 0 完了時の処理:

- PoC 結果を本 issue の「## 解決方法」セクションに追記する。追記内容は本セクションの「必須項目」「情報収集項目」「Go/No-Go 基準」の各項目に対する実測値・判定・根拠で構成する。
- Go 判定時: `Package.swift` 差し替えと 1 ファイル書き換えを `develop` にマージし、本 issue を `issues/closed/` に移動する。同時に Phase 1〜5 を担当する個別 issue を新規起票する。PoC で使った webrtc-rs のバージョン（0.156.2 または 0.160.0）と、対応する libwebrtc のバージョンを解決方法に明記する。
- No-Go 判定時: 本 issue の Branch を破棄し、本 issue を `issues/closed/` に移動する。Phase 1〜5 の起票はしない。本 issue の解決方法に No-Go の根拠を残す。
- `CHANGES.md` の `## develop` への追記は Go 判定時のみ、`Package.swift` 併存追加の `[UPDATE]` エントリーを追加する（`shiguredo-changelog` 参照）。No-Go 時は CHANGES.md への追記なし。

PoC を完了せずに Phase 1 以降に進むことは禁止する。Phase 0 で書いた使い捨てサンプル・Phase 0 のためだけの C ブリッジは `Sora/` には残さず、本 issue close 時点で削除する。

### Phase 1〜5 完了時の総合条件（参考）

最終的に sora-ios-sdk として完成形に到達した時点で満たすべき条件。各 Phase の個別 issue の完了条件はこれを部分的に分担する形で定義する。

- `Package.swift` から `WebRTC.xcframework` への依存が消え、`libwebrtc_c.xcframework` のみに依存している。
- `Sora/` 配下（`Sora/*.swift` および `Sora/Extensions/*.swift` を含む）および `SoraTests/` 配下に `import WebRTC` を含む Swift ファイルが 0 個。
- 既存サンプルアプリ（`sora-ios-sdk-samples`）が新 SDK で接続 / 送受信 / 切断まで通る。
- 主要シナリオの実機検証チェックリストがクリアされている（Phase 5 で実施）:
  - Sendrecv / Sendonly / Recvonly の各モード
  - カメラ前後切替
  - AirPods 接続 / 切断
  - Background audio 継続
  - 画面回転
  - 低速回線
  - ネットワーク断 → 再接続
  - DataChannel 送受信（`isOrdered` / `maxRetransmits` の preserve_order 含む）
  - 統計情報取得
  - Simulcast 接続（rid 指定送受信）
  - Spotlight 接続（focus / unfocus）
  - Multistream 受信（3 名以上）
  - Stereo Audio（Opus stereo。`0009` は pending（ステレオ入力、webrtc_c の `SetStereoRecording` で解除検討）、`0010` は実装済み（ステレオ出力））
  - 映像コーデック切替（VP8 / VP9 / H264 / H265 / AV1）
  - TURN-UDP / TURN-TCP / TURN-TLS 各経路（特に TURN-TLS で iOS CA 検証）
  - ReplayKit 画面共有
- `CHANGES.md` に最終マージ時の変更履歴を追記している（メジャーバージョン bump、互換性破壊 API のリスト、移行ガイドへのリンク）。

## 解決方法

### Phase 0: PoC（本 issue の作業範囲）

目的: Phase 1 以降の本格着手の判断材料を得る。

主要作業:

- `Package.swift` を `libwebrtc_c.xcframework` の `binaryTarget` に差し替える。Flutter SDK の `Package.swift` を雛形に最小スニペットを作成する。使用する webrtc-rs は、着手時点の `libwebrtcVersion` と一致する 0.156.2（`m156.8078.5.1`）、または 0205 完了後の 0.160.0（`m160.8195.0.1`）から選ぶ。
- `ConnectionState.swift`（74 行、`RTCPeerConnectionState` → `webrtc_PeerConnectionInterface_PeerConnectionState` の定数）を 1 本だけ webrtc_c の C API 経由に書き換える。`WebRTCConfiguration.swift` と `ICECandidate.swift` は、それぞれ `MediaConstraints` / `serverUrl` の C API が無いため、最初の 1 本には選ばない。
- 上記「Phase 0 完了基準」に列挙した全項目を実測し、本セクションに結果を追記する。

PoC 結果は本セクション末尾に「Phase 0 PoC 結果」として追記する。「Phase 0 完了基準」の各項目に対応する実測値・判定・根拠を網羅する形式とする（Phase 0 完了基準と PoC 結果フォーマットは二重定義しない）。

### Phase 1〜5（Phase 0 完了後に個別 issue として起票）

Phase 0 完了時点で確定する内容（PoC で得た行数膨張率、webrtc_c の追加 API 合意、互換性方針の最終版）を踏まえ、以下の順序で個別 issue を新規起票する。各 issue の分割粒度・カテゴリ・Branch prefix は起票時に決定する。1 issue = 1 branch = 1 PR を厳守する。

- Phase 1: Swift ⇔ C 共通インフラ（ハンドル基盤・トランポリン・エラー変換・Logger 連携）
- Phase 2: 機械置換系（`WebRTCConfiguration` / `ConnectionConfigurationSnapshot` / `ICE*` / `Statistics` / `ConnectionState`、`Utilities` と `VideoCapturer` の `import` 文除去。`ICEServerInfo` は 2026-12-12 時点で `import WebRTC` をしていないため対象外）
- Phase 3: コア層（`NativePeerChannelFactory` / `PeerChannel` / `DataChannel` / `MediaChannel` / `MediaStream` / `StreamFrameOwner` / `Signaling`、`Extensions/RTC+Description.swift` の `WebRTCEnumDescription` を C API の型を引数に取る formatter へ置き換え、同ファイルの削除を含む）
- Phase 4: メディア・iOS 固有層（`CameraVideoCapturer` / `CameraVideoFit` / `CameraVideoPixelBuffer` / `VideoView.xib` の `customClass` 書き換えを含む `VideoView`+`VideoRenderer`+`VideoFrame` / `ScreenCapture` / `Sora.swift` の AudioSession / `AudioSessionCoordinator` / `AudioDeviceModuleWrapper` / `IOSCertificateVerifier`）。Phase 4 の最終 issue で `Package.swift` から `WebRTC.xcframework` を削除し、同時に `SoraTests/` 配下 24 ファイルの `import WebRTC` を除去する。`DummyAudioDevice` は `SoraTests/DummyAudioDevice.swift` にあるため Phase 5 で扱う。
- Phase 5: 検証（`SoraTests/` の再構築（24 ファイル、計 30,636 行、`SoraTests/DummyAudioDevice.swift` を含む）・`sora-ios-sdk-samples` 対応 PR・「Phase 1〜5 完了時の総合条件」の実機検証チェックリスト全項目の合格判定）

Phase 1〜4 進行中は両 xcframework を `Package.swift` に併存させる（シンボル衝突の有無を Phase 1 着手時に検証）。

## リスクと留意点

- メモリ安全性の低下: Swift ⇔ C 境界で `OpaquePointer` / `Unmanaged.passRetained` / `@convention(c)` トランポリンを多用する。use-after-free / 参照カウント漏れ / observer 循環参照によるクラッシュを Phase 0 で実測する。
- クラッシュレポートの可読性低下: スタックトレースが C 関数名と libwebrtc 内部 C++ シンボル中心になる。Crashlytics 等でのシンボリック解決手順を Phase 0 で確認する。
- webrtc_c の若さ: 未対応 API や未発見バグの可能性あり。Flutter SDK で踏まれていない iOS 固有経路で問題が出る可能性がある。「webrtc_c に追加が必要な API」リストの [Blocker] が解消されなければ Phase 1 着手不可。
- webrtc_c の API スタビリティ: 本 issue 進行中に webrtc_c の C API が破壊的に変更されないかは未保証。`webrtc/RULES.md` に API stability / semver 方針の記載が無いことを確認済み（2026-12-12 に再確認）のため、webrtc-rs メンテナと合意する。
- libwebrtc のバージョン追随: 現行は `m156.8078.5.1` で、0205 が `m160.8195.0.1` への更新を進めている。移行先の webrtc-rs は 0.156.2（m156）と 0.160.0（m160）のどちらかを選ぶ必要があり、0205 の完了時期によって PoC の前提が変わる。Phase 0 着手時にどちらを使うかを確定し、解決方法に明記する。
- 工数見積もりの更新: `Sora/` は 25,191 行、`SoraTests/` は 30,636 行に増えており、起票時の `Sora/` 19,435 行、`SoraTests/` の `import WebRTC` 11 ファイルという前提より規模が大きい。Go/No-Go の 2 倍ルールは PoC で書き換えた範囲に対して適用し、全体の行数と混同しない。
- 大規模 PR / 長寿命ブランチ: Phase 1〜5 を進める間、`develop` で進行する他の issue 修正との conflict 解消コストが膨らむ。Phase ごとに小さい PR で `develop` へ小まめにマージする。
- 外部リポジトリへの波及: `shiguredo/webrtc-rs` への API 追加 PR（複数）、`sora-ios-sdk-samples` への対応 PR、ドキュメント（jazzy / DocC）更新等、本リポジトリ外の作業が複数発生する。
- xcframework サイズ・起動時間: `-all_load` で全静的ライブラリを強制ロードするため、現行と比較して悪化する可能性がある。Phase 0 で実測（情報収集）、Phase 4 で本格計測する。
- NOTICE / LICENSE: 依存先が `webrtc-build` から `webrtc-rs` の `libwebrtc_c.xcframework` に変わる。`issues/closed/0066-investigate-notice-file.md` の結論（NOTICE 不要・`THIRD_PARTY_LICENSES.md` に帰属表示）に合わせ、`THIRD_PARTY_LICENSES.md` の記載対象を `libwebrtc_c.xcframework` の同梱ライセンスへ更新する計画を Phase 0 で確定する。

## 参考リソース

- `shiguredo/sora-flutter-sdk` リポジトリの `ios/sora_sdk/`
  - `Package.swift`（binaryTarget / `CWebrtc` / linkerSettings の雛形）
  - `Sources/CWebrtc/apple_bridge.c`（Observer トランポリン / `AppleRenderingSink` / AudioSession ヘルパ）
  - `Sources/CWebrtc/CWebrtc/CWebrtc.h`（C モジュールヘッダ）
  - `Sources/CWebrtc/CWebrtc/module.modulemap`
  - `Sources/CWebrtc/push_audio_device.cc`（カスタム ADM の実装例）
  - `Sources/CWebrtc/system_tls_certificate_verifier.c`（TURN-TLS の証明書チェーン検証）
  - `Sources/sora_sdk/SoraCameraCapturer.swift`
  - `Sources/sora_sdk/SoraVideoRendererSink.swift`
  - `Sources/sora_sdk/SoraMediaAccess.swift`
  - `Sources/sora_sdk/SoraAudioDevices.swift`
  - `Sources/sora_sdk/SoraScreenCapturer.swift`
  - `Sources/sora_sdk/Resources/PrivacyInfo.xcprivacy`
  - `exported_symbols.exp`
- `shiguredo/webrtc-rs` リポジトリの `webrtc/`
  - `RULES.md`（C ラッパー作成ルール、命名規則。C API stability / semver 方針の記載は無い）
  - `src/webrtc_c.h`（メインヘッダ）
  - `src/webrtc_c/api/` 配下の C ヘッダ群（`peer_connection_interface.h` / `rtp_transceiver_interface.h` / `rtp_sender_interface.h` / `audio/audio_device.h` / `stats/rtc_stats_report.h` / `rtc_base/logging.h` など）
  - `src/webrtc_c/sdk/objc/`（Factory + AudioSession の C ラッパー）
  - `examples/whip/src/main.rs` / `examples/whep/src/main.rs`（Rust での PeerConnection 組み立て例。C のみの組み立て例は 2026-12-12 時点で存在しない）
- libwebrtc 本体（`webrtc-checkout` の `src/sdk/objc/` 等、xcframework 内部で利用される ObjC 実装の参照用）
- `shiguredo/sora-cpp-sdk` リポジトリ（libwebrtc を C++ API で直接利用する実例。`cmake/FindWebRTC.cmake` が C++ ヘッダ直参照である証左。webrtc_c 移行の数値ターゲット校正は sora-flutter-sdk の実績を参照する）
- 既存 sora-ios-sdk: `Sora/` 配下全ファイル
