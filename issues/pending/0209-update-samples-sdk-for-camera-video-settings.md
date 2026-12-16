# samples の Sora iOS SDK 依存を 0142 を含むリリースに上げる

- Created: 2026-12-17
- Completed: {YYYY-MM-DD}
- Branch: feature/update-samples-sdk-for-camera-video-settings
- Polished: {YYYY-MM-DD}
- Deps-Closed: 0142

## 目的

0207 で VideoChat サンプルにカメラの解像度・映像出力サイズ・フィットモードの設定 UI を追加するため、0142 で追加した `CameraSettings.width` / `CameraSettings.height` / `CameraSettings.fitMode` を利用できるようにする。samples の Sora iOS SDK 依存を 0142 を含むリリースに上げる。

## 前提

- 変更するのは sora-ios-sdk-samples リポジトリで、sora-ios-sdk 本体のコードは変更しない。`Branch:` は sora-ios-sdk-samples に切るブランチ名である

## 現状

- `sora-ios-sdk-samples` の `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` は `https://github.com/shiguredo/sora-ios-sdk` を remote package として参照し、`exactVersion` で Sora iOS SDK を固定している。2026-12-17 時点で master は 2026.4.0、feature/2026.5 と feature/2027.1 ブランチは 2026.5.1 に固定しており、いずれも 0142 を含まない。
- `sora-ios-sdk-samples` の `README.md` にも利用している Sora iOS SDK のバージョンが記載されている。
- 0142 は 2026-12-08 に closed になり develop に取り込まれているが、0142 を含む Sora iOS SDK の正式リリースは 2026-12-17 時点でまだ出ていない (最新の安定版リリースは 2026.5.1)。0142 を含むタグは 2027.1.0-canary.0 (2026-12-08) があるが、正式リリースではない。
- master と feature/2026.5 と feature/2027.1 は分岐している。feature/2026.5 は CallKit サンプル追加と 2026.5.1 への更新を含むが master にはマージされていない。feature/2027.1 は CallKit サンプル追加を含まず、ScreenCast サンプルの切断修正と 2026.5.1 への更新を含む。

## 設計方針

- 0142 を含む Sora iOS SDK の正式リリースが公開された後に着手する。canary リリース (2027.1.0-canary.0) は使わず、正式リリースを待つ。
- `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` の `exactVersion` を 0142 を含むリリースに上げ、`README.md` の Sora iOS SDK のバージョン表記とリンク先も合わせる。
- 0142 を含むリリースは 2027.1 系になるため、2026-12-17 時点では samples の `feature/2027.1` ブランチを対象にする。着手時点の samples の開発ブランチに合わせる。
- 0160 (samples の Xcode プロジェクト設定ファイル形式の `.xcproj` への移行) が先行した場合は、`SamplesApp/SamplesApp.xcodeproj/project.pbxproj` ではなく `project.xcproj` を変更する。Xcode と SDK の条件は 0160 の値 (Xcode 27.2 / iphoneos27.2) を維持し、ビルドと `make fmt-lint` の確認もその条件で行う。
- `sora-ios-sdk-samples/CHANGES.md` の `## develop` に `[UPDATE]` として Sora iOS SDK のバージョンアップを記載する。
- 0207 のカメラ設定 UI の追加は本 issue の変更対象に含めない。

## テスト方針

- `sora-ios-sdk-samples/.github/workflows/build.yml` と同じ条件 (2026-12-17 時点は Xcode 26.6 / iphoneos26.5 / arm64 / Release) で SamplesApp が build できることを確認する。0160 が先行した場合は Xcode 27.2 / iphoneos27.2 / arm64 / Release になる。
- CI と同じ手順の `make fmt-lint TARGET_PATH=SamplesApp` が通ることを確認する。

## 完了条件

- samples の Sora iOS SDK 依存と README のバージョン表記 (リンク先を含む) が 0142 を含む正式リリースになっていること。
- SamplesApp が着手時点の `sora-ios-sdk-samples/.github/workflows/build.yml` と同じ条件 (2026-12-17 時点は Xcode 26.6 / iphoneos26.5 / arm64 / Release、0160 が先行した場合は Xcode 27.2 / iphoneos27.2 / arm64 / Release) で build できること。
- `sora-ios-sdk-samples/CHANGES.md` に `[UPDATE]` としてバージョンアップが記載されていること。

## 変更対象ファイル

- `sora-ios-sdk-samples/SamplesApp/SamplesApp.xcodeproj/project.pbxproj` (0160 が先行した場合は `project.xcproj`)
- `sora-ios-sdk-samples/README.md`
- `sora-ios-sdk-samples/CHANGES.md`

## pending にした理由

2026-12-17 時点で、0142 を含む Sora iOS SDK の正式リリースが公開されていないため。Sora iOS SDK の最新の正式リリースは 2026.5.1 (2026-11-06) で 0142 を含まず、0142 を含む `2027.1.0-canary.0` (2026-12-08) は canary であり、GitHub Release も作られていない。`issues/closed/0142-add-camera-video-fit.md` は 2026-12-08 に closed になり develop に取り込まれている (コミット `aae8cbd`)。本 issue の設計方針は「0142 を含む Sora iOS SDK の正式リリースが公開された後に着手する」ため、正式リリースの公開待ちとして pending にする。

正式リリースが公開され次第 reopened にし、`sora-ios-sdk-samples` の `feature/2027.1` ブランチで `project.pbxproj` (0160 が先行した場合は `project.xcproj`) の `exactVersion` と `README.md` のバージョン表記を新しい正式リリースに上げ、`CHANGES.md` の `## develop` に `[UPDATE]` を記載する。
