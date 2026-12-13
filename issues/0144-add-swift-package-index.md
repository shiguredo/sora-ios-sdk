# Swift Package Index に Sora iOS SDK を登録する

- Created: 2026-09-11
- Completed:
- Branch: feature/add-swift-package-index
- Polished: 2026-12-13

## 目的

Swift Package Index に Sora iOS SDK を登録し、Swift Package としての検索・発見性を高める。

## 現状

Sora iOS SDK はリポジトリルートに `Package.swift` を持つ Swift Package として公開されているが、Swift Package Index には未登録である。`https://swiftpackageindex.com/shiguredo/sora-ios-sdk` は 404 を返し、登録を促す案内が表示される。

Swift Package Index の登録条件（<https://swiftpackageindex.com/add-a-package>）との照合結果は以下のとおりであり、リポジトリ側で確認した範囲では、本パッケージで対応が必要な未達条件は確認できない。

- パッケージリポジトリが公開されていること（`shiguredo/sora-ios-sdk` は公開され、アーカイブされていない）
- リポジトリルートに有効な `Package.swift` があること
- Swift 5.0 以上で記述されていること（現行は `swift-tools-version:6.3`。Swift 6 言語モードで、SwiftPM 6.3 以降が必要）
  - `swift-tools-version:6.3` より古い Swift toolchain では manifest を解釈できず incompatible 表示になるが、最新の Swift toolchain では問題ない
- セマンティックバージョンのリリースタグが 1 つ以上あること
  - 最新の安定版タグ `2026.5.1` があり、`MAJOR.MINOR.PATCH` として解釈できる（`2027.1.0-canary.0` などの canary タグとは別）
- 最新の Swift toolchain で `swift package dump-package` が有効な JSON を出力すること（Swift 6.4.3 で有効な JSON を出力することを確認済み）
- 登録 URL がプロトコルと `.git` 拡張子を含むこと（`https://github.com/shiguredo/sora-ios-sdk.git`）
- すべてのパッケージがエラーなくコンパイルできること
  - SPI は iOS 以外の各プラットフォーム（macOS / tvOS / watchOS / visionOS / Linux / Wasm / Android）でもビルドを試みるが、ビルドできないプラットフォームは incompatible（グレー）表示になるだけで、掲載自体は可能である
  - `Package.swift` の `platforms` は `.iOS(.v14)` のみで、バイナリターゲット `WebRTC` も iOS 用のスライスのみを含むため、iOS 以外のビルドは成功しない（前述のとおり incompatible 表示になるだけで、iOS 専用パッケージの掲載例は存在する。例: `AgoraIO/AgoraRtcEngine_iOS` は iOS 以外が incompatible 表示）

Swift 6.4.3 の `swift package dump-package` の出力からは、`platforms` が `ios` の `14.0` のみであることと、product `Sora` と `WebRTC`、バイナリターゲット `WebRTC` の構成が読み取れる。

## 設計方針

- <https://swiftpackageindex.com/add-a-package> の「Add Package(s)」から SwiftPackageIndex/PackageList の issue を立て、`https://github.com/shiguredo/sora-ios-sdk.git` を登録する
- iOS 専用パッケージだが、Swift Package Index にはビルド対象プラットフォームを限定する設定は存在しない（Builds FAQ の「Is it possible to hide failing builds for unsupported platforms?」への回答は「Not currently.」）。非対応プラットフォームは incompatible（グレー）表示になるだけであるため、`.spi.yml` は追加しない
- 登録後、Swift Package Index が案内する shields.io バッジ（プラットフォーム互換 / Swift バージョン）を README に追加する

## 完了条件

- `https://swiftpackageindex.com/shiguredo/sora-ios-sdk` がパッケージページとして表示され、Swift Package Index の検索結果でも参照できること
- Swift Package Index のビルド結果で、最新の Swift toolchain による iOS のビルドが成功していること（`swift-tools-version:6.3` より古い Swift と iOS 以外のプラットフォームは incompatible 表示でよい）
- README に Swift Package Index の shields.io バッジ（プラットフォーム互換 / Swift バージョン）が追加されていること

## 解決方法
