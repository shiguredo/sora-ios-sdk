# samples の Sora iOS SDK 依存を 0142 を含むリリースに上げる

- Created: 2026-12-17
- Completed: {YYYY-MM-DD}
- Branch: feature/update-samples-sdk-for-camera-video-settings
- Polished: {YYYY-MM-DD}
- Deps-Closed: 0142

## 目的

0207 で VideoChat サンプルにカメラの解像度・映像出力サイズ・フィットモードの設定 UI を追加するため、0142 で追加した `CameraSettings.width` / `CameraSettings.height` / `CameraSettings.fitMode` を利用できるようにする。samples の Sora iOS SDK 依存を 0142 を含むリリースに上げる。

## 現状

- `sora-ios-sdk-samples` の `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` は `https://github.com/shiguredo/sora-ios-sdk` を remote package として参照し、`exactVersion` で Sora iOS SDK を固定している。2026-12-17 時点で master は 2026.4.0、feature/2026.5 ブランチは 2026.5.1 に固定しており、いずれも 0142 を含まない。
- `sora-ios-sdk-samples` の `README.md` にも利用している Sora iOS SDK のバージョンが記載されている。
- 0142 は 2026-12-08 に closed になり develop に取り込まれているが、0142 を含む Sora iOS SDK の正式リリースは 2026-12-17 時点でまだ出ていない (最新の安定版リリースは 2026.5.1)。
- master と feature/2026.5 ブランチは分岐しており、feature/2026.5 は CallKit サンプル追加と 2026.5.1 への更新を含むが master にはマージされていない。

## 設計方針

- 0142 を含む Sora iOS SDK の正式リリースが公開された後に着手する。
- `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` の `exactVersion` を 0142 を含むリリースに上げ、`README.md` の Sora iOS SDK のバージョン表記も合わせる。
- 着手時点の samples の開発ブランチに合わせる。
- `sora-ios-sdk-samples/CHANGES.md` の `## develop` に `[UPDATE]` として Sora iOS SDK のバージョンアップを記載する。
- 0207 のカメラ設定 UI の追加は本 issue の変更対象に含めない。

## テスト方針

- `sora-ios-sdk-samples/.github/workflows/build.yml` と同じ条件 (Xcode 26.6 / iphoneos26.5 / arm64 / Release) で SamplesApp が build できることを確認する。
- CI と同じ手順の `make fmt-lint TARGET_PATH=SamplesApp` が通ることを確認する。

## 完了条件

- samples の Sora iOS SDK 依存と README のバージョン表記が 0142 を含むリリースになっていること。
- SamplesApp が Xcode 26.6 / iphoneos26.5 で build できること。
- `sora-ios-sdk-samples/CHANGES.md` に `[UPDATE]` としてバージョンアップが記載されていること。

## 変更対象ファイル

- `sora-ios-sdk-samples/SamplesApp/SamplesApp.xcodeproj/project.pbxproj`
- `sora-ios-sdk-samples/README.md`
- `sora-ios-sdk-samples/CHANGES.md`
