# Xcode 27 以降の toolchain に更新する

- Created: 2026-12-17
- Completed: {YYYY-MM-DD}
- Branch: feature/change-raise-minimum-xcode-to-27
- Polished: {YYYY-MM-DD}

## 目的

iOS 27 の ScreenCaptureKit のシンボルは Xcode 27 SDK にしかなく、`0192` の ScreenCaptureKit 対応と、その公開 API を含む API baseline の生成・検証には Xcode 27 以降の Xcode と iOS 27 SDK が必要である。開発環境と CI の Xcode / SDK の指定を Xcode 27 以降に揃える。

## 現状

- `Makefile` の `XCODE_SDK` は `iphoneos26.5`、`API_XCODE` は `26.6` で固定されている
- `.github/workflows/build.yml` の `env.XCODE` は `/Applications/Xcode_26.6.app`、`env.XCODE_SDK` は `iphoneos26.5`
- `.github/workflows/consumer-test.yml` の `swift6-consumer` の matrix は Xcode 26.6 / `iphoneos26.5`
- `.github/workflows/deploy-apidoc.yml` の `env.XCODE` は `/Applications/Xcode_26.6.app`
- `.github/workflows/e2e-test.yml` の `env.XCODE_SDK` は `iphoneos26.5`
- `README.md` のシステム条件と `skills/sora-ios-sdk/SKILL.md` の動作条件は Xcode 26.6
- `TestConsumers/Swift6Consumer/README.md` の Xcode と SDK の記述は Xcode 26.6 / `iphoneos26.5`
- 公開 API baseline は `TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` と `iphoneos26.5.info.txt`
- GitHub Actions の `xcode-27` イメージには Xcode 27.0 / 27.1 / 27.2 と iOS 27.2 SDK が入っており、`macos-26` イメージには Xcode 27.2 が入っていない (`0160` の調査結果)

## 設計方針

- `CODEBASE.md` の「Xcode を更新するとき」の手順に従い、Xcode 27 以降の Xcode と対応する iOS 27 SDK に揃える
- CI の runner は `xcode-27` に変更し、`XCODE` と `XCODE_SDK` は実際に利用する Xcode 27 の版と対応 SDK に合わせる
- `Makefile` の `XCODE_SDK` / `API_XCODE`、`README.md`、`skills/sora-ios-sdk/SKILL.md`、`TestConsumers/Swift6Consumer/README.md`、各 workflow の記述を揃える
- 公開 API baseline は新しい SDK のファイル名 (`iphoneos27.*.json` / `.info.txt`) で再生成し、古い `iphoneos26.5.*` は削除する
- `0192` は本 issue の完了後に着手する。本 issue では ScreenCaptureKit のコードは追加しない

## 変更対象

- `Makefile`、`.github/workflows/build.yml`、`.github/workflows/consumer-test.yml`、`.github/workflows/deploy-apidoc.yml`、`.github/workflows/e2e-test.yml`
- `README.md`、`skills/sora-ios-sdk/SKILL.md`、`TestConsumers/Swift6Consumer/README.md`
- `TestConsumers/Swift6Consumer/ApiBaseline/` の baseline と生成情報
- `CHANGES.md`

## 完了条件

- `Makefile` と各 workflow の Xcode / SDK の指定が Xcode 27 以降と対応する iOS 27 SDK に揃っていること
- Xcode 27 環境で `make build`、`make consumer-build SCHEME=ConsumerCore` / `ConsumerUI` / `ConsumerLegacy` / `ConsumerSwift5`、`make consumer-check-negative`、`make api-check-fresh` が成功すること
- 公開 API baseline が新しい SDK のファイル名で再生成され、古い `iphoneos26.5.*` が残っていないこと
- `README.md`、`skills/sora-ios-sdk/SKILL.md`、`TestConsumers/Swift6Consumer/README.md` の Xcode と SDK の記述が更新されていること
- `CHANGES.md` の `## develop` に `[CHANGE]` として追記されていること
- feature branch の CI の `Build` / `Consumer Test` / `E2E Test` が成功すること

## 関連 issue

- `0192`: iOS 27 以降の ScreenCaptureKit 対応。本 issue の完了を前提にする。
- `0169`: 対応する最低 Xcode を 26.6 に上げた。本 issue はその次の版への更新になる。
- `0160`: quickstart / samples のプロジェクト設定ファイル形式を Xcode 27.2 向けに更新する issue。本リポジトリの toolchain 更新とは別に扱う。
