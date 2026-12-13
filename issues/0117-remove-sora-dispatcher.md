# SoraDispatcher を削除する

- Created: 2026-08-27
- Completed:
- Branch: feature/remove-sora-dispatcher
- Polished: 2026-12-13
- Deps-Open: 0116
- Deps-Closed: 0103, 0107

## 目的

非推奨期間を完了した `SoraDispatcher` を、非推奨化 release の次の major version で削除し、libwebrtc の内部 queue identity を SDK の公開 API から除去する。

## 前提

用語を次のとおり定める。

- 非推奨化 release (D): `0116` の非推奨化と移行案内を含む release
- 削除 release (R): 本 issue の削除を含める release

release とは `CHANGES.md` に `## <version>` 節がある version とし、canary の tag は含めない。D は `git tag --list` のうち、`CHANGES.md` のその version の節に `SoraDispatcher` の非推奨化のエントリがある tag とする。

- D の tag が存在し、次の 4 点を `git show <D>:<path>` で確認できること。
  - `Sora/SoraDispatcher.swift` の `SoraDispatcher` と `async(on:block:)` の deprecation annotation に、次期 major version での削除予定と用途別の移行先が書かれている
  - `TestConsumers/Swift6Consumer/Sources/ConsumerLegacy/DeprecatedAPI.swift` に `SoraDispatcher` の参照がある
  - `.github/workflows/consumer-test.yml` の `Check Deprecation Warning` が検査する symbol 一覧に `SoraDispatcher` 系の symbol がある
  - `CHANGES.md` の D の節に、非推奨化と移行案内のエントリがある
- R が次期 major version であること。R は D の後に公開される release とし、`0116` の deprecation message が「次期 major version で削除する予定」と書いているため、D の tag の year より大きい year の release とする。時雨堂の version は `YYYY.RELEASE.FIX` であり、同じ year でも `RELEASE` が増えるため、year の大小で判定できるのはこの場合である。
- `0107` が完了し、consumer package と公開 API baseline が提供されていること。
- `0103` が完了し、production code が目的別 owner / command へ移行済みであること。
- 磨き上げ済みの本 issue と、本 issue が更新する `issues/0070-change-migrate-to-webrtc-c-xcframework.md` が develop にコミットされていること。

上記を満たしていない場合は、本 issue に着手しない。`0116` の完了待ちは `Deps-Open:` で表し、`issues/pending/` には移さない。

## 現状

`SoraDispatcher` は `RTCDispatcherQueueType.typeCaptureSession` と `.typeAudioSession` を公開 abstraction として露出する。

この API が残る限り、WebRTC C API や新しい camera / audio owner へ移行した後も、既存の queue identity と generic closure 配送を維持する必要がある。

2026-12-13 時点では `0116` が open で `Completed:` が空であり、`Sora/SoraDispatcher.swift` に deprecation annotation は無い。`TestConsumers/Swift6Consumer/Sources/ConsumerLegacy/DeprecatedAPI.swift` と `.github/workflows/consumer-test.yml` の symbol 一覧にも `SoraDispatcher` は無い。本 issue が削除する consumer package と CI の参照は、`0116` の完了によって追加される。

## 設計方針

- `Sora/SoraDispatcher.swift` と公開 `SoraDispatcher` 型を削除する。`Package.swift` は `path: "Sora"` で file を列挙していないため変更しない。
- production code、test、consumer package、documentation から参照を削除する。具体的な file は「変更対象」に列挙する。
- generic な代替 dispatch API を追加しない。
- WebRTC / camera / audio object は目的別 owner / adapter の外へ返さない。
- `0070` が先に `RTCDispatcher` を撤去している場合は、その時点の code に `SoraDispatcher` が残っていないことを確認し、残っている場合は削除する。`0070` の thread model へ接続する互換 wrapper や別名は追加しない。`0070` が未完了の場合は `CameraVideoCapturer.swift` の `CameraQueueExecutor` が `RTCDispatcher.dispatchAsync(on: .typeCaptureSession)` を使い続けるが、この置き換えは `0070` の責務であり本 issue では変更しない。
- API baseline を次期 major version の意図した破壊的変更として更新する。`CODEBASE.md` の手順どおり、削除と同じ変更で再生成する。
- 移行案内の正本は `CHANGES.md` の `## develop` の `[CHANGE]` エントリに置く。用途別の移行先 (camera は `CameraVideoCapturer` の `start` / `stop` / `restart` / `change` / `flip` と `MediaChannel.setVideoHardMute(_:)`、音声セッションは `Sora.configureAudioSession(block:)` と `Sora.setAudioMode(_:options:)`) を書き、代替の無い queue 上での任意処理には SDK が代替 API を提供しないことを明記する。`skills/sora-ios-sdk/SKILL.md` の「非推奨 API」表からは `SoraDispatcher` の行を削除する。issue 番号は書かない。

## スコープ外

- camera owner の実装は `0103` で完了済みであり、本 issue では扱わない。
- WebRTC C API への移行と `CameraQueueExecutor` の `RTCDispatcher` 依存の置き換えは `0070` で扱う。
- raw WebRTC 型を公開 API からすべて削除する作業は本 issue に含めない。
- 利用者指定の汎用 executor API は追加しない。
- 本リポジトリに sample は無いため、sample の更新は本 issue に含めない (`sora-ios-sdk-samples` は別リポジトリが管理する)。外部の移行ドキュメント (`<https://sora-ios-sdk.shiguredo.jp/>`) の更新も別リポジトリの作業とし、本 issue では扱わない。

## 変更対象

- `Sora/SoraDispatcher.swift`: file ごと削除する。
- `TestConsumers/Swift6Consumer/Sources/ConsumerLegacy/DeprecatedAPI.swift`: `0116` が追加した `SoraDispatcher` の参照 (宣言または関数) を削除する。同じ関数に `Utilities.Stopwatch` など他の非推奨 API の参照がある場合は、その参照は残す。
- `.github/workflows/consumer-test.yml`: `Check Deprecation Warning` の symbol 一覧から `0116` が追加した `SoraDispatcher` 系の symbol を削除する。一覧に残すと `'SoraDispatcher' is deprecated` が build log に出ずに step が失敗する。
- `TestConsumers/Swift6Consumer/README.md`: 「公開 closure の列挙手順」の表の `SoraDispatcher.async(on:block:)` / `Utilities.Stopwatch(handler:)` の行から `SoraDispatcher.async(on:block:)` の記述だけを削除し、`Utilities.Stopwatch(handler:)` の記述は残す。
- `skills/sora-ios-sdk/SKILL.md`: 「非推奨 API」表から `0116` が追加した `SoraDispatcher` の行を削除する。
- `TestConsumers/Swift6Consumer/ApiBaseline/`: 削除と同じ変更で baseline を再生成する (file 名は着手時点の `XCODE_SDK` から導出される)。
- `CHANGES.md`: `## develop` の種別順の主リストに `[CHANGE]` を追加する。
- `issues/0070-change-migrate-to-webrtc-c-xcframework.md`: 行数表から `SoraDispatcher.swift` の行を削除し、`import WebRTC` を含む file 数、`Sora/*.swift` 計、`Sora/` 配下計、計測日の注記を着手時の再計測値に更新する。`SoraDispatcher.swift` の削除予定と `0116` / `0117` の状態を書いた記述も、削除後の状態に更新する。

## テスト方針

モックやスタブは使用しない。検証は `CODEBASE.md` の Xcode 26.6 / `iphoneos26.5` の環境で行う。版数は着手時点の `Makefile` の `API_XCODE` / `XCODE_SDK` と baseline の file 名に読み替える。

- `make build` で Sora scheme を clean build し、`SoraDispatcher` の残存参照が無いことを確認する。
- `SoraTests` を実行し失敗 0 件であることを確認する。E2E は環境変数が無い場合 skip される。
- 実カメラを使う既存機能 (hard mute、unmute、start、stop、restart、flip) が `CameraQueueExecutor` と camera owner 経由で動作することを確認する。CI の E2E は iOS Simulator で実行するため実カメラを利用できず、この確認は実機で手動で行い、「解決方法」に結果を記録する。
- audio queue を使用する production code が無いことを確認する。音声セッション設定が `Sora.configureAudioSession(block:)` と `Sora.setAudioMode(_:options:)` で従来どおり動作することを確認する。`SoraDispatcher` の audio queue を利用する owner / adapter は作らない。
- `git grep -n --untracked SoraDispatcher -- . ':!issues' ':!CHANGES.md'` が 0 件であることを確認する (`issues/` は履歴、`CHANGES.md` は削除の告知に `SoraDispatcher` を含むため除外する)。
- baseline を再生成する前に `make api-check` を実行し、`build/consumer/api-check.log` に `SoraDispatcher` の削除だけが `API breakage` として出ることを確認する。`make api-check` は出力が空でなければ失敗する実装 (`Makefile`) なので、この失敗は想定どおりであり、終了コードではなく log の内容で判定する。
- `make api-baseline` で baseline を再生成し、再生成前の baseline (`git show HEAD:TestConsumers/Swift6Consumer/ApiBaseline/<SDK>.json`) と新しい baseline を `Makefile` の `API_BASELINE_DIFF` と同じ集計で比較し、Removed が `SoraDispatcher` に由来する宣言だけ、Added 0 件であることを確認する。この比較は baseline の再生成を commit する前に実行する (`git show HEAD:` は commit 済みの baseline を返すため、commit 後では差分が 0 件になる)。
- 再生成した baseline の差分を読み、`SoraDispatcher` の削除以外の差分 (型の変更、準拠の削除、`printedName` / `declKind` の変化、他の symbol の消滅) が無いことを確認する。
- `make api-check-fresh` が成功することを確認する。
- consumer package を clean build して CI と同じ 4 scheme (ConsumerCore / ConsumerUI / ConsumerLegacy / ConsumerSwift5) の log を取り、`ConsumerLegacy` の log に `'SoraDispatcher' is deprecated` が出ず、`Check Deprecation Warning` が検査する他の symbol の warning はすべて出ていることを確認する。incremental build では warning が出ないため `build/consumer` を削除してから実行する。
- `make consumer-check-negative` を実行し成功することを確認する。
- `make fmt-lint` と `make lint` が成功することを確認する。`make lint` は `swiftlint --fix .` で file を書き換えるため、実行後の `git diff` に意図しない整形が混入していないことを確認する。
- `0070` の webrtc_c 移行が完了している場合は、移行後の code に generic な dispatch API が再導入されていないことを確認する。

## 完了条件

- `SoraDispatcher` の型と実装ファイルが削除されていること。
- `git grep -n --untracked SoraDispatcher -- . ':!issues' ':!CHANGES.md'` が 0 件であること。
- consumer package の `DeprecatedAPI.swift` の参照、`consumer-test.yml` の symbol 一覧、consumer package の README の記述、`skills/sora-ios-sdk/SKILL.md` の「非推奨 API」表に `SoraDispatcher` が残っていないこと。
- generic な代替 dispatch API を追加していないこと。
- camera 機能が `CameraQueueExecutor` と camera owner で動作し、audio queue を使用する production code が無いこと。
- 実カメラを使う手動確認の結果が「解決方法」に記録されていること。
- `0070` の webrtc_c 移行が完了している場合は、その thread model と重複する abstraction が無いこと。
- `CHANGES.md` の `## develop` の種別順の主リストに `[CHANGE]` が追加され、削除することと用途別の移行先 (camera / 音声セッション) と代替 API を追加しないことが書かれていること。
- API baseline が `SoraDispatcher` の削除だけを意図した差分で更新され、`make api-check-fresh` が成功すること。
- `issues/0070-change-migrate-to-webrtc-c-xcframework.md` の行数表と合計と計測日の注記が着手時の再計測値になっていること。
- `make build`、`SoraTests`、consumer package の 4 scheme の build、`make consumer-check-negative`、`make fmt-lint`、`make lint` が成功すること。
- 既存テストがすべて成功すること。

## 解決方法
