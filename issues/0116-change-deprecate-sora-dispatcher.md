# SoraDispatcher を非推奨にする

- Created: 2026-08-27
- Completed:
- Branch: feature/change-deprecate-sora-dispatcher
- Polished: 2026-12-13
- Deps-Closed: 0103, 0107

## 目的

libwebrtc の内部 queue identity を公開する `SoraDispatcher` を非推奨にし、利用者が generic closure を WebRTC queue へ投入する API から目的別 SDK API へ移行できるようにする。目的別 API で置き換えられない queue 上での任意処理については、SDK が代替 API を新設せず、利用者側で処理を見直す必要があることを deprecation message で明示する。

本 issue は非推奨化を扱い、公開型の削除は `0117` へ分離する。SDK 内部利用の解消は `0103` で完了済みである。

## 現状

`Sora/SoraDispatcher.swift` は public enum として camera / audio queue を公開し、`RTCDispatcher.dispatchAsync` を呼ぶ `async(on:block:)` を提供する。

closure は非 `@Sendable` であり、利用者は任意の mutable reference を libwebrtc queue へ移送できる。また `SoraDispatcher` の case と `async(on:block:)` の配送挙動は、libwebrtc の内部実装である queue identity を SDK の公開契約として固定するため、SDK の将来の thread model の変更を妨げる。

production code で `SoraDispatcher` を参照している箇所は 0 件である。`Sora/CameraVideoCapturer.swift` は以前カメラ操作のために `SoraDispatcher.async(on: .camera)` を利用していたが、`0103` で internal な `CameraQueueExecutor` adapter へ移行済みである (`VideoMute.swift` / `MediaChannel.swift` は `CameraVideoCaptureCoordinator` を経由する)。

## 前提となる issue

- `0103` (完了): カメラ状態の所有者を単一化する。`CameraVideoCapturer.swift` から `SoraDispatcher` の参照を除去済み。
- `0107` (完了。完了日は 2026-09-24): consumer package と公開 API baseline を提供する。本 issue の legacy consumer package の compile 検証と API baseline 検証は `0107` が提供した package と baseline を使う。`0107` の `ConsumerLegacy` には `SoraDispatcher` の参照がまだ無く、`0107` はその追加を `0116` に委ねている。

audio queue を使用する production code が追加された場合は、その処理の owner / adapter も先に用意する。

## 設計方針

- camera 操作は `CameraQueueExecutor` と camera owner (`CameraStateOwner`) を経由する。audio queue を使用する production code は現状無く、追加する場合は目的別の internal owner / adapter を先に用意する。
- generic な public dispatch API を、新しい internal generic closure API としてそのまま複製しない。
- `SoraDispatcher` と `async(on:block:)` を deprecated にする。
- deprecation message では、次期 major version で削除する予定である旨と、移行先として、カメラは `CameraVideoCapturer` の `start` / `stop` / `restart` / `change` / `flip` と `MediaChannel.setVideoHardMute(_:)`、音声セッションの設定は `Sora.configureAudioSession(block:)` と `Sora.setAudioMode(_:options:)` を案内する。queue 上での任意処理を目的別 API で置き換えられない場合は、SDK が代替 API を提供しないことを明記する。
- 既存 method の closure 型へ直接 `@Sendable` を追加しない。既存利用者の capture を compile error にするためである。
- 非推奨期間中は legacy API の既存 queue 配送挙動を維持する。
- `0070` の WebRTC C API 移行で同じ dispatcher abstraction を二重に導入しない。`0070` の移行で `RTCDispatcher` が使えなくなると、既存 queue 配送の維持を前提とする本 issue の実装が成立しなくなるため、その移行より先に本 issue を完了させる。
- 変更対象は次のとおりである。
  - `Sora/SoraDispatcher.swift`: `SoraDispatcher` と `async(on:block:)` に `@available(*, deprecated, message:)` を付け、closure 型と配送処理は変更しない。
  - `TestConsumers/Swift6Consumer/Sources/ConsumerLegacy/DeprecatedAPI.swift`: `SoraDispatcher.async(on:block:)` に非 `@Sendable` な mutable reference を capture した closure を渡す compile scenario を追加する。
  - `.github/workflows/consumer-test.yml`: `Check Deprecation Warning` の symbol 一覧に `SoraDispatcher` と `async(on:block:)` を追加する (一覧は実際の build log に出た deprecation warning の symbol に合わせて確定する)。
  - `TestConsumers/Swift6Consumer/README.md`: 「公開 closure の列挙手順」の表の `SoraDispatcher.async(on:block:)` / `Utilities.Stopwatch(handler:)` の行を、`SoraDispatcher.async(on:block:)` は `Sources/ConsumerLegacy/DeprecatedAPI.swift`、`Utilities.Stopwatch(handler:)` は現行の記述 (対象外。非推奨化する作業が扱う) を残す形に分ける。
  - `skills/sora-ios-sdk/SKILL.md`: 「非推奨 API」表に `SoraDispatcher` の行を追加する (`0115` がこの行の追加を `0116` の責務としている)。代替には deprecation message と同じ目的別 API を書く。
  - `TestConsumers/Swift6Consumer/ApiBaseline/`: deprecation annotation の追加を同じ変更で再生成する (`make api-baseline` と `make api-check-fresh` を使う)。
  - `CHANGES.md`: `## develop` に非推奨化、次期 major version での削除予定、移行先を記載したエントリを追加する。

## スコープ外

- 公開 `SoraDispatcher` の削除は `0117` で扱う。
- camera owner の実装は `0103` で完了済みであり、本 issue では扱わない。
- AudioSession event は `0035` で扱う。
- WebRTC C API への移行は `0070` で扱う。

## テスト方針

モックやスタブは使用しない。

- 実カメラで hard mute、unmute、start、stop、restart が camera owner 経由で動作することを確認する。CI の E2E は iOS Simulator で実行するため実カメラを利用できず、この確認は実機で手動で行う (`CameraVideoCapturerTests` の実カメラを前提とするテストは、実カメラが無い環境では skip される)。
- production code に `SoraDispatcher` の参照が残っていないことを確認する。
- `0107` が提供した `TestConsumers/Swift6Consumer/` の `ConsumerLegacy` に `SoraDispatcher.async(on:block:)` へ非 `@Sendable` な mutable reference を capture した closure を渡す scenario を追加し、その scenario が deprecation warning だけで compile できることを確認する。
- `ConsumerLegacy` の build log に出る deprecation warning の本文に、次期 major version での削除予定と、カメラ / 音声の目的別 API への移行案内、代替が無い queue 上での任意処理についての説明が表示されることを確認する。
- 再生成した API baseline の差分を読み、deprecation annotation 以外の公開 API の変更 (型・準拠・`printedName` / `declKind` の変化、symbol の消滅) がないことを確認する。
- 追加する consumer scenario には、generic dispatch ではなく目的別 API を利用する理由 (queue identity を公開契約に固定しないこと、非 `@Sendable` closure を別 queue へ移送できる API を利用しないこと) を日本語コメントで明記する。

## 完了条件

- production code が `SoraDispatcher` を利用していないこと。
- camera 操作が `CameraQueueExecutor` と camera owner を経由しており、audio queue を使用する production code が無いこと。
- `SoraDispatcher` と `async(on:block:)` が deprecated であること。
- deprecation message に削除予定 (次期 major version) と、カメラ / 音声の目的別 API への移行案内、代替が無い queue 上での任意処理についての説明が記載されていること。
- 既存 method の closure 型へ直接 `@Sendable` を追加していないこと。
- `ConsumerLegacy` に `SoraDispatcher` の scenario を追加した状態で legacy consumer package が引き続き compile できること。
- `0070` と重複する dispatcher abstraction を追加していないこと。
- API baseline を再生成し、差分が deprecation annotation の追加だけで、意図しない変更がないこと。
- `CHANGES.md`、`skills/sora-ios-sdk/SKILL.md`、`TestConsumers/Swift6Consumer/README.md`、`.github/workflows/consumer-test.yml` の非推奨 API の記載と検査が更新されていること。
- 既存テストがすべて成功すること。

## 解決方法
