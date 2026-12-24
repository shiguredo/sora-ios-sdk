# 対応する最低 iOS を 18 に上げる

- Created: 2026-12-24
- Completed: {YYYY-MM-DD}
- Branch: feature/change-raise-minimum-ios-to-18
- Polished: 2026-12-24

## 目的

iOS の下限サポートバージョンを 14 から 18 に上げる。iOS 18 の対応 iPhone は A12 Bionic 以降であり、A11 以前の iPhone はサポート対象外になる。iPadOS 18 は A10 Fusion を搭載する iPad (第 7 世代) もサポートするため、対応端末の下限は iPhone と iPad で異なる。iOS 14〜17 向けの互換分岐と検証を終了する。後方互換のない変更であり、Sora を利用するアプリは deployment target を iOS 18.0 以上に上げる必要がある。

## 現状

- `Package.swift` の `platforms` は `.iOS(.v14)`。Sora を SwiftPM で利用するアプリの deployment target の下限を決めている
- `TestConsumers/Swift6Consumer/Package.swift` の `platforms` も `.iOS(.v14)` で、外部の consumer と同じ形の検証をしている
- `Makefile` の `API_TARGET` は `arm64-apple-ios14.0` で、公開 API baseline の生成・比較と consumer の負例コンパイルに使う。`TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.info.txt` の `target` も `arm64-apple-ios14.0`
- `README.md` のシステム条件と `skills/sora-ios-sdk/SKILL.md` の動作条件は iOS 14 以降。外部カメラの説明とサンプルコードは iPadOS 17.0 以降を前提に `#available(iOS 17.0, *)` で分岐している
- `Sora/CameraVideoCapturer.swift` の `CameraVideoCapturer.devices` は外部カメラを `#available(iOS 17.0, *)` で分岐して取得している。`SoraTests/CameraVideoCapturerTests.swift` の `testDevicesContainExternalCameraOnIPad` も iOS 17 未満を skip する
- `Sora/DataChannel.swift` の `ZLibUtil` に、iOS 12 のサポートが不要になれば `NSData.compressed(using:)` / `decompressed(using:)` へ置き換える TODO がある
- 未完了の `0072` は `Package.swift` の `.iOS(.v14)` 据え置きを前提に `AVSampleBufferDisplayLayer` を使う計画で、この API は iOS 18 で非推奨になった。`0192` は「iOS 14-26 では ReplayKit」、pending の `0059` は「最小サポート iOS 14、A11 以前は VP9 HWA 不可」と書いている
- 2026-12-24 に手元の Xcode 27.0 / `iphoneos27.0` で `Sora` を `arm64-apple-ios14.0-simulator` と `arm64-apple-ios18.0-simulator` 向けに型検査した結果は error 0 件で、診断内容に差分はなかった。`SoraTests` にも iOS 18 起因の新しい非推奨警告はなかった。Xcode 26.6 / `iphoneos26.5` では未確認
- `WebRTC.xcframework` の `MinimumOSVersion` は 14.0 であり、Sora の deployment target を 18.0 にしてもリンクできる。WebRTC の再ビルドや checksum の変更は不要
- CI の Build は `generic/platform=iOS`、E2E は iOS 26.5 Simulator で実行しており、iOS 14〜17 の runtime は使っていない

## 設計方針

- `Package.swift` と `TestConsumers/Swift6Consumer/Package.swift` の `platforms` を `.iOS(.v18)` に変更する。`swift-tools-version` はルートの `Package.swift` が 6.3、consumer の `Package.swift` が 6.2 のままで変更しない
- `Makefile` の `API_TARGET` を `arm64-apple-ios18.0` に変更する。baseline は `make api-baseline` で再生成し、`make api-check-fresh` が成功することを確認する。baseline JSON には target や availability の情報がないため JSON の差分は出ない見込みだが、`info.txt` の `target` は `arm64-apple-ios18.0` に変わる
- `0208` と `README.md` / `skills/sora-ios-sdk/SKILL.md` / `Makefile` / baseline / `CHANGES.md` が重なる。`0208` が先に完了した場合は Xcode 27.2 / `iphoneos27.2` と `iphoneos27.2.*` の baseline を前提に同じ手順を行う。`0208` が未完了なら現在の Xcode 26.6 / `iphoneos26.5` で行う
- `README.md` と `skills/sora-ios-sdk/SKILL.md` の iOS 条件を iOS 18 以降に変更する。外部カメラの「iPadOS 17.0 以降」とサンプルコードの `#available(iOS 17.0, *)` を削除する。USB-C 搭載 iPad という条件は残す
- `Sora/CameraVideoCapturer.swift` の `CameraVideoCapturer.devices` から `#available(iOS 17.0, *)` のガードを削除し、`CameraVideoCapturer.devices` と `CameraSettings.deviceID` の doc comment から iPadOS 17.0 以降の記述を削除する。`SoraTests/CameraVideoCapturerTests.swift` の `testDevicesContainExternalCameraOnIPad` から `#available(iOS 17.0, *)` と `XCTSkip` を削除し、doc comment の iPadOS 17.0 以降の記述も削除する
- `CHANGES.md` の `## develop` の main 先頭に `- [CHANGE] 対応する最低 iOS を 18.0 に上げる` を担当者行付きで追記し、iOS 18.0 未満がサポート対象外になってアプリの deployment target を iOS 18.0 以上に上げる必要があることを書く。あわせて、`## develop` に既にある外部カメラの `[ADD]` 行から「iPadOS 17.0 以降の」を削除し、USB-C 搭載 iPad の条件だけを残す (リリース済みの履歴は変更しない)
- `.github/workflows/`、`.jazzy.yaml`、`Sora/Info.plist`、`PrivacyInfo.xcprivacy`、`Package.resolved` は変更しない
- README 等に iOS 14 の記述を残さない。ただし `CHANGES.md` のリリース済みの履歴と `issues/` は変更しない

## スコープ外

- `Sora/DataChannel.swift` の `ZLibUtil` を `NSData.compressed(using:)` / `decompressed(using:)` へ置き換える作業
- `NSLock` を `OSAllocatedUnfairLock` や `Mutex` へ置き換える作業、`DispatchQueue.asyncAfter` を `Task.sleep(for:)` へ置き換える作業
- `0072` の `AVSampleBufferDisplayLayer` から `AVSampleBufferVideoRenderer` への設計見直し。下限 18 では iOS 17 以降の API を分岐なしに使えるため、`0072` 側で扱う
- `sora-ios-sdk-samples` / `sora-ios-sdk-quickstart` の deployment target 更新と、公式ドキュメント (`sora-ios-sdk-doc`) のシステム条件の更新 (別リポジトリ)
- `WebRTC.xcframework` の `MinimumOSVersion` を 14.0 から上げる作業 (webrtc-build 側)
- iOS 27 以降の ScreenCaptureKit 対応 (`0192`)

## 変更対象

- `Package.swift`
- `TestConsumers/Swift6Consumer/Package.swift`
- `Makefile`
- `TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` / `.info.txt` (`0208` 完了後は `iphoneos27.2.*`)
- `README.md` / `skills/sora-ios-sdk/SKILL.md`
- `Sora/CameraVideoCapturer.swift` / `SoraTests/CameraVideoCapturerTests.swift`
- `CHANGES.md`

## テスト方針

モックやスタブは使用しない。実際の Xcode と SDK (Xcode 26.6 / `iphoneos26.5`、`0208` 完了後は Xcode 27.2 / `iphoneos27.2`) で確認する。

- `make build` が成功する
- `make consumer-build SCHEME=ConsumerCore` / `ConsumerUI` / `ConsumerLegacy` / `ConsumerSwift5`、`make consumer-check-negative`、`make api-check-fresh` が成功する
- `make fmt-lint` と `make lint` が違反 0 件である
- `swift package dump-package` の `platforms` が iOS `18.0` を示す
- `arm64-apple-ios18.0-simulator` 向けの型検査で `Sora` / `SoraTests` が error 0 件になり、iOS 18 の deployment target 化で新しい非推奨警告やコンパイルエラーが出ない
- `Sora` / `SoraTests` / `README.md` / `skills/sora-ios-sdk/SKILL.md` に `#available(iOS 17` や `iPadOS 17.0` の記述が残っておらず、`CHANGES.md` の `## develop` にも `iPadOS 17.0` の記述が残っていないこと (リリース済みの `CHANGES.md` の履歴と `issues/` は除く)
- feature branch の CI で `Build` / `Consumer Test` / `E2E Test` が成功する

## 完了条件

- `Package.swift` と `TestConsumers/Swift6Consumer/Package.swift` の `platforms` が `.iOS(.v18)` であること
- `Makefile` の `API_TARGET` が `arm64-apple-ios18.0`、公開 API baseline の `info.txt` の `target` が `arm64-apple-ios18.0` で、`make api-check-fresh` が成功すること
- `README.md` のシステム条件と `skills/sora-ios-sdk/SKILL.md` の動作条件が iOS 18 以降になっており、外部カメラの iOS 17 分岐が削除されていること
- `Sora` / `SoraTests` から iOS 17 向けの availability 分岐が削除されていること
- `Sora` / `SoraTests` / `README.md` / `skills/sora-ios-sdk/SKILL.md` に `#available(iOS 17` や `iPadOS 17.0` の記述が残っておらず、`CHANGES.md` の `## develop` にも `iPadOS 17.0` の記述が残っていないこと (リリース済みの `CHANGES.md` の履歴と `issues/` は除く)
- `CHANGES.md` の `## develop` に `[CHANGE]` が担当者行付きで追記されていること
- テスト方針のすべての検査 (build / consumer / negative / API / fmt-lint / lint / `swift package dump-package` / 型検査 / 残存記述検査 / CI) が成功すること
- `README.md` / `skills/sora-ios-sdk/SKILL.md` / `Package.swift` / `Makefile` / `TestConsumers/Swift6Consumer/Package.swift` に iOS 14 を前提にした記述が残っていないこと

## 関連 issue

- `0208`: Xcode 27 以降の toolchain への更新。本 issue と `README.md` / `skills/sora-ios-sdk/SKILL.md` / `Makefile` / baseline / `CHANGES.md` が重なるため、先に完了するか並行して調整する
- `0072`: `SampleBufferVideoRenderer` の追加。iOS 14 据え置きと `AVSampleBufferDisplayLayer` 採用を前提にしており、本 issue 完了後に前提を同期する
- `0192`: iOS 27 以降の ScreenCaptureKit 対応。`iOS 14-26` の ReplayKit の記述を本 issue 完了後に同期する
- `0059` (pending): VP9 HWA 対応。最小 iOS 14 と A11 以前の記述を本 issue 完了後に同期する
- `0017` / `0210` / `0213` / `0206` / `0070` / `0144`: 調査時の前提に iOS 14 を含むため、本 issue 完了後に `refresh-issue` で同期する
