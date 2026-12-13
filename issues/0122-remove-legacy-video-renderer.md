# legacy VideoRenderer API を削除する

- Created: 2026-08-27
- Completed:
- Branch: feature/remove-legacy-video-renderer
- Polished: 2026-12-13
- Deps-Open: 0027, 0060
- Deps-Closed: 0105, 0107

## 目的

移行期間の完了後に legacy `VideoRenderer` API を削除し、`@preconcurrency` に依存する renderer 経路を撤去する。UI 描画は `0027` の `MainActorVideoRenderer` へ、non-UI は `0060` の `callbackQueue` 契約を引き継ぐ `CallbackQueueVideoRenderer` へ移行し、旧 protocol 名の compatibility wrapper を残さない。

## 前提

用語を次のとおり定める。

- 移行 release (M): `0027` の `MainActorVideoRenderer` と `0060` の `callbackQueue` 契約を両方含む最初の公開 release
- 削除 release (R): 本 issue の削除を含める release。M の year より大きい year の最初の release とする

release とは `CHANGES.md` に `## <version>` 節がある version とし、canary の tag は含めない。時雨堂の version は `YYYY.RELEASE.FIX` であるため、R は M の year より大きい year の release として判定できる。

- `0105` が完了し、`StreamFrameOwner` の ordered ingress が実装済みであること (完了日 2026-09-18)。
- `0107` が完了し、consumer package と公開 API baseline が提供されていること (完了日 2026-09-24)。
- `0027` が完了し、`MainActorVideoRenderer` と `MediaStream.mainActorVideoRenderer` が M に含まれていること。
- `0060` が完了し、`VideoRenderer.callbackQueue` の契約が M に含まれていること。
- M の tag が存在し、`git show <M>:<path>` と `git ls-tree -r <M> -- TestConsumers/Swift6Consumer/` で次を確認できること。
  - `Sora/` の公開 API に `MainActorVideoRenderer` と `VideoRenderer.callbackQueue` がある
  - `Sora/MediaStream.swift` に `mainActorVideoRenderer` がある
  - `TestConsumers/Swift6Consumer/` に legacy と新 API の利用例がある (`0027` が追加する `MainActorVideoRenderer` の scenario を含む)
  - `CHANGES.md` の M の節に `0027` と `0060` のエントリがある
- 着手時点の `develop` が R に向かっていること。

上記を満たしていない場合は、本 issue に着手しない。`0027` と `0060` の完了待ちは `Deps-Open:` で表し、`issues/pending/` には移さない。

## 現状

`Sora/VideoRenderer.swift` の legacy `VideoRenderer` は nonisolated protocol であり、`Sora/VideoView.swift` は `extension VideoView: @preconcurrency VideoRenderer` として準拠している。`MediaStream.videoRenderer` の型も legacy protocol である。

`VideoRendererAdapter` は `setSize(_:)` / `renderFrame(_:)` を owner queue へ非同期に投入し、`StreamFrameOwner` が main queue へ配送する。adapter の型 doc は「この配送方式 (main queue への 1 hop) は `@MainActor` 隔離を持つ描画 protocol を追加するまでの暫定」と書いており、`VideoView` の `@preconcurrency` 準拠とあわせて暫定経路が残っている。

`0027` と `0060` はまだ open であり、`MainActorVideoRenderer`、`MediaStream.mainActorVideoRenderer`、`VideoRenderer.callbackQueue` は develop に存在しない (`grep` で 0 件)。`0105` と `0107` は closed である。`SampleBufferVideoRenderer` は `0072` が open のためまだ存在しない。

`StreamFrameOwner` の renderer event は owner queue への投入順で順序が決まり、frame の ingress が使う `sequence` とは独立している。`rendererGeneration` は frame / size / switch の世代照合にだけ使う。

## 設計方針

### non-UI renderer の移行先

- `0060` が legacy `VideoRenderer` に追加する `callbackQueue` 契約を、新しい public protocol `CallbackQueueVideoRenderer: AnyObject` へ移す。callback は legacy と同じ 7 種類 (`onChange(size:)` / `render(videoFrame:)` / `onDisconnect(from:)` / `onAdded(from:)` / `onRemoved(from:)` / `onSwitch(video:)` / `onSwitch(audio:)`) とし、`var callbackQueue: DispatchQueue? { get }` を持つ。既定実装は `nil` (main queue) とし、`nil` と `.main` はどちらも main queue への配送を表す。
- `MediaStream` protocol に `var callbackQueueVideoRenderer: CallbackQueueVideoRenderer? { get set }` を追加する。
- `MainActorVideoRenderer` と `CallbackQueueVideoRenderer` は同じ renderer slot を共有し、同時に有効にできる renderer は 1 つとする。後から設定した方が有効になり、交換時は以前の renderer に `onRemoved` を 1 回だけ配送する。`nil` の代入は、その API で設定した renderer が有効なときだけ解除する。
- `callbackQueue` は renderer の設置時に 1 回だけ読み、owner が renderer / 世代と一緒に保持する。設置後の変更は反映しない。getter は呼び出し元スレッドで 1 回だけ呼ばれ、軽量で副作用の無い実装にする (設置処理が再入しないこと)。`MainActorVideoRenderer` は `callbackQueue` を参照せず main queue 固定とする。
- 世代 (`StreamFrameOwner.rendererGeneration`) と adapter は両 API で共通化する。`StreamRendererDelivery` は両 protocol を扱えるよう拡張し、`@unchecked Sendable` を追加しない。
- `VideoView` は `MainActorVideoRenderer` だけに準拠し、`CallbackQueueVideoRenderer` には準拠しない。
- `0072` の `SampleBufferVideoRenderer` が既に存在する場合は `CallbackQueueVideoRenderer` へ準拠させる。`callbackQueue` は既定の `nil` (main queue) のままとする。
- `MediaStream.videoRenderer` の既存の公開契約 (setter は配送完了を待たない、同一 instance の再設定と `nil` から `nil` への代入は何も配送しない、交換時は旧 renderer に `onRemoved` を 1 回、`terminate()` 後の設定は何も配送しない、`terminate()` 後の getter は無効化時の renderer を返す、getter / setter は lock で直列化) は `callbackQueueVideoRenderer` が引き継ぐ。`callbackQueue` の読み取りは `rendererLock` の取得前に行い、lock 保持中に利用者 code を呼ばない。

### legacy API の削除

- `VideoRenderer` protocol の宣言と `MediaStream.videoRenderer` を削除する。旧 protocol 名 `VideoRenderer` の typealias / wrapper / 互換準拠を残さない。
- `VideoView` の `@preconcurrency VideoRenderer` 準拠を削除し、`VideoView` は `MainActorVideoRenderer` だけに準拠する。legacy 固有の `onAdded(from: MediaStream)` / `onRemoved(from: MediaStream)` を削除し、`MainActorVideoRenderer` の `onAdded(from streamId: String)` / `onRemoved(from streamId: String)` を追加する。残り 5 種類は signature が同じため、そのまま `MainActorVideoRenderer` の requirement を満たす。
- `VideoRendererAdapter` を `RendererAdapter` へ改名し、`videoRendererAdapterForTesting` を `rendererAdapterForTesting` へ改名する。private な `videoRendererAdapter` も `rendererAdapter` へ改名する。adapter は両 protocol の renderer を弱参照し、`StreamFrameOwner` が採番した世代を不変値として保持する。
- `StreamFrameOwner` の `VideoRenderer` 参照を `CallbackQueueVideoRenderer` / `MainActorVideoRenderer` に置き換え、`StreamRendererDelivery` の `added` / `removed` / `disconnect` を両 protocol 対応にする。配送経路は owner queue の ordered ingress だけとし、frame の ingress `sequence` とは独立した投入順を維持する。
- `Logger.LogType.videoRenderer` / `Logger.Group.videoRenderer` と `Logger` の `"VideoRenderer"` 表示名は renderer ログの種別名であり、legacy protocol への参照ではないため残す。公開 API の削除を増やさない。
- `CHANGES.md` の `## develop` の種別順 (`[CHANGE]` は `[ADD]` より前) に、legacy API の削除と移行先 (`MainActorVideoRenderer` / `mainActorVideoRenderer`、`CallbackQueueVideoRenderer` / `callbackQueueVideoRenderer`、`callbackQueue` 契約の移行)、`@preconcurrency` 準拠の削除、compatibility wrapper を残さないことを書いた `[CHANGE]` エントリを担当者行付きで追加する。issue 番号は書かない。
- 移行案内の正本は `CHANGES.md` の `[CHANGE]` エントリに置く。`skills/sora-ios-sdk/SKILL.md` と `TestConsumers/Swift6Consumer/README.md` も同じ内容に更新する。
- `Sora/MediaStream.swift`、`Sora/MediaChannel.swift`、`Sora/StreamFrameOwner.swift`、`Sora/VideoView.swift` の doc comment に残る `VideoRenderer` の記述を新しい protocol 名へ更新する。

## 変更対象

- `Sora/VideoRenderer.swift`: legacy `VideoRenderer` protocol を削除し、`CallbackQueueVideoRenderer` と `RendererAdapter` を置く。adapter の暫定経路の説明を両 protocol の経路に更新する。
- `Sora/MediaStream.swift`: `videoRenderer` requirement と実装を `callbackQueueVideoRenderer` に置き換え、slot 共有、`callbackQueue` の読み取り、公開契約、doc を更新する。
- `Sora/VideoView.swift`: `@preconcurrency VideoRenderer` 準拠と legacy 固有の `onAdded(from: MediaStream)` / `onRemoved(from: MediaStream)` を削除し、`MainActorVideoRenderer` だけに準拠する。doc と `start()` のコメントを更新する。
- `Sora/StreamFrameOwner.swift`: `VideoRenderer` を `CallbackQueueVideoRenderer` / `MainActorVideoRenderer` に置き換え、`StreamRendererDelivery` を両対応にし、`callbackQueue` を保持して配送先を決める。`RendererAdapter` の改名に追随する。
- `Sora/MediaChannel.swift`: `setVideoHardMute` の doc の renderer 名を更新する。
- `SoraTests/StreamFrameOwnerTestHelpers.swift`: `RecordingVideoRenderer` を `RecordingCallbackQueueVideoRenderer` に改名し、UI 用の `RecordingMainActorVideoRenderer` を追加する。`drainOwnerAndMainQueue` などを必要に応じて更新する。
- `SoraTests/StreamFrameOwnerTests.swift` / `SoraTests/CameraVideoFitTests.swift`: `videoRenderer` の get / set を `callbackQueueVideoRenderer` に、`videoRendererAdapterForTesting` を `rendererAdapterForTesting` に置き換え、`RecordingCallbackQueueVideoRenderer` と `RecordingMainActorVideoRenderer` に追随する。
- `TestConsumers/Swift6Consumer/Sources/ConsumerCore/HandlerCompatibility.swift`: `EmptyVideoRenderer` を `EmptyCallbackQueueVideoRenderer` に改名し、`attach` の型と `videoRenderer` の代入を更新する。
- `TestConsumers/Swift6Consumer/Sources/ConsumerSwift5/Swift5Compatibility.swift`: `Swift5VideoRenderer` を `Swift5CallbackQueueVideoRenderer` に改名し、`attachRenderer(to:)` の `videoRenderer` の代入を `callbackQueueVideoRenderer` に更新する。`attachVideoView(to:)` の `videoRenderer` の代入は `mainActorVideoRenderer` に更新する。
- `TestConsumers/Swift6Consumer/Sources/ConsumerUI/VideoViewScenario.swift`: `0027` が更新した `mainActorVideoRenderer` の利用を維持する。
- `TestConsumers/Swift6Consumer/NegativeChecks/ui-isolated-conformance.swift`: `0027` が更新した `MainActorVideoRenderer` の負例を維持し、legacy 参照を残さない。
- `TestConsumers/Swift6Consumer/README.md`: 表の `VideoRenderer` の記述を新しい protocol 名に更新する。
- `skills/sora-ios-sdk/SKILL.md`: `videoRenderer` / `VideoRenderer` の記述を `mainActorVideoRenderer` / `MainActorVideoRenderer` と `callbackQueueVideoRenderer` / `CallbackQueueVideoRenderer` に更新する。
- `CHANGES.md`: `## develop` に `[CHANGE]` エントリを追加する。
- `TestConsumers/Swift6Consumer/ApiBaseline/`: 削除と同じ変更で baseline を再生成する (file 名は着手時点の `XCODE_SDK` から導出される)。

## スコープ外

- `MainActorVideoRenderer` と `mainActorVideoRenderer` の追加、`VideoView` の新経路への移行は `0027` で扱う。
- legacy `VideoRenderer` への `callbackQueue` の追加と配送連鎖は `0060` で扱う。本 issue はその契約を `CallbackQueueVideoRenderer` へ移す。
- `SampleBufferVideoRenderer` の実装は `0072` で扱う。本 issue は存在する場合の準拠先の変更だけを行う。
- `0070` の webrtc_c 移行は本 issue に含めない。`0070` の Phase 3 / Phase 4 で `StreamFrameOwner` / `VideoView` / `VideoFrame` の WebRTC 型が置き換わった場合は、本 issue の実装時にその型へ追随する。
- `sora-ios-sdk-samples` と `sora-ios-sdk-quickstart` の移行は別リポジトリの作業とし、本 issue では扱わない。本リポジトリに sample は無い。

## テスト方針

モックやスタブは使用しない。検証は `CODEBASE.md` の Xcode 26.6 / `iphoneos26.5` の環境で行う。版数は着手時点の `Makefile` の `API_XCODE` / `XCODE_SDK` と baseline の file 名に読み替える。

- `git grep -n --untracked -E '(^|[^A-Za-z0-9_])VideoRenderer([^A-Za-z0-9_]|$)' -- Sora SoraTests TestConsumers skills README.md ':!TestConsumers/Swift6Consumer/ApiBaseline'` を実行し、`Sora/Logger.swift` の `"VideoRenderer"` 表示名以外に legacy の参照が残っていないことを確認する。`CHANGES.md` と `issues/` は履歴・告知のため対象外とする。
- `grep -rn '@preconcurrency' Sora/` が 0 件であることを確認する。
- `make build` で Sora scheme を clean build し、strict concurrency と warnings-as-errors で成功することを確認する。
- `SoraTests` を実行し失敗 0 件であることを確認する。E2E は環境変数が無い場合 skip される。
- 実 `VideoView` と実 WebRTC frame を使い、`MainActorVideoRenderer` の 7 種類の callback が main queue で呼ばれることを確認する。`onChange(size:)` / `render(videoFrame:)` は実 frame で駆動する。
- `CallbackQueueVideoRenderer` を専用の serial `DispatchQueue` で実装し、7 種類の callback がすべてその queue で呼ばれ、main queue に強制されないことを確認する。`callbackQueue` を設置後に変更しても配送先が変わらないこと、`nil` と `.main` が main queue を意味することを確認する。
- `MainActorVideoRenderer` と `CallbackQueueVideoRenderer` が同じ slot を共有することを確認する。後から設定した方が有効になり、交換時に旧 renderer の `onRemoved` が 1 回だけ配送されること、`nil` の代入が有効な側だけを解除することを確認する。
- add、size、frame、switch、remove、disconnect の順序を確認する。`terminate()` 後の設定と frame の破棄も確認する。
- `make api-check` を実行し、`build/consumer/api-check.log` の内容が、legacy `VideoRenderer` / `MediaStream.videoRenderer` / `VideoView` の legacy 準拠の削除と、`MediaStream` への `callbackQueueVideoRenderer` requirement 追加に由来する差分だけであることを確認する。`CallbackQueueVideoRenderer` の追加自体は `api-check` では検出されない。
- `make api-baseline` で baseline を再生成し、再生成前の baseline (`git show HEAD:TestConsumers/Swift6Consumer/ApiBaseline/<SDK>.json`) と新しい baseline を `Makefile` の `API_BASELINE_DIFF` と同じ集計で比較し、Removed が legacy の宣言だけ、Added が `CallbackQueueVideoRenderer` の 7 種類の callback と `callbackQueue`、`MediaStream.callbackQueueVideoRenderer` に由来する宣言だけであることを確認する。この比較は baseline の再生成を commit する前に実行する。
- 再生成した baseline の差分を読み、意図した削除と追加以外の差分 (型の変更、準拠の削除、`printedName` / `declKind` の変化、他の symbol の消滅) が無いことを確認する。
- `make api-check-fresh` が成功することを確認する。
- consumer package を clean build し、CI と同じ 4 scheme (ConsumerCore / ConsumerUI / ConsumerLegacy / ConsumerSwift5) が成功することを確認する。
- `make consumer-check-negative`、`make fmt-lint`、`make lint` が成功することを確認する。`make lint` は `swiftlint --fix .` で file を書き換えるため、実行後の `git diff` に意図しない整形が混入していないことを確認する。
- 追加した `@unchecked Sendable` が 0 件であること、`@Sendable` closure へ非 Sendable な renderer / frame / `MediaStream` / `MediaChannel?` を持ち込んでいないことを確認する。

## 完了条件

- legacy `VideoRenderer` protocol と `MediaStream.videoRenderer` が削除されていること。
- `VideoView` に `@preconcurrency VideoRenderer` 準拠と legacy 固有の `onAdded(from: MediaStream)` / `onRemoved(from: MediaStream)` が残っていないこと。
- `CallbackQueueVideoRenderer` と `MediaStream.callbackQueueVideoRenderer` が追加され、`callbackQueue` の既定値が `nil` であり、`nil` と `.main` が main queue を意味すること。
- `MainActorVideoRenderer` と `CallbackQueueVideoRenderer` が同じ slot を共有し、後から設定した方が有効になり、交換時に旧 renderer の `onRemoved` が 1 回だけ配送されること。
- UI と non-UI の新 renderer API が両方利用でき、`CallbackQueueVideoRenderer` の callback が指定した queue で実行されること。
- `MediaStream.videoRenderer` の既存の公開契約 (setter は配送完了を待たない、同一 instance の再設定と `nil` から `nil` への代入は何も配送しない、`terminate()` 後の設定は何も配送しない、`terminate()` 後の getter は無効化時の renderer を返す、getter / setter は lock で直列化) が `callbackQueueVideoRenderer` に引き継がれていること。
- `CHANGES.md` の `## develop` の種別順の主リストに `[CHANGE]` が追加され、legacy API の削除、UI / non-UI の移行先、`callbackQueue` 契約の移行、`@preconcurrency` 準拠の削除、compatibility wrapper を残さないことが書かれていること。
- `skills/sora-ios-sdk/SKILL.md`、`TestConsumers/Swift6Consumer/README.md`、consumer package の各 scenario が新しい API に更新され、legacy の記述が残っていないこと。
- API baseline が legacy の削除と `CallbackQueueVideoRenderer` 系の追加だけで更新され、`make api-check-fresh` が成功すること。
- `0072` の `SampleBufferVideoRenderer` が存在する場合は `CallbackQueueVideoRenderer` に準拠していること。
- 新しい `@unchecked Sendable` を追加していないこと。
- `git grep -n --untracked -E '(^|[^A-Za-z0-9_])VideoRenderer([^A-Za-z0-9_]|$)' -- Sora SoraTests TestConsumers skills README.md ':!TestConsumers/Swift6Consumer/ApiBaseline'` の結果が `Sora/Logger.swift` の表示名だけであること。
- `grep -rn '@preconcurrency' Sora/` が 0 件であること。
- `make build`、`SoraTests`、consumer package の 4 scheme の build、`make consumer-check-negative`、`make fmt-lint`、`make lint` が成功すること。
- 既存テストがすべて成功すること。

## 解決方法
