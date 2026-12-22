# Swift の Safe C++ Interop を sora-ios-sdk で利用できるか調査する

- Created: 2026-12-21
- Completed: 2026-12-22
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
- 最小の C モジュールで `__counted_by` と `__noescape` を付けた関数を import すると、Xcode 27.0 / Swift 6.4 では `-enable-experimental-feature SafeInteropWrappers` なしで `Span` 版 overload が生成され、`arm64-apple-ios14.0` 向けに型検査できた。Objective-C のクラスに宣言したメソッドに同じ注釈を付けても `Span` 版 overload は生成されないことを確認した。Swift 6.3 のリリースブランチのソースでは `SafeInteropWrappers` が experimental feature のままであるため、Xcode 26.6 で C の安全な overload を使う場合は `-enable-experimental-feature SafeInteropWrappers` が必要である。現在の WebRTC の公開 API に適用先はない。
- Xcode 27.0 / Swift 6.4 / `iphoneos27.0` で `Sora` の Swift ソースに `-strict-memory-safety` を付けて型検査すると、52 件の診断が出ることを再確認した。ファイル別の内訳は `Sora/CameraVideoPixelBuffer.swift` 21 件、`Sora/DataChannel.swift` 13 件、`Sora/DeviceInfo.swift` 6 件、`Sora/IOSCertificateVerifier.swift` 4 件、`Sora/PeerChannel.swift` 2 件、`Sora/Logger.swift` / `Sora/ScreenCapture.swift` / `Sora/SignalingState.swift` / `Sora/StreamFrameOwner.swift` / `Sora/URLSessionWebSocketChannel.swift` / `Sora/Utilities.swift` 各 1 件である。
- SwiftPM の `.strictMemorySafety()` は PackageDescription の interface で 6.2 以降に利用可能と宣言されている。最小の SwiftPM package で `.strictMemorySafety()` が `-strict-memory-safety` を渡すことを確認した。
- Xcode 26.6 と同じ Swift 6.3.3 の toolchain を取得して確認した。Swift 6.3.3 で `Sora` の Swift ソースに `-strict-memory-safety` を付けて型検査すると、52 件の診断が Swift 6.4 と同じ箇所に出た。Swift 6.3.3 は `iphoneos27.0` の Swift interface に含まれる `-target-arch-variant` を解釈できないため、そのフラグだけを除いた `iphoneos27.0` のコピーを使った。
- 診断の対象となる API の注釈は、同じ 26.5 SDK 系列の `MacOSX26.5.sdk` を使った probe で確認した。Foundation の `String(format:)` / `OperationQueue.underlyingQueue`、CoreVideo の `CVPixelBufferGetBaseAddress`、Security の `SecTrustEvaluateWithError`、Compression の `compression_encode_buffer`、zlib の `adler32`、CoreMedia の `CMSampleBufferCreateCopy`、`Data.withUnsafeBytes`、`String.withCString`、`nonisolated(unsafe)` の参照、unsafe storage を持つ型は、Swift 6.3.3 と Swift 6.4.4 で同じ診断になった。
- Swift 6.3.3 では `__counted_by` と `__noescape` を付けた C 関数の `Span` 版 overload は `-enable-experimental-feature SafeInteropWrappers` を付けた場合だけ生成され、Swift 6.4.4 ではフラグなしで生成される。Objective-C クラスのメソッドには、どちらのコンパイラでも `Span` 版 overload は生成されない。
- GitHub Actions の `macos-26` ランナー (run 50950517054) で Xcode 26.6 (17F113) / Swift 6.3.3 / `iphoneos26.5` の検証を実施した。`Sora` の Swift ソースに `-strict-memory-safety` を付けた型検査は 52 件の診断で、Swift 6.4 / `iphoneos27.0` での結果と診断箇所も完全に一致した。
- 同じ検証で、`swift-tools-version:6.3` の SwiftPM package に `.strictMemorySafety()` を指定すると `-strict-memory-safety` が渡されること、`__counted_by` と `__noescape` を付けた C 関数の `Span` 版 overload は `-enable-experimental-feature SafeInteropWrappers` を付けた場合だけ生成されることを確認した。Objective-C クラスのメソッドには、フラグの有無にかかわらず `Span` 版 overload は生成されなかった。
- `0208` 完了後の Xcode 27.2 / `iphoneos27.2` は未確認である。現在の対象 Xcode は Xcode 26.6 / `iphoneos26.5` であり、対象 Xcode での確認は完了した。

## 方針

- strict memory safety mode を `Sora` target に導入する。
- 根拠は次のとおりである。
  - 52 件の診断はすべて `unsafe` 式や `@unsafe` / `@safe` の付与、安全な代替 API への置き換えで解消でき、公開 API と ABI を変えない。
  - `.strictMemorySafety()` は PackageDescription 6.2 以降で利用でき、`swift-tools-version:6.3` の現行構成で指定できる。追加のツールチェーン要件は生じない。
  - リポジトリの build 経路は `-warnings-as-errors` でビルドしているため、診断が残る間は build が失敗する。診断を解消すれば、以降の変更で unsafe な操作が暗黙に増えるのを防げる。
  - `0070` の移行後は `OpaquePointer` / `Unmanaged` や C API のポインタを扱う箇所が増える。strict memory safety mode を先に導入しておくと、移行で増える unsafe な境界も明示される。移行を見越して導入を見送る理由にはならない。
- 実装は別 issue の `0212` で行う。対象 Xcode (Xcode 26.6 / `iphoneos26.5`) での確認は完了した。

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
- `0212`: strict memory safety mode を `Sora` target に導入する実装 issue。

## 解決方法

Swift.org の Safely Mixing Swift and C/C++ が提供する機能を sora-ios-sdk の現状に照らして調査し、strict memory safety mode を `Sora` target に導入する方針を確定した。実装は別 issue の `0212` で行う。

- Sora は Swift のみの target で、C/C++ の target を持たない。WebRTC の公開ヘッダーに C++ の型はなく、公開 C API にポインタと長さの組を持つ関数もない。ポインタと長さの組を持つ Objective-C メソッド (`RTCVideoDecoderH265`) は Objective-C クラスのメソッドシグネチャの制約に当たるため、C++ の安全性注釈や bounds annotation による `Span` / `MutableSpan` overload の適用先は現在の構成にない。
- strict memory safety mode は Sora の Swift コードに適用できる。公開 API と ABI は変わらないが、52 件の診断箇所に `unsafe` 式や `@unsafe` / `@safe` の付与、安全な代替 API への置き換えが必要になる。`0070` の移行後は `OpaquePointer` / `Unmanaged` を扱う箇所が増えるが、strict memory safety mode を先に導入しておくことで unsafe な境界を明示できる。WebRTC.xcframework の差し替えや C ラッパーの追加はこの issue では行っていない。
- Xcode 26.6 (17F113) / Swift 6.3.3 / `iphoneos26.5` で GitHub Actions の検証 (run 50950517054) を実行し、以下の結果を確認した。Swift 6.4 / `iphoneos27.0` での結果との差異はない。
  - `Sora` の strict memory safety 型検査は 52 件で、診断箇所も一致する。
  - SwiftPM の `.strictMemorySafety()` は `-strict-memory-safety` を渡す。
  - `__counted_by` と `__noescape` を付けた C 関数の `Span` 版 overload は `-enable-experimental-feature SafeInteropWrappers` を付けた場合だけ生成される。
  - Objective-C クラスのメソッドには `Span` 版 overload は生成されない。
- `0208` 完了後の Xcode 27.2 / `iphoneos27.2` は未確認であり、`0208` 完了後は `0212` の実装時に確認する。
- 以上により、本 issue の完了条件をすべて満たした。
