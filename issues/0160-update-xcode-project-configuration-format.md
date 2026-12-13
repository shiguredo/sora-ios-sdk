# sora-ios-sdk-quickstart と sora-ios-sdk-samples の Xcode プロジェクト設定ファイル形式を更新する

- Created: 2026-09-17
- Completed: {YYYY-MM-DD}
- Branch: feature/update-xcode-project-configuration-format
- Polished: 2026-12-13

## 目的

Apple は Xcode 27.2 以降で、Xcode プロジェクトの設定ファイルのデフォルトを、従来の property list 形式の `.pbxproj` から、階層構造を持つ JSON 形式の `.xcproj` へ変更している。Xcode 27 以降は両形式をサポートするため、どちらの形式でもプロジェクトを開ける。

Sora iOS SDK の利用例である `sora-ios-sdk-quickstart` と `sora-ios-sdk-samples` も JSON 形式へ移行し、プロジェクト設定の差分を確認しやすく、設定変更を安全にレビューできる状態にする。

## 前提

- 変更するのは sora-ios-sdk-quickstart と sora-ios-sdk-samples の 2 リポジトリで、sora-ios-sdk 本体のコードと Xcode プロジェクトは変更しない。`Branch:` は両リポジトリに切るブランチ名であり、各リポジトリの `master` から切る
- `.xcproj` は Xcode 27 以降と互換で、Xcode 27.2 以降のデフォルト形式である。Project Format を JSON に変更する UI は Xcode 27.2 以降で利用できる
- GitHub Actions の `xcode-27` イメージには Xcode 27.0 / 27.1 / 27.2 と iOS 27.2 SDK が入っている。既定の Xcode は 27.1 なので、`XCODE` で `/Applications/Xcode_27.2.app` を明示する。`macos-26` イメージには Xcode 27.2 が入っていないため、`runs-on` を `xcode-27` に変更する
- Xcode 27.2 の動作要件は macOS 26.6 以降である。Xcode 27.2 は Swift 6.4 を含み、SwiftPM 6.3 以降の要件を満たす

## 現状

両リポジトリの Xcode プロジェクトは、現在も `.xcodeproj` 内の `project.pbxproj` を利用している。

- `sora-ios-sdk-quickstart/SoraQuickStart.xcodeproj/project.pbxproj`
  - `SoraQuickStart` ターゲットと `Sora` / `WebRTC` / `SwiftLintPlugins` の Swift Package 依存関係を定義している
  - プロジェクトの `objectVersion` は `54`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp.xcodeproj/project.pbxproj`
  - `SamplesApp` ターゲットと `Sora` / `WebRTC` / `SwiftLintPlugins` の Swift Package 依存関係を定義している
  - `PBXFileSystemSynchronizedRootGroup` によるファイルシステム同期グループを利用している
  - プロジェクトの `objectVersion` は `70`

また、両リポジトリの次のファイルは、`0124` / `0125` の対応後は Xcode 26.6 / `iphoneos26.5` を前提にしている。README と `build.yml` に Xcode 26.2 の記述は残っていない。

- `sora-ios-sdk-quickstart/.github/workflows/build.yml`
  - `build` job の `runs-on: macos-26`、`XCODE: /Applications/Xcode_26.6.app`、`XCODE_SDK: iphoneos26.5`
- `sora-ios-sdk-quickstart/README.md`
  - `macOS 26.2 以降 (Xcode 26.6 の動作要件)`、`Xcode 26.6 以降`、`SwiftPM 6.3 以降が必要です (Xcode 26.6 に同梱)`
- `sora-ios-sdk-samples/.github/workflows/build.yml`
  - `build` job の `runs-on: macos-26`、`XCODE: /Applications/Xcode_26.6.app`、`XCODE_SDK: iphoneos26.5`
- `sora-ios-sdk-samples/README.md`
  - `macOS 26.2 以降`、`Xcode 26.6 以降`、`SwiftPM 6.3 以降が必要です (Xcode 26.6 に同梱)`

Apple の説明では、`.xcproj` は Xcode 27 以降で利用できる。プロジェクト設定ファイルだけを JSON 形式へ移行して Xcode 26.6 のままにすると、現在のシステム条件と実際にプロジェクトを開ける Xcode の条件が一致しなくなる。

## 設計方針

- Apple の手順に従い、Xcode の Project navigator でプロジェクトを選択し、File inspector の Project Document にある Project Format を JSON に変更する
- 変換後も `.xcodeproj` のディレクトリは維持し、内部の `project.pbxproj` を `project.xcproj` へ置き換える
- `SoraQuickStart` / `SamplesApp` のターゲット、スキーム、ソース・リソースの参照、Swift Package 依存関係、ビルド設定、デプロイメントターゲット、Samples のファイルシステム同期グループを維持する
- 変換作業は Xcode 27.2 以降で行い、変換後の利用条件（README のシステム条件）を、`.xcproj` と互換のある Xcode 27 以降へ更新する。README の macOS の動作要件は Xcode 27.2 の動作要件である macOS 26.6 以降に、SwiftPM の同梱元の Xcode 表記も 27.2 に更新する
- 両リポジトリの `build` job の `runs-on` を `xcode-27` に変更し、`XCODE` を `/Applications/Xcode_27.2.app`、`XCODE_SDK` を `iphoneos27.2` へ更新する
- アプリのソースコードや Sora iOS SDK の API 利用方法は変更しない

## 変更対象

- sora-ios-sdk-quickstart
  - `SoraQuickStart.xcodeproj/project.pbxproj` (削除)
  - `SoraQuickStart.xcodeproj/project.xcproj` (追加)
  - `.github/workflows/build.yml`
  - `README.md`
  - `CHANGES.md`
- sora-ios-sdk-samples
  - `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` (削除)
  - `SamplesApp/SamplesApp.xcodeproj/project.xcproj` (追加)
  - `.github/workflows/build.yml`
  - `README.md`
  - `CHANGES.md`

## 完了条件

- `sora-ios-sdk-quickstart/SoraQuickStart.xcodeproj/project.pbxproj` が削除され、同じプロジェクト内に `project.xcproj` が追加されていること
- `sora-ios-sdk-samples/SamplesApp/SamplesApp.xcodeproj/project.pbxproj` が削除され、同じプロジェクト内に `project.xcproj` が追加されていること
- Xcode 27 以降で両プロジェクトを開けること。最低要件の Xcode 27.0 と変換に使う Xcode 27.2 の両方で確認する
- 両プロジェクトで既存の `SoraQuickStart` / `SamplesApp` スキームを利用した Release ビルドが Xcode 27.2 で成功すること
- Swift Package 依存関係、ターゲット、デプロイメントターゲット、Swift version、ファイル参照、Samples のファイルシステム同期グループが変換前と同じ意味を保っていること
- 両リポジトリの GitHub Actions の `build` job が、`runs-on: xcode-27`、`XCODE: /Applications/Xcode_27.2.app`、`XCODE_SDK: iphoneos27.2` で成功すること
- 両リポジトリの README に、Xcode 27 以降の利用条件（変換と CI は Xcode 27.2）、macOS 26.6 以降の動作要件、SwiftPM の同梱元の Xcode 27.2 の表記が反映され、`CHANGES.md` にプロジェクト形式の変更と Xcode 27.2 以降への移行が記載されていること

## 解決方法

- `sora-ios-sdk-quickstart/SoraQuickStart.xcodeproj` を Xcode 27.2 以降で開き、Project Format を JSON に変更して `project.xcproj` を生成する
- `sora-ios-sdk-samples/SamplesApp/SamplesApp.xcodeproj` も同じ手順で JSON 形式へ変更し、ファイルシステム同期グループと Swift Package 依存関係が維持されていることを確認する
- 変換前後のプロジェクト設定を比較し、ターゲット、スキーム、ビルド設定、パッケージ依存関係、ファイル参照に意図しない変更がないことを確認する
- Xcode 27.0 と 27.2 で両プロジェクトを開き、27.2 で Release ビルドが成功することを確認する
- 両リポジトリの `.github/workflows/build.yml` の `build` job の `runs-on` を `xcode-27` に、`XCODE` を `/Applications/Xcode_27.2.app` に、`XCODE_SDK` を `iphoneos27.2` に更新する
- 両リポジトリの `README.md` のシステム条件を、`macOS 26.6 以降 (Xcode 27.2 の動作要件)`、`Xcode 27 以降`、`SwiftPM 6.3 以降 (Xcode 27.2 に同梱)` に更新する。Xcode 27.2 で変換したことを前提に、Xcode 27 以降で開けることを明記する
- 両リポジトリの `CHANGES.md` に、プロジェクト形式の変更と Xcode 27.2 以降への移行を記載する
- 各リポジトリで Xcode 27.2 / `iphoneos27.2` を使って `xcodebuild` による Release ビルドと `make fmt-lint` を実行する

## 参考

- [Updating your Xcode project configuration file format](https://developer.apple.com/documentation/xcode/updating-your-xcode-project-configuration-file-format)
- [Xcode 27.2 Release Notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27_2-release-notes)
- [actions/runner-images の xcode-27-arm64-Readme.md](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)
- [Xcode 27 is now generally available](https://github.com/actions/runner-images/issues/15397)
