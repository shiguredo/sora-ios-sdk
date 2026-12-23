# Sora target に strict memory safety mode を導入する

- Created: 2026-12-21
- Completed: 2026-12-23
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
- `xcodebuild` に `OTHER_SWIFT_FLAGS` を渡すと、`Package.swift` の `swiftSettings` で指定した `.strictMemorySafety()` が上書きされて `-strict-memory-safety` が渡されないことを最小の package で確認した。`Makefile` の `build` と `.github/workflows/build.yml` は `OTHER_SWIFT_FLAGS` を渡している。
- `Sora` の公開 API に `UnsafePointer`、`OpaquePointer`、`Unmanaged` は露出していない。strict memory safety mode を有効にしても公開 API の型と ABI は変わらない。
- `Sora/StreamFrameOwner.swift` の `dummyCapturer` は `nonisolated(unsafe)` の static property で、使用時に診断が出る。`Sora/MediaChannelConfiguration.swift` の `maxBitRate` も `nonisolated(unsafe)` だが、クラス自体が `@available(*, unavailable)` で Sora 内から参照されていない。
- Xcode 26.6 / `iphoneos26.5` でも 52 件の診断が出ることを `0211` の検証で確認した。`0208` 完了後の Xcode 27.2 / `iphoneos27.2` では未確認である。`0211` で確認したとおり、Swift 6.3 では C API の安全な overload に `-enable-experimental-feature SafeInteropWrappers` が必要だが、現在の WebRTC の公開 API に適用先はない。

## 設計方針

- `Package.swift` の `Sora` target に `.strictMemorySafety()` を追加する。`SoraTests` と consumer package には導入しない。`-warnings-as-errors` の gate は現在どおり `Makefile` と CI に置き、`Package.swift` には入れない。
- `Makefile` の `build` と `.github/workflows/build.yml` の `OTHER_SWIFT_FLAGS` に `-strict-memory-safety` を明示し、xcodebuild 経由でも strict memory safety mode が有効になるようにする。
- CI で `-strict-memory-safety` が無言で外れないよう、`.github/workflows/build.yml` と `.github/workflows/consumer-test.yml` で Sora の compile コマンドにフラグが含まれることを build log で確認する。
- 52 件の診断を、公開 API と実行時の挙動を変えずに解消する。診断箇所には `unsafe` 式を必要最小限の範囲で付け、なぜ安全かの不変条件を日本語のコメントで書く。
- `Sora/CameraVideoPixelBuffer.swift` の `RowCopy` は呼び出し側が CVPixelBuffer の lock とポインタの寿命を保証する private の補助型なので `@unsafe` とし、利用箇所を `unsafe` で明示する。`@safe` にする場合は、型が安全なインターフェースを提供していることをコードとコメントで説明できる場合に限る。
- 安全な代替 API が使える箇所は置き換える。`Sora/Logger.swift` の `String(format:)` は文字列補間へ、`Sora/Utilities.swift` の `String(format:arguments:)` はゼロ埋めの安全な実装へ置き換える。`Sora/SignalingState.swift` の `OperationQueue.underlyingQueue` は `dispatchQueue` の保持と設定順序をコメントで説明したうえで `unsafe` を付ける。
- `Sora/StreamFrameOwner.swift` の `dummyCapturer` は、`RTCVideoCapturer` が delegate 以外の状態を持たないことを確認したうえで、`StreamFrameOwner` の instance property にして static な共有と `nonisolated(unsafe)` をやめる。これにより使用時の診断もなくなる。
- `Sora/DeviceInfo.swift` や `Sora/DataChannel.swift` のポインタを使う処理では、ポインタと長さの対応、確保・解放の対応、バッファの lock 範囲をコメントで明示する。C の `__counted_by` などによる安全な overload は、現在の WebRTC API には適用先がないため使わない。
- `0070` の移行で `OpaquePointer` / `Unmanaged` や C API を使う箇所が増えた場合も、同じ strict memory safety mode の下で unsafe な境界を明示する。本 issue では現在のコードの対応に限る。
- 対象 Xcode での確認は、本 issue の CI (Xcode 26.6 / `iphoneos26.5`、`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) で行う。Xcode 26.6 / `iphoneos26.5` で 52 件の診断が出ることは `0211` で確認済みである。`0208` 完了後の Xcode 27.2 / `iphoneos27.2` で差分があれば本 issue に記録する。

## 検証方法

- Xcode 26.6 / `iphoneos26.5` (`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) で `make build`、`make consumer-build SCHEME=ConsumerCore`、`make consumer-check-negative`、`make api-check-fresh` を実行する。
- `make build` と `.github/workflows/build.yml` の `Build` のログに `-strict-memory-safety` が渡され、`StrictMemorySafety` の診断が出ないことを確認する。
- consumer の build では、Sora の compile に `-strict-memory-safety` が含まれることを確認する。Xcode 26.6 の consumer build では Sora に `-suppress-warnings` が渡るため、診断の有無は判定しない。
- `make all` で fmt と lint を実行し、`SoraTests` を実行する。

## 完了条件

- `Package.swift` の `Sora` target に `.strictMemorySafety()` が追加されていること。
- `Makefile` の `build` と `.github/workflows/build.yml` の `OTHER_SWIFT_FLAGS` に `-strict-memory-safety` が含まれ、その build で `StrictMemorySafety` の診断が出ないこと。
- `.github/workflows/build.yml` と `.github/workflows/consumer-test.yml` が、Sora の compile コマンドに `-strict-memory-safety` が含まれることを確認していること。
- `make build` と `.github/workflows/build.yml` の `Build` が、対象 Xcode で `StrictMemorySafety` の診断なしに成功すること。
- consumer の build が成功し、Sora の compile に `-strict-memory-safety` が含まれること。対象 Xcode 26.6 の consumer build では Sora に `-suppress-warnings` が渡るため、consumer build では strict memory safety の診断の有無を判定しない。
- `make api-check-fresh` が成功し、公開 API baseline に差分がないこと。
- `SoraTests` のテストが成功すること。
- 各 `unsafe` 箇所に、安全性の根拠を説明する日本語のコメントがあること。

## 関連 issue

- `0211`: 本 issue の前提となる調査。strict memory safety mode を導入する方針を記録した。
- `0070`: `WebRTC.xcframework` から `libwebrtc_c.xcframework` への移行。移行後は `OpaquePointer` / `Unmanaged` を使う箇所が増える。
- `0208`: Xcode 27 以降への toolchain 更新。完了後は対象 Xcode が Xcode 27.2 / `iphoneos27.2` になる。

## 解決方法

### 実装

- `Package.swift` の `Sora` target に `.strictMemorySafety()` を追加した。
- `Makefile` の `build` と `.github/workflows/build.yml` の `OTHER_SWIFT_FLAGS` に `-strict-memory-safety` を追加し、xcodebuild の `OTHER_SWIFT_FLAGS` による上書きで無効にならないようにした。
- 52 件の strict memory safety 診断を解消した。unsafe な操作を `unsafe` 式や `@unsafe` で明示し、`String(format:)` は文字列補間、`String(format:arguments:)` は安全なゼロ埋め実装へ置き換えた。`StreamFrameOwner` の `dummyCapturer` は instance property にした。`DataChannel` のチェックサム生成は、4 バイトの big-endian を `Data` に安全に組み立てる形へ変更した。
- `.github/workflows/build.yml` と `.github/workflows/consumer-test.yml` に、Sora の compile に `-strict-memory-safety` が渡ったことを build log で確認する step / check を追加した。Xcode 26.6 の consumer build では Sora に `-suppress-warnings` が渡るため、consumer の check はフラグ伝播のみを確認し、strict memory safety の診断 gate は root の build に置いた。
- `SoraTests/StopwatchTests.swift` にフォーマッタのテストを追加し、`CHANGES.md` の `### misc` に `[UPDATE]` エントリを追加した。

### 検証結果

- Xcode 27.0 / Swift 6.4 / `iphoneos27.0` で、`Sora` target に `.strictMemorySafety()` を追加した状態で次を確認した。
  - `make build` が成功し、build ログに `-strict-memory-safety` が含まれ、`StrictMemorySafety` と `UnnecessaryUnsafe` の診断が出なかった。
  - `make consumer-build SCHEME=ConsumerCore` が成功し、consumer 側の `Sora` compile に `-strict-memory-safety` が含まれることを確認した。ローカルの Xcode 27.0 では strict memory safety の診断も出なかったが、対象 Xcode 26.6 の consumer build では Sora に `-suppress-warnings` が渡るため、consumer build の診断有無は判定に使わず、root の `make build` と `build.yml` で確認する。
  - `make consumer-check-negative` が 4 件すべて期待どおり失敗した。Xcode 27.0 の module の最小 deployment target は iOS 15.0 のため、ローカルでは `API_TARGET=arm64-apple-ios15.0` を指定した。
  - `SoraTests` を iPhone 17 Pro / iOS 26.5 Simulator で実行し、709 件中 43 件がスキップ (環境変数未設定 32 件、実カメラ等 11 件)、0 件の失敗だった。
  - `make fmt-lint` と `make lint` が成功した。
- `build.yml` と `consumer-test.yml` に、Sora の compile コマンドへ `-strict-memory-safety` が渡ったことを build log で確認する step / check を追加し、ローカルの build log で同じ grep 条件が一致することを確認した。`consumer-test.yml` の check はフラグ伝播のみを確認し、strict memory safety の診断は `build.yml` で確認する。
- Swift 6.4 と Swift 6.3.3 の `swiftc -strict-memory-safety` による typecheck で、strict memory safety の診断が 52 件から 0 件になった。
- Xcode 26.6 / `iphoneos26.5` の CI (PR #464) で、Build、Consumer Test、E2E Test、TSan が成功した。`make api-check-fresh` は Consumer Test で成功した。
- `make api-check-fresh` はローカルの Xcode と baseline の環境が一致しないため実行しなかった。ローカルの Xcode 27.0 でビルドした module の API ダンプと committed baseline を比較し、公開 API の追加・削除は確認されなかった。
