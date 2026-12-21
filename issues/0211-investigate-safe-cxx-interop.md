# Swift の Safe C++ Interop を sora-ios-sdk で利用できるか調査する

- Created: 2026-12-21
- Completed: {YYYY-MM-DD}
- Branch: feature/investigate-safe-cxx-interop
- Polished: 2026-12-21

## 目的

Swift.org の Safely Mixing Swift and C/C++ (https://www.swift.org/documentation/cxx-interop/safe-interop/) が提供する機能を sora-ios-sdk でどこまで利用できるかを明らかにする。対象は strict memory safety mode と、C/C++ の型と API に付ける安全性注釈 (non-escapable 型、`lifetimebound`、bounds annotation による `Span` / `MutableSpan` overload) である。現在の SDK は Swift のみで構成され、WebRTC を Objective-C のバイナリ framework として利用している。C++ を直接 import しない構成でこれらの機能を適用できるかを整理し、strict memory safety mode を Sora target に導入するかの方針と根拠を決定する。

## 現状

- `Package.swift` は `WebRTC` を binaryTarget として依存し、`Sora` target は Swift のみである。C/C++ の target はない。
- `WebRTC.xcframework` の module map は Objective-C の umbrella header を公開する。公開ヘッダーに C++ の型やヘッダーはない。`import WebRTC` は `Sora` target の 28 ファイルで使われている。
- WebRTC が公開する C の関数は SSL 初期化、ログ、トレース、メトリクス、field trials の類で、ポインタと長さの組を持つ関数はない。
- `RTCVideoDecoderH265` には `const uint8_t *` と `size` を取る Objective-C のインスタンスメソッド (`setHVCCFormat:size:width:height:`、`decodeData:size:timeStamp:`) がある。ドキュメントの Limitations では Objective-C のクラスに宣言したメソッドシグネチャが bounds annotation の対象外とされているため、これらも対象外である。
- Sora の公開 API に `UnsafePointer`、`OpaquePointer`、`Unmanaged` は露出していない。`MediaChannel.native` などで公開する WebRTC 型は Objective-C のクラスと enum (`RTCPeerConnection`、`RTCRtpEncodingParameters`、`RTCLoggingSeverity`、`RTCResolutionRestriction`、`RTCPriority` など) である。
- Sora の実装では、`UnsafeMutablePointer` / `UnsafeMutableRawPointer` / `UnsafeMutableBufferPointer` / `UnsafeRawBufferPointer` を `Sora/CameraVideoPixelBuffer.swift`、`Sora/DataChannel.swift`、`Sora/DeviceInfo.swift` の 3 ファイルで使い、ポインタを受け取る C / Objective-C API に `&` でポインタを渡している箇所が `Sora/IOSCertificateVerifier.swift`、`Sora/PeerChannel.swift`、`Sora/ScreenCapture.swift`、`Sora/URLSessionWebSocketChannel.swift` の 4 ファイルにある。`nonisolated(unsafe)` は `Sora/StreamFrameOwner.swift` の `dummyCapturer` (参照あり) と `Sora/MediaChannelConfiguration.swift` の `maxBitRate` (宣言のみ) にある。Xcode 27.0 / Swift 6.4 で `-strict-memory-safety` を付けて Sora の Swift ソースを型検査すると 52 件の診断が出る。内訳は `expression uses unsafe constructs but is not marked with 'unsafe'` が 51 件、`struct 'RowCopy' has storage involving unsafe types` が 1 件である。主なファイルは `Sora/CameraVideoPixelBuffer.swift`、`Sora/DataChannel.swift`、`Sora/DeviceInfo.swift`、`Sora/IOSCertificateVerifier.swift`、`Sora/PeerChannel.swift` である。
- `swift-tools-version:6.3` の package で SwiftPM の `.strictMemorySafety()` を指定できることを確認した。
- 検証環境は Xcode 27.0 / Swift 6.4 である。現行の README と CI の動作条件は Xcode 26.6 / `iphoneos26.5` で、`0208` は Xcode 27.2 / `iphoneos27.2` への更新を扱っている。

## 調査結果

- C++ の型と API に付ける注釈 (`SWIFT_NONESCAPABLE`、`SWIFT_ESCAPABLE`、`lifetimebound`、`lifetime_capture_by` など) は、Sora が C++ のヘッダーを import しないため現在は対象がない。Sora に C++ のソースや target もない。
- bounds annotation による `Span` / `MutableSpan` の安全な overload は、現在の WebRTC の公開 API では適用先がない。C の関数にポインタと長さの組がなく、ポインタと長さの組を持つ Objective-C メソッド (`RTCVideoDecoderH265`) は Objective-C のクラスに宣言したメソッドシグネチャの制約に当たる。
- API Notes で bounds annotation を補う経路は、ドキュメント上は C の関数が対象で、Objective-C のクラスに宣言したメソッドには使えない。WebRTC の Objective-C メソッドに注釈を付けても Swift 6.4 では bounds annotation から safe overload が生成されないため、安全性注釈を利用するには `WebRTC.xcframework` 側に注釈付きの C API やラッパーを追加する必要があり、sora-ios-sdk の変更だけでは完結しない。
- strict memory safety mode は Sora の Swift コードに適用できる。公開 API の型は変わらないが、52 件の診断箇所に `unsafe` の明示などの対応が必要になる。
- 最小の C モジュールで `__counted_by` と `__noescape` を付けた関数を import すると、Xcode 27.0 / Swift 6.4 では `-enable-experimental-feature SafeInteropWrappers` なしで `Span` 版 overload が生成され、`arm64-apple-ios14.0` 向けに型検査できた。ドキュメントは Swift 6.2 時点で experimental フラグを必要としているため、対象 Xcode で再確認する。

## 調査項目

- 対象 Xcode は現行の README と CI に合わせて Xcode 26.6 / `iphoneos26.5` とする (`0208` が先に完了した場合は Xcode 27.2 / `iphoneos27.2` に読み替える)。この対象 Xcode で `.strictMemorySafety()` と安全な overload の挙動を確認し、検証環境 (Xcode 27.0 / Swift 6.4) の結果との差異を記録する。
- strict memory safety mode を Sora target に導入する場合の変更範囲を確定し、採用可否とその根拠をこの issue に記録する。導入する場合は実装用の別 issue を起票し、導入しない場合は別 issue を起票しない。
- C API の安全性注釈を将来利用する可能性を記録する。`WebRTC.xcframework` の差し替えや C ラッパーの追加はこの issue では行わない。

## 完了条件

- 現在の構成で C++ 向けの注釈と安全な overload が使えない理由が、WebRTC の公開インターフェースと Sora の構成に基づいて記録されていること。
- strict memory safety mode を Sora に導入するかの方針と根拠がこの issue に記録され、導入する場合は実装用の別 issue が起票されていること。
- 対象 Xcode (Xcode 26.6 / `iphoneos26.5`、`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) で調査結果を確認し、差異があれば記録されていること。

## 関連 issue

- `0070`: `WebRTC.xcframework` から `libwebrtc_c.xcframework` への移行。対応は未定であり、本 issue のブロック要因ではない。移行した場合は C API のポインタと長さの組に安全性注釈を付ける選択肢が増える。また移行後は `OpaquePointer` / `Unmanaged` を使う箇所が増え、strict memory safety mode の対応量が変わるため、採用可否の判断ではこの影響も確認する。
- `0208`: Xcode 27 以降への toolchain 更新。本 issue の前提にはしない。`0208` が先に完了した場合は、検証対象を Xcode 27.2 / `iphoneos27.2` に読み替える。
