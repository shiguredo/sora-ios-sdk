# Sora target に strict memory safety mode を導入する

- Created: 2026-12-21
- Completed: {YYYY-MM-DD}
- Branch: feature/refactor-enable-strict-memory-safety
- Polished: {YYYY-MM-DD}

## 目的

`0211` の調査結果に基づき、`Sora` target で Swift の strict memory safety mode を有効にする。unsafe な操作を `unsafe` 式や `@unsafe` / `@safe` で明示させ、今後 unsafe な操作が暗黙に増えるのを防ぐ。

## 現状

- `Package.swift` の `Sora` target には `swiftSettings` がなく、strict memory safety mode は無効である。`swift-tools-version` は 6.3 で、`.strictMemorySafety()` は PackageDescription 6.2 以降で追加されている。
- Xcode 27.0 / Swift 6.4 / `iphoneos27.0` で `Sora` の Swift ソースに `-strict-memory-safety` を付けて型検査すると、52 件の診断が出る。内訳は `expression uses unsafe constructs but is not marked with 'unsafe'` が 51 件、`RowCopy` の unsafe storage が 1 件である。
- ファイル別の件数は次のとおりである。
  - `Sora/CameraVideoPixelBuffer.swift`: 21 件
  - `Sora/DataChannel.swift`: 13 件
  - `Sora/DeviceInfo.swift`: 6 件
  - `Sora/IOSCertificateVerifier.swift`: 4 件
  - `Sora/PeerChannel.swift`: 2 件
  - `Sora/Logger.swift` / `Sora/ScreenCapture.swift` / `Sora/SignalingState.swift` / `Sora/StreamFrameOwner.swift` / `Sora/URLSessionWebSocketChannel.swift` / `Sora/Utilities.swift`: 各 1 件
- 主な診断は、CoreVideo / zlib / Compression / Security / Foundation などポインタを取る C / Objective-C API の呼び出し、`String(format:)`、`OperationQueue.underlyingQueue`、`nonisolated(unsafe)` の参照、`RowCopy` の unsafe storage である。
- リポジトリの build 経路 (`Makefile` の `build` と `.github/workflows/build.yml`) は `-warnings-as-errors` を渡す。strict memory safety mode の診断は warning なので、`.strictMemorySafety()` を追加すると、診断を解消するまで build が失敗する。必要のない `unsafe` 式には `#UnnecessaryUnsafe` の warning が出るため、`unsafe` は診断箇所に限定して付ける。
- `Sora` の公開 API に `UnsafePointer`、`OpaquePointer`、`Unmanaged` は露出していない。strict memory safety mode を有効にしても公開 API の型と ABI は変わらない。
- `Sora/StreamFrameOwner.swift` の `dummyCapturer` は `nonisolated(unsafe)` の static property で、使用時に診断が出る。`Sora/MediaChannelConfiguration.swift` の `maxBitRate` も `nonisolated(unsafe)` だが、クラス自体が `@available(*, unavailable)` で Sora 内から参照されていない。
- Xcode 26.6 / `iphoneos26.5` (`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) での診断数は未確認である。`0211` で確認したとおり、Swift 6.3 では C API の安全な overload に `-enable-experimental-feature SafeInteropWrappers` が必要だが、現在の WebRTC の公開 API に適用先はない。

## 設計方針

- `Package.swift` の `Sora` target に `.strictMemorySafety()` を追加する。`SoraTests` と consumer package には導入しない。`-warnings-as-errors` の gate は現在どおり `Makefile` と CI に置き、`Package.swift` には入れない。
- 52 件の診断を、公開 API と実行時の挙動を変えずに解消する。診断箇所には `unsafe` 式を必要最小限の範囲で付け、なぜ安全かの不変条件を日本語のコメントで書く。
- `Sora/CameraVideoPixelBuffer.swift` の `RowCopy` は呼び出し側が CVPixelBuffer の lock とポインタの寿命を保証する private の補助型なので `@unsafe` とし、利用箇所を `unsafe` で明示する。`@safe` にする場合は、型が安全なインターフェースを提供していることをコードとコメントで説明できる場合に限る。
- 安全な代替 API が使える箇所は置き換える。`Sora/Logger.swift` の `String(format:)` は文字列補間へ、`Sora/Utilities.swift` の `String(format:arguments:)` はゼロ埋めの安全な実装へ置き換える。`Sora/SignalingState.swift` の `OperationQueue.underlyingQueue` は `dispatchQueue` の保持と設定順序をコメントで説明したうえで `unsafe` を付ける。
- `Sora/StreamFrameOwner.swift` の `dummyCapturer` は、`RTCVideoCapturer` が delegate 以外の状態を持たないことを確認したうえで、`StreamFrameOwner` の instance property にして static な共有と `nonisolated(unsafe)` をやめる。これにより使用時の診断もなくなる。
- `Sora/DeviceInfo.swift` や `Sora/DataChannel.swift` のポインタを使う処理では、ポインタと長さの対応、確保・解放の対応、バッファの lock 範囲をコメントで明示する。C の `__counted_by` などによる安全な overload は、現在の WebRTC API には適用先がないため使わない。
- `0070` の移行で `OpaquePointer` / `Unmanaged` や C API を使う箇所が増えた場合も、同じ strict memory safety mode の下で unsafe な境界を明示する。本 issue では現在のコードの対応に限る。
- 対象 Xcode での確認は、本 issue の CI (Xcode 26.6 / `iphoneos26.5`、`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) で行う。Xcode 26.6 / `iphoneos26.5` で診断数が Xcode 27.0 と異なる場合は、その差分も本 issue または `0211` に記録する。

## 検証方法

- Xcode 26.6 / `iphoneos26.5` (`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) で `make build`、`make consumer-build SCHEME=ConsumerCore`、`make consumer-check-negative`、`make api-check-fresh` を実行する。
- ビルドのログに `StrictMemorySafety` の診断が出ないことを確認する。
- `make all` で fmt と lint を実行し、`SoraTests` を実行する。

## 完了条件

- `Package.swift` の `Sora` target に `.strictMemorySafety()` が追加されていること。
- `make build`、`.github/workflows/build.yml` の `Build`、および consumer の build が、対象 Xcode で `StrictMemorySafety` の診断なしに成功すること。
- `make api-check-fresh` が成功し、公開 API baseline に差分がないこと。
- `SoraTests` のテストが成功すること。
- 各 `unsafe` 箇所に、安全性の根拠を説明する日本語のコメントがあること。

## 関連 issue

- `0211`: 本 issue の前提となる調査。strict memory safety mode を導入する方針を記録した。
- `0070`: `WebRTC.xcframework` から `libwebrtc_c.xcframework` への移行。移行後は `OpaquePointer` / `Unmanaged` を使う箇所が増える。
- `0208`: Xcode 27 以降への toolchain 更新。完了後は対象 Xcode が Xcode 27.2 / `iphoneos27.2` になる。
