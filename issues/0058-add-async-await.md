# async/await に対応する

- Priority: Medium
- Created: 2026-06-06
- Completed:
- Model: Sonnet 4.6
- Branch: feature/add-async-await
- Polished: 2026-12-10

## 目的

`Sora.connect()` に `async throws` バージョンを追加し、Swift Concurrency を使うアプリから SDK の接続処理を簡潔に記述できるようにする。

## 優先度根拠

Swift Concurrency は Swift 5.5 以降の標準的な非同期処理モデルであり、現在 SDK が `completionHandler` のみを提供していることで利用者側に余分なラッパーコードが生じている。ただし既存の completionHandler ベース API は維持する後方互換対応であるため Medium とする。

## 現状

`Sora.connect()` の現在のシグネチャ（`Sora.swift` の `Sora.connect(configuration:webRTCConfiguration:handler:)`）:

```swift
public func connect(
    configuration: Configuration,
    webRTCConfiguration: WebRTCConfiguration? = nil,
    handler: @escaping (_ mediaChannel: MediaChannel?, _ error: Error?) -> Void
) -> ConnectionTask
```

- handler 型が `(MediaChannel?, Error?) -> Void` であり、成功時に `MediaChannel` を返す。実装では error があれば `handler(nil, error)`、なければ `handler(mediaChannel, nil)` のどちらか一方だけが呼ばれる
- `webRTCConfiguration` は `0153`（完了 2026-10-27）で `WebRTCConfiguration? = nil` に整理済みであり、省略時は `Configuration.webRTCConfiguration`、指定時は引数の値で `Configuration.webRTCConfiguration` を置き換える
- 戻り値 `ConnectionTask`（`Sora.swift` の `ConnectionTask.cancel()`）は、接続試行中のキャンセルに使用する
- `MediaChannel.connect(webRTCConfiguration:onPrepared:handler:)`（`Sora/MediaChannel.swift`）は `internal` であり、利用者向け公開 API は `Sora.connect()` のみ
- `MediaChannel.disconnect(error:)`（`Sora/MediaChannel.swift`）は同期 API のため async 化の対象外
- `MediaChannelHandlers.onConnect`（`Sora/MediaChannel.swift` の `MediaChannelHandlers`）は接続試行完了時に呼ばれるハンドラであり、型は `((Error?) -> Void)?` である

completionHandler ベースの公開 API のうち、async 版がまだ無いものは次のとおり。

- `Sora.connect()`: `Sora.swift` の `Sora.connect(configuration:webRTCConfiguration:handler:)`（本 issue の対象）
- `MediaChannel.getStats(handler:)`: `Sora/MediaChannel.swift` の `getStats(handler:)`（`0120`（完了 2026-10-06）が `getStatsSnapshot()` の async 版を追加済みであり、`getStats(handler:)` の async 化は行わない。本 issue の対象外）
- `CameraVideoCapturer` の `start(format:frameRate:completionHandler:)` / `stop(completionHandler:)` / `restart(completionHandler:)` / `change(format:frameRate:completionHandler:)`: `Sora/CameraVideoCapturer.swift`（本 issue の対象外）

内部実装（`PeerChannel`・`SignalingChannel` 等）を Swift Concurrency で書き直すことは本 issue のスコープ外とする。

## 設計方針

### `Sora.connect()` の async 版

`Sora.swift` に以下の async ラッパーを追加する（既存の completionHandler 版は維持）:

```swift
public func connect(
    configuration: Configuration,
    webRTCConfiguration: WebRTCConfiguration? = nil
) async throws -> MediaChannel
```

- async 版は `handler` 引数を持たず、パラメータリストが既存版と異なるため、通常の overload 規則で共存できる（`handler:` を渡す既存の呼び出しは completionHandler 版のみに解決される）
- `webRTCConfiguration` 引数は `0153`（完了 2026-10-27）で既に optional・`nil` 既定値に整理されている。既存 overload は省略時に `Configuration.webRTCConfiguration` を使い、指定時は引数の値で `Configuration.webRTCConfiguration` を置き換える。async 版も同じ扱いに揃える。`0153` のスコープ外に、async 版 `Sora.connect` は 0153 と同じ引数の扱い（optional・`nil` 既定値・正本の上書き）に揃えると記載されている
- `withCheckedThrowingContinuation` で既存の completionHandler 版をラップする。`handler` で `mediaChannel != nil` なら `continuation.resume(returning:)`、`error != nil` なら `continuation.resume(throwing:)` を呼ぶ。handler は接続試行の終端で 1 回だけ呼ばれることを前提とできる（`0092` がキャンセル終端を一意化済み）

`SoraHandlers.onConnect`（`Sora.swift`、型: `((MediaChannel?, Error?) -> Void)?`）との関係: async 版は内部的に同じ completionHandler 版を呼ぶため、`SoraHandlers.onConnect` ハンドラは引き続き呼ばれる。async 版の `continuation.resume` は handler 内でのみ呼び、`SoraHandlers.onConnect` は既存 overload が接続終端で 1 回だけ呼ぶ通知経路であり、continuation の resume とは独立している。`MediaChannelHandlers.onConnect`（`Sora/MediaChannel.swift`、型: `((Error?) -> Void)?`）は接続試行完了時に呼ばれる別のハンドラであり、こちらも影響を受けない。

### 接続試行のキャンセルと終端

async 版は戻り値が `MediaChannel` のみであり、既存の `ConnectionTask` を利用者へ返さない。接続試行をキャンセルできるのは `ConnectionTask.cancel()` だけのため、`MediaChannel.rpc(method:params:...)`（`Sora/MediaChannel.swift`）が行うのと同じく `withTaskCancellationHandler` を使い、呼び出し元の Task がキャンセルされたら内部で生成した `ConnectionTask.cancel()` を呼び、キャンセル終端を 1 回だけ確定する。

- `onCancel` は別スレッドから呼ばれ得るため、`ConnectionTask` の参照はロックで保護したボックスで共有する。`ConnectionTask` は `Sendable` ではないため、`MediaChannelConnectionTaskBox`（`Sora/MediaChannel.swift`）と同じく `@unchecked Sendable` の箱に閉じ込め、`ConnectionTask` の可変状態が `stateLock` で保護されていることに安全性の根拠を置く。参照を後から設定するため、箱は `CancelledRPCIDStore`（`Sora/RPC.swift`）と同じロック付きの可変箱にし、`ConnectionTask` を強参照で保持する。箱のロックは参照の設定・取得だけに使い、`ConnectionTask.cancel()` はロックの外で呼ぶ
- operation では、既存 overload を呼んで `ConnectionTask` を生成し、箱へ格納した直後に `Task.isCancelled` を確認する。真なら `cancel()` を呼ぶ。`onCancel` が格納前に走った場合も、この再確認でキャンセルを反映する。`onCancel` は continuation を直接 resume せず、箱から取り出した `ConnectionTask.cancel()` を呼ぶだけにする。`ConnectionTask.cancel()` は状態が `.connecting` のときだけ切断を実行し、2 回目以降は切断も callback も追加で発生させないため、`onCancel` と格納後の再確認の両方から呼ばれても終端は 1 回になる
- 既にキャンセル済みの Task でも、既存 overload を呼んで `ConnectionTask` を生成してから直ちに `cancel()` する。設定が有効で接続試行を開始できる場合、`0092` の `attach` が false を返すか、`peerChannel.connect` の直前の確認で終端するため接続は確立されず、handler と `SoraHandlers.onConnect` は `SoraError.connectionCancelled` で 1 回だけ呼ばれる
- continuation の resume は handler 内でのみ行う。キャンセルが先に成立した場合は handler が `SoraError.connectionCancelled` で呼ばれ、continuation はそれを `resume(throwing:)` する。接続成功の callback は発火させない（`0092` の「キャンセル後は接続成功 callback を発火させない」に従う）。`getStatsSnapshot()` の `CancellationError` とは異なり、接続は既存の `ConnectionTask.cancel()` の終端経路に合わせて `SoraError.connectionCancelled` を投げる
- キャンセルと接続の終端（成功・設定エラー・接続失敗・`connectionBusy` など）が競合した場合は、先に `ConnectionTask` の終端状態を確定した方を採用する。`cancel()` が先なら `SoraError.connectionCancelled`、接続の終端が先ならその結果（成功なら `MediaChannel`、エラーならそのエラー）を返す。`ConnectionTask.state` が `.completed` になった後の `cancel()` は何もしない

### `MainActor` との整合

`0027`（VideoRenderer の MainActor 移行）が完了しているかにかかわらず、本 issue の async ラッパー追加は独立して実施できる。ラッパーは既存の completionHandler 版を呼ぶだけであり、スレッドモデルは変わらない。

一方、async 版の引数（`Configuration`・`WebRTCConfiguration`）と戻り値（`MediaChannel`）は `Sendable` ではない（`Sora/Configuration.swift` の `Configuration`、`Sora/WebRTCConfiguration.swift` の `WebRTCConfiguration`、`Sora/MediaChannel.swift` の `MediaChannel`）。`0107`（完了 2026-09-24）の Swift 6 consumer package（Swift 6 言語モードと warnings-as-errors）に `try await` の compile scenario を追加し、actor / Task 境界からの呼び出しで診断が出る範囲を確認する。引数型の診断は、`0152` が追加する公開 Sendable 設定型を引数に取る async overload を追加することで解消できるが、戻り値 `MediaChannel` は非 Sendable のままであり、`0152` では解消できない。戻り値は既存の `MediaChannel` の扱いと同じく、利用者が actor 隔離を保つか `nonisolated(unsafe)` で運ぶ必要があることを doc と `skills/sora-ios-sdk/SKILL.md` に明記する。

## 前提となる issue

- `0092`（完了）: `ConnectionTask` のキャンセル終端の一意化。本 issue のキャンセル設計が依拠する。async 接続 API の追加は本 issue のスコープであると明記されている
- `0102`（完了 2026-09-16）: 接続設定の snapshot 化。async 版は既存 overload と同じ snapshot 生成経路を使う
- `0107`（完了 2026-09-24）: Swift 6 consumer fixture と公開 API baseline。async API の compile scenario の追加先
- `0120`（完了 2026-10-06）: `MediaChannel.getStatsSnapshot()` の async 版を追加済み。`getStats(handler:)` の async 化は行わない。本 issue の対象外
- `0152`（open）: 公開 Sendable 設定型と `Sora.connect` の新 overload。async 版の引数型（`Configuration` か公開設定型か）の最終形に影響する整合先であり、本 issue の着手の前提ではない
- `0153`（完了 2026-10-27）: `webRTCConfiguration` 引数を optional・`nil` 既定値に整理済み。async 版も同じ扱いにする

## スコープ外

- `MediaChannel.getStats(handler:)` の async 化: `0120`（完了 2026-10-06）が `getStatsSnapshot()` の async 版を追加済みであり、`getStats(handler:)` の async 化は行わない
- `CameraVideoCapturer` の各 API の async 化: 別 issue で検討する
- 内部実装（`PeerChannel`・`SignalingChannel` 等）の Swift Concurrency 対応
- 既存の completionHandler ベース API の削除・非推奨化（後方互換のない変更）

## 完了条件

- `Sora.connect()` の async 版（`async throws -> MediaChannel`）が追加されていること
- 既存の completionHandler ベースの `Sora.connect()` の挙動が変わらないこと
- `webRTCConfiguration` 引数の扱いが既存 overload と同じ（optional・`nil` 既定値・省略時は `Configuration.webRTCConfiguration`・指定時は引数を優先）であること
- Task キャンセル時に接続試行が終端し、キャンセルが先に成立した場合は `SoraError.connectionCancelled` で終端すること。呼び出し直後のキャンセルでも接続が確立されないこと（`attach` が false、または `peerChannel.connect` の直前の確認で終端する）。`SoraHandlers.onConnect` と completionHandler 版の handler が 1 回だけ呼ばれること。キャンセルと接続の終端（成功・設定エラー・接続失敗・`connectionBusy` など）が競合した場合は先に終端した方を採用すること
- `TestConsumers/Swift6Consumer` に `try await Sora.connect` の compile scenario が追加され、consumer package の gate（Swift 6 言語モードと warnings-as-errors）が成功すること
- `TestConsumers/Swift6Consumer/ApiBaseline/` を同じ変更で `make api-baseline` で再生成し、`make api-check-fresh` が成功すること（`CODEBASE.md` の規約）
- `Sora.connect` の async 版の doc コメントと `skills/sora-ios-sdk/SKILL.md` の非同期 API の一覧・接続の節に、キャンセル時に `SoraError.connectionCancelled` が投げられることと、戻り値 `MediaChannel` が非 Sendable のままであることを記載すること
- `CHANGES.md` の `## develop` セクションに `[ADD]` として追記されていること。`shiguredo-changelog` の規約ではエントリを種別順（CHANGE → ADD → UPDATE → FIX）に並べるため、現在の `## develop` の `[ADD]` 群の末尾（最初の `[UPDATE]` の直前）に置く。エントリは次のとおり

```
- [ADD] Sora.connect() に async/await 版 API を追加する
  - @voluntas
```
