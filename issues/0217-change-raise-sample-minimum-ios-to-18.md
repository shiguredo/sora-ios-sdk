# sora-ios-sdk-quickstart と sora-ios-sdk-samples の最低 iOS を 18 に上げる

- Created: 2026-12-25
- Completed: {YYYY-MM-DD}
- Branch: feature/change-raise-sample-minimum-ios-to-18
- Polished: {YYYY-MM-DD}
- Deps-Open: 0216

## 目的

0216 で Sora iOS SDK の最低対応 OS が iOS 18 になる。Sora iOS SDK の利用例である sora-ios-sdk-quickstart と sora-ios-sdk-samples の deployment target、README のシステム条件、変更履歴を iOS 18.0 にそろえ、SDK の要件とサンプルの表示が食い違わないようにする。

## 前提

- 0216 の完了後に着手する
- 変更するのは sora-ios-sdk-quickstart と sora-ios-sdk-samples の 2 リポジトリで、sora-ios-sdk 本体のコードは変更しない。`Branch:` は両リポジトリに切るブランチ名である
- 0160 (Xcode プロジェクト設定ファイルの `.xcproj` への移行) が先行した場合は `project.pbxproj` ではなく `project.xcproj` を変更する。本 issue が先行する場合は、0160 の変換後も deployment target が 18.0 のままであることを確認する
- 0209 (samples の Sora iOS SDK 依存の更新) と samples の project file と README が重なる。先行・並行する場合は差分を取り込む

## 現状

- `sora-ios-sdk-quickstart` の `SoraQuickStart.xcodeproj/project.pbxproj` はプロジェクト設定の `IPHONEOS_DEPLOYMENT_TARGET` が 14.1 で、README のシステム条件は iOS 14.1 以降
- `sora-ios-sdk-samples` の `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` は Debug / Release のプロジェクト設定と `SamplesApp` ターゲット設定の 4 か所が `IPHONEOS_DEPLOYMENT_TARGET = 15.0` で、README のシステム条件は iOS 15 以降
- `SamplesApp/SamplesApp/MainMenuView.swift` の `MainMenuView` は `navigationContainer` で `#available(iOS 16.0, *)` を分岐し、iOS 16 以上では `NavigationStack`、未満では `NavigationView` を使用している
- 両リポジトリの tracked な Swift source にある availability 分岐は上記の 1 か所だけである (quickstart は無し)
- 両リポジトリの `.github/workflows/build.yml` の `xcodebuild` は `IPHONEOS_DEPLOYMENT_TARGET` を上書きせず、プロジェクト設定に従う
- 両リポジトリの `Info.plist` に `MinimumOSVersion` / `LSMinimumSystemVersion` の記述はない
- 両リポジトリの `CHANGES.md` のリリース済み履歴には iOS 14 / 15 の記述があるが、変更対象ではない

## 設計方針

- `sora-ios-sdk-quickstart` の `SoraQuickStart.xcodeproj` のプロジェクト設定と `SoraQuickStart` ターゲットの `IPHONEOS_DEPLOYMENT_TARGET` をすべて 18.0 にそろえる。`README.md` のシステム条件を iOS 18.0 以降に、`CHANGES.md` の `## develop` に `[CHANGE]` を担当者行付きで追記する
- `sora-ios-sdk-samples` の `SamplesApp/SamplesApp.xcodeproj` の全 `IPHONEOS_DEPLOYMENT_TARGET` (4 か所) を 18.0 にそろえる。`README.md` のシステム条件を iOS 18.0 以降に、`CHANGES.md` の `## develop` に `[CHANGE]` を担当者行付きで追記する
- `SamplesApp/SamplesApp/MainMenuView.swift` の `MainMenuView.navigationContainer` から `#available(iOS 16.0, *)` と `NavigationView` の分岐を削除し、`NavigationStack` を常に使う。不要になる `navigationViewStyle` も削除する
- Xcode プロジェクトの形式 (0160) と Xcode / SDK の条件は本 issue では変更しない
- Sora iOS SDK の依存バージョン (0209) は本 issue では変更しない
- README のその他のシステム条件 (アーキテクチャ / macOS / Xcode / SwiftPM / Sora) は変更しない
- `CHANGES.md` のリリース済み履歴と `issues/` は変更しない
- 0160 によりプロジェクト形式が `.xcproj` になっている場合は `project.xcproj` の deployment target を変更する

## 変更対象

- `sora-ios-sdk-quickstart`
  - `SoraQuickStart.xcodeproj/project.pbxproj` (0160 により `.xcproj` へ移行済みなら `project.xcproj`)
  - `README.md`
  - `CHANGES.md`
- `sora-ios-sdk-samples`
  - `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` (0160 により `.xcproj` へ移行済みなら `project.xcproj`)
  - `SamplesApp/SamplesApp/MainMenuView.swift`
  - `README.md`
  - `CHANGES.md`

## テスト方針

モックやスタブは使用しない。実際の Xcode と SDK (着手時点の値。0160 完了後は Xcode 27.2 / `iphoneos27.2`) で確認する。

- 両リポジトリの `.github/workflows/build.yml` と同じ条件 (Release / arm64 / iOS device SDK) で `xcodebuild` が成功する
- `xcodebuild -showBuildSettings` または build log で、`SoraQuickStart` / `SamplesApp` の `IPHONEOS_DEPLOYMENT_TARGET` が `18.0` であることを確認する
- `sora-ios-sdk-quickstart` の `make fmt-lint`、`sora-ios-sdk-samples` の `make fmt-lint TARGET_PATH=SamplesApp` が成功する
- `SamplesApp` に `#available(iOS 16` や `NavigationView` の分岐が残っていない
- 両リポジトリの README に iOS 14 / 15 のシステム条件の記述が残っていない (`CHANGES.md` のリリース済み履歴は除く)
- 両リポジトリの CI の build job が成功する

## 完了条件

- quickstart の deployment target がすべて 18.0、README が iOS 18.0 以降、`CHANGES.md` に `[CHANGE]` が追記されていること
- samples の deployment target がすべて 18.0、README が iOS 18.0 以降、`CHANGES.md` に `[CHANGE]` が追記され、`MainMenuView` の iOS 16 availability 分岐が削除されていること
- テスト方針の build / `showBuildSettings` / fmt-lint / 残存記述検査 / CI がすべて成功すること
- 上記の 2 リポジトリ以外に変更がないこと

## 関連 issue

- `0216`: 対応する最低 iOS を 18 に上げる。本 issue はその追従
- `0160`: Xcode プロジェクト設定ファイル形式を `.xcproj` に更新する。同じ project file を変更する。先行した場合は `.xcproj` を変更する
- `0209`: samples の Sora iOS SDK 依存を 0142 を含むリリースに上げる。samples の project file と README が重なる
