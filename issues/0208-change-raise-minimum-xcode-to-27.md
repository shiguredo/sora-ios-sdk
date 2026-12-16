# Xcode 27 以降の toolchain に更新する

- Created: 2026-12-17
- Completed: {YYYY-MM-DD}
- Branch: feature/change-raise-minimum-xcode-to-27
- Polished: 2026-12-17

## 目的

iOS 27 の ScreenCaptureKit のシンボルは Xcode 27 SDK にしかなく、`0192` の ScreenCaptureKit 対応と、その公開 API を含む API baseline の生成・検証には Xcode 27 以降の Xcode と iOS 27 SDK が必要である。開発環境と CI の Xcode / SDK の指定を Xcode 27.2 / `iphoneos27.2` に揃える。

## 現状

- `Makefile` の `XCODE_SDK` は `iphoneos26.5`、`API_XCODE` は `26.6` で固定されており、`XCODE_SDK` と `API_XCODE` のコメントも `Xcode_26.6.app` / `iphoneos26.5` を前提にしている
- `.github/workflows/build.yml` は `runs-on: macos-26` で、`env.XCODE` は `/Applications/Xcode_26.6.app`、`env.XCODE_SDK` は `iphoneos26.5`
- `.github/workflows/consumer-test.yml` は `runs-on: macos-26` で、`swift6-consumer` の matrix は Xcode 26.6 / `iphoneos26.5`、job のコメントも公開 API baseline を生成した Xcode 26.6 を前提にしている
- `.github/workflows/deploy-apidoc.yml` は `runs-on: macos-26` で、`env.XCODE` は `/Applications/Xcode_26.6.app`
- `.github/workflows/e2e-test.yml` は `e2e` と `tsan` の両 job の `env.XCODE_SDK` が `iphoneos26.5` で、`e2e` の `-destination` 2 箇所と `tsan` の `DESTINATION` が `OS=26.5`、`tsan` の runtime 判定が `iOS-26-5`、エラーメッセージが `iOS 26.5` になっている。どちらも `runs-on` は self-hosted で、`env.XCODE` は未使用
- `README.md` のシステム条件は `Xcode 26.6 以降` で、SwiftPM の注記も Xcode 26.6 に同梱と書いている
- `skills/sora-ios-sdk/SKILL.md` の動作条件は `Xcode 26.6` で、Swift 6 の節の SwiftPM の注記も Xcode 26.6 以降に同梱と書いている
- `TestConsumers/Swift6Consumer/README.md` の Xcode と SDK の記述は Xcode 26.6 / `iphoneos26.5`
- `CODEBASE.md` も `XCODE=/Applications/Xcode_26.6.app XCODE_SDK=iphoneos26.5`、baseline の `iphoneos26.5.json` / `iphoneos26.5.info.txt`、Xcode 26.6 と `iphoneos26.5` が必要という記述を前提にしている
- 公開 API baseline は `TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` と `iphoneos26.5.info.txt`
- `actions/runner-images` の `xcode-27-arm64-Readme.md` では `xcode-27` イメージに Xcode 27.0 / 27.1 (既定) / 27.2 と iOS 27.0 / 27.1 / 27.2 SDK・Simulator runtime が入っている。`macos-26-arm64-Readme.md` の `macos-26` イメージには Xcode 27 系が入っていない

## 設計方針

- `CODEBASE.md` の「Xcode を更新するとき」の手順に従い、Xcode 27.2 と `iphoneos27.2` に揃える。CI と公開 API baseline の再現性のため、Xcode と SDK の版は Xcode 27.2 / `iphoneos27.2` に固定する
- GitHub ホストの runner を使う workflow (`build.yml` / `consumer-test.yml` / `deploy-apidoc.yml`) は `runs-on` を `xcode-27` に変更し、`XCODE` を `/Applications/Xcode_27.2.app`、`XCODE_SDK` を `iphoneos27.2` に更新する。`consumer-test.yml` の matrix と、公開 API baseline を生成した Xcode 26.6 を前提にしたコメントも Xcode 27.2 / `iphoneos27.2` に揃える
- `e2e-test.yml` は self-hosted runner のままとし、self-hosted ランナーに Xcode 27.2 と iOS 27.2 Simulator runtime を導入し、既定 Xcode を Xcode 27.2 にしておく (ランナーの更新はリポジトリ外の作業として行う)。`e2e` と `tsan` の両 job の `XCODE_SDK` を `iphoneos27.2` に、`-destination` / `DESTINATION` の `OS=26.5` を `OS=27.2` に、`tsan` の runtime 判定 `iOS-26-5` とエラーメッセージの `iOS 26.5` を `iOS-27-2` / `iOS 27.2` に更新する。未使用の `env.XCODE` は更新しない
- `Makefile` の `XCODE_SDK` を `iphoneos27.2`、`API_XCODE` を `27.2` に更新し、Xcode 26.6 / `iphoneos26.5` を前提にしたコメントも合わせる
- `README.md` はシステム条件を `Xcode 27 以降`、SwiftPM の注記を Xcode 27.2 に同梱と更新する。`skills/sora-ios-sdk/SKILL.md` は動作条件を `Xcode 27`、Swift 6 の節の SwiftPM の注記を Xcode 27.2 以降に同梱と更新する。`TestConsumers/Swift6Consumer/README.md` は Xcode 27.2 と `iphoneos27.2` が必要という記述に更新する。`CODEBASE.md` の Xcode / SDK と baseline の file 名の記述も Xcode 27.2 / `iphoneos27.2` に揃え、「Xcode を更新するとき」の手順 1 に `CODEBASE.md` 自身の版の記述と、`e2e-test.yml` の `e2e` / `tsan` 両 job の `XCODE_SDK`・Simulator の OS 指定・`tsan` の runtime 判定も含める
- 公開 API baseline は `iphoneos27.2.json` / `iphoneos27.2.info.txt` を Xcode 27.2 / `iphoneos27.2` で再生成し、古い `iphoneos26.5.json` / `iphoneos26.5.info.txt` は削除する
- `CHANGES.md` の `## develop` の main の `[CHANGE]` に、Xcode 27 以降への最低要件変更を担当者行付きで追記する
- `0192` は本 issue の完了後に着手する。本 issue では ScreenCaptureKit のコードは追加しない

## 変更対象

- `Makefile`、`.github/workflows/build.yml`、`.github/workflows/consumer-test.yml`、`.github/workflows/deploy-apidoc.yml`、`.github/workflows/e2e-test.yml`
- `README.md`、`skills/sora-ios-sdk/SKILL.md`、`TestConsumers/Swift6Consumer/README.md`、`CODEBASE.md`
- `TestConsumers/Swift6Consumer/ApiBaseline/` の baseline と生成情報 (`iphoneos27.2.json` / `iphoneos27.2.info.txt` を追加し、`iphoneos26.5.json` / `iphoneos26.5.info.txt` を削除)
- `CHANGES.md`

## 完了条件

- `Makefile` と各 workflow の Xcode / SDK の指定、およびそれらに付随するコメント・エラーメッセージが Xcode 27.2 / `iphoneos27.2` に揃っていること。GitHub ホストの workflow は `runs-on: xcode-27` で `XCODE=/Applications/Xcode_27.2.app` を使い、`e2e-test.yml` は self-hosted ランナーの既定 Xcode 27.2 と iOS 27.2 Simulator runtime を使うこと
- Xcode 27.2 と `iphoneos27.2` を選択した環境で、`make build`、`make consumer-build SCHEME=ConsumerCore` / `ConsumerUI` / `ConsumerLegacy` / `ConsumerSwift5`、`make consumer-check-negative`、`make api-check-fresh` が成功すること
- 公開 API baseline が `iphoneos27.2.json` / `iphoneos27.2.info.txt` として再生成され、古い `iphoneos26.5.*` が残っていないこと
- `README.md`、`skills/sora-ios-sdk/SKILL.md`、`TestConsumers/Swift6Consumer/README.md`、`CODEBASE.md` の Xcode / SDK / SwiftPM / baseline の記述が設計方針のとおりに更新されていること。`README.md` は `Xcode 27 以降`、`skills/sora-ios-sdk/SKILL.md` は `Xcode 27`、`TestConsumers/Swift6Consumer/README.md` と `CODEBASE.md` は Xcode 27.2 / `iphoneos27.2` に揃っており、これらの対象ファイルに `Xcode 26.6` / `iphoneos26.5` が残っていないこと
- `CHANGES.md` の `## develop` の main の `[CHANGE]` に Xcode 27 以降への最低要件変更が担当者行付きで追記されていること
- feature branch の CI の `Build` / `Consumer Test` / `E2E Test` が成功すること。`Consumer Test` は Xcode 27.2 / `iphoneos27.2` の 1 leg で `Check Public API Baseline` が実行され、`E2E Test` は self-hosted ランナーの Xcode 27.2 / iOS 27.2 Simulator runtime で `e2e` と `tsan` の両 job が成功すること
- develop マージ後に `deploy-apidoc` を `workflow_dispatch` (ref: develop) で実行し、Xcode 27.2 で jazzy が成功すること

## 関連 issue

- `0192`: iOS 27 以降の ScreenCaptureKit 対応。本 issue の完了を前提にする。
- `0169`: 対応する最低 Xcode を 26.6 に上げた。本 issue はその次の版への更新になる。
- `0160`: quickstart / samples のプロジェクト設定ファイル形式を Xcode 27.2 向けに更新する issue。本リポジトリの toolchain 更新とは別に扱う。
