# 利用者が actor / Task 境界へ渡せる公開 Sendable 設定型を追加する

- Created: 2026-09-15
- Completed:
- Priority: Medium
- Branch: feature/add-sendable-configuration-api
- Polished: 2026-12-13

## 目的

Swift 6 言語モードの利用者が、接続設定を actor / Task 境界へ安全に渡せる公開型を追加する。

`0123` は `Configuration` を「`Sendable` を付与できない型」に分類し、unsafe な型の受け皿を `0102` / `0109` / `0110` / `0120` の snapshot / v2 API としている。`0109` (完了 2026-09-30) は RPC の受け皿を実装済みで、`MediaChannel.sendableRPC` / `SendableRPCMethodProtocol` / `SendableRPCResponse` / `SendablePutSignalingNotifyMetadata` / `SendablePutSignalingNotifyMetadataItem` が公開されている。設定値については `0102` が導入する `ConnectionConfigurationSnapshot` が internal に留まり、`0110` (完了 2026-10-07) / `0120` (完了 2026-10-06) は event / statistics が対象で、公開 Sendable な設定型を提供する issue が存在しない。

`2026-10-01` の実測 (Swift 6.3.3 / Xcode 26.6) では、`Configuration` を actor / Task 境界へ渡す需要はリポジトリ内の利用側と隣接リポジトリでは確認できなかった。利用側は `Configuration` を保持・移送せず、組み立てて `Sora.connect` へ渡すだけであり、実 SDK に対する 31 プローブでも境界越えの診断は脱出する `@Sendable` クロージャへのキャプチャなど限られた形でしか出なかった (詳細は「実測: 境界越えの需要」)。このため本 issue の必要性の根拠は「利用者が困っている」ことではなく、`0102` が確定した `Configuration` のフィールド分類 (そのまま値で持つ / 変換して持つ / 含めない) のうち「変換して持つ」の結果を、SDK 内部の snapshot だけでなく公開 API としても明示する設計の一貫性に置く。

## 現状

`Sora/Configuration.swift` の `Configuration` は次の理由で `Sendable` にできない。

- `signalingConnectMetadata` / `signalingConnectNotifyMetadata` / `audioOpusParams` / `videoVp9Params` / `videoAv1Params` / `videoH264Params` / `videoH265Params` の `Encodable?`
- `dataChannels: Any?`
- `forwardingFilter` / `forwardingFilters` と `ForwardingFilter.metadata: Encodable?`
- 可変 class の `ICEServerInfo`、`webSocketChannelHandlers`、`mediaChannelHandlers`
- raw WebRTC object の `audioDevice`

`0102` は接続開始時にこれらを internal な `ConnectionConfigurationSnapshot` へ写し取る (handler bag と `audioDevice` は snapshot へ含めず、明示引数として引き渡す) が、internal のため通常の consumer は `import Sora` から参照できない。`0107` の consumer package は `@testable` と `@preconcurrency` を禁止しており、internal 型を検証対象にできない。

## 実測: 境界越えの需要

`Configuration` を actor / Task 境界へ渡す需要を `2026-10-01` に実測した (Swift 6.3.3 / Xcode 26.6)。結果は次の 3 つの範囲のいずれでも需要を確認できなかった。

### 1. リポジトリ内の利用側

- `TestConsumers` (`ConsumerCore` / `ConsumerUI` / `ConsumerLegacy` / `ConsumerSwift5`) / `SoraTests` / `skills/sora-ios-sdk/SKILL.md` に、`Configuration` を保持・移送している箇所は 0 件。すべて「組み立てて `Sora.connect` へ渡すだけ」または `inout Configuration` である (`TestConsumers/Swift6Consumer/Sources/ConsumerCore/ConnectSignaling.swift` の `makeConfiguration` / `connectToSora`、`HandlerCompatibility.swift` の `attachHandlers`、`SoraTests` の各接続ヘルパー、`SKILL.md` の接続手順)
- `nonisolated(unsafe)` は `Configuration` には 1 箇所も使われていない。`TestConsumers` / `SoraTests` に `Configuration` を運ぶ `nonisolated(unsafe)` は無く、`SKILL.md` が例として示す `nonisolated(unsafe) let` の対象は `MediaChannel` / `MediaStream` である
- SDK 自身は `0102` の internal な `ConnectionConfigurationSnapshot` で境界越えを実装・テスト済み。`SoraTests/SendableConformanceTests.swift` の `testConnectionConfigurationSnapshotTypesConformToSendable` が `ConnectionConfigurationSnapshot` / `ICEServerSnapshot` / `WebRTCConfigurationSnapshot` / `ForwardingFilterSnapshot` を actor (`SendableBoundaryProbe`) と `Task` の境界へ渡している

### 2. 隣接リポジトリ (sora-ios-sdk-samples / sora-ios-sdk-quickstart)

- sora-ios-sdk-samples: すべて静的ファクトリまたは `@MainActor` の ViewController で `Configuration` を組み立て、`SoraSDKManager.shared.connect(configuration:)` / `Sora.shared.connect(configuration:)` へ渡すだけである。`@Sendable` 完了クロージャが捕捉するのは `self` と `MediaChannel` で、`Configuration` ではない。samples 側の source に `Task.detached` は 0 件
- sora-ios-sdk-quickstart: `ViewController.connectionQueue` 上で `Configuration` を組み立てて `Sora.shared.connect(configuration:)` へ渡すだけである。`nonisolated(unsafe)` は `MediaChannel` を運ぶ closure と ViewController 参照が対象で、`Configuration` は含まれない

### 3. 実 SDK に対する最小プローブ

実 SDK を `import` して `Configuration` を組み立て、境界へ渡す形を 31 通り用意し、Swift 6 / Swift 5 の両言語モードで `swiftc -typecheck` に掛けて診断の有無を確認した (下表は Swift 6 言語モードの結果で、「診断あり」は error として出たものを指す)。負のコントロールとして、SDK に依存しないローカルな非 Sendable 型で同じ 31 通りを書き、同じ形の診断が出ることを確認し、診断が握り潰されていないことを確かめた。

| `Configuration` の渡し方 | 診断 |
| --- | --- |
| `@MainActor` で組み立てて `Sora.connect` を呼ぶ | なし |
| `actor` の stored property に持つ | なし |
| `Task.detached` の closure でキャプチャする | なし |
| `actor` のメソッド引数へ渡す | なし |
| `nonisolated` な async 関数の引数へ渡し、`@MainActor` から `await` する | なし |
| 脱出する `@Sendable` クロージャでキャプチャする | あり (`SendableClosureCaptures`) |
| 利用者自身の `Sendable` 準拠型の stored property へ格納する | あり (`stored property ... has non-Sendable type`) |
| `@MainActor` の stored property を別の isolation domain から読む | あり |
| `Task.detached` の結果として受け取る | あり (`Task<Configuration, Never>` が main actor 隔離領域を出られない) |
| mutation を伴う同時実行キャプチャ | あり |

- `sending ... risks causing data races` は 31 プローブ中 1 件も出なかった
- `nonisolated(nonsending)` は本環境の既定ではない (`swiftc -print-supported-features` で `NonisolatedNonsendingByDefault` は `enabled_in: 7`)。「単一用途の非 Sendable 値の移送と actor 境界への引数渡しを診断しない」という Swift 6.3.3 の挙動として記録する。機序は特定しておらず、これを診断が出ない原因として断定しない
- この実測が示すのは「リポジトリ内の利用側、隣接リポジトリ、および代表的な 31 通りでは需要を確認できなかった」ことまでである。一般の利用者に需要が無いことの証明ではない

## 設計方針

- 内部型である `ConnectionConfigurationSnapshot` をそのまま公開しない。内部都合の変更が公開 API の互換性を縛るためである。
- 公開設定型の型名は `ConfigurationSnapshot` とし、公開 ICE サーバー値型は `ConfigurationSnapshot.ICEServer`、公開 `ForwardingFilter` 値型は `ConfigurationSnapshot.ForwardingFilter`、公開 WebRTC 設定値型は `ConfigurationSnapshot.WebRTCConfiguration` として `ConfigurationSnapshot` の nested に置く。以下、これらをまとめて公開設定型と呼ぶ。公開設定型の stored property は `public let` とし、`Configuration` からの public init だけを公開して、値を組み立てる public な memberwise init は持たない。nested の公開値型も `public let` の stored property だけを持ち、公開 init は持たない。新 overload は `Sora.connect(configurationSnapshot:handler:) -> ConnectionTask` とし、handler は既存 overload と同じ `@escaping (MediaChannel?, Error?) -> Void`、`webRTCConfiguration` 引数は持たない (WebRTC 設定は `ConfigurationSnapshot` が保持する)。
- 公開設定型のフィールドは `Configuration` の全 stored property を対象とし、`0102` が確定した snapshot のフィールド分類 (そのまま値で持つ / 変換して持つ / 含めない) を再利用する。分類の内訳と根拠は `0102` を引き継ぐ。`0102` の分類の列挙は `0102` 完了時点の `Configuration` に対するものであり、現在の `Configuration` の全 stored property を列挙したものではない。`0102` 完了後に追加された `disconnectCleanupTimeout` も「そのまま値で持つ」に含める。
- `Encodable?` の metadata 系 7 個 (`signalingConnectMetadata` / `signalingConnectNotifyMetadata` / `audioOpusParams` / `videoVp9Params` / `videoAv1Params` / `videoH264Params` / `videoH265Params`)、`ForwardingFilter.metadata`、`Any?` の `dataChannels` は公開 `JSONValue?` として保持する。`Sora/JSONValue.swift` の `JSONValue` は `0157` の実装により public になっているため、本 issue はそれをそのまま使う。
- `webRTCConfiguration` と `forwardingFilter` / `forwardingFilters` は、既存の `WebRTCConfiguration` / `ForwardingFilter` をそのままは保持できない (`0123` が両型を `Sendable` を付与しない型に分類しており、`WebRTCConfiguration` は可変 class の `ICEServerInfo` を、`ForwardingFilter` は `metadata: Encodable?` を含む)。`0102` の分類と同じく変換して持ち、公開設定型の中で `ConfigurationSnapshot.WebRTCConfiguration` / `ConfigurationSnapshot.ICEServer` / `ConfigurationSnapshot.ForwardingFilter` として deep Sendable な公開値型で表す。内訳のうち `Sendable` な既存公開型 (`MediaConstraints` / `DegradationPreference` / `SDPSemantics` / `ICETransportPolicy` / `ForwardingFilterRule` 系。`0123` で `Sendable` になった型と以前から `Sendable` だった型の混在である) は mirror 型を定義せずそのまま保持し、`ICEServerInfo` と `ForwardingFilter.metadata` だけを写す。`ConfigurationSnapshot.ICEServer` は `urls` / `username` / `credential` / `isTLSInsecure` を持ち、フィールド分類は `0102` の `ICEServerSnapshot` と同じにする (`tlsSecurityPolicy` は非推奨のため持たない)。`ConfigurationSnapshot.WebRTCConfiguration` のフィールドは既存 `WebRTCConfiguration` の public な stored property と同じとし、internal な `isInsecure` は持たない (`ConfigurationSnapshot.insecure` が担う)。`ConfigurationSnapshot.ForwardingFilter` は `name` / `priority` / `action` / `rules` / `version` / `metadata` を持ち、`metadata` だけを `JSONValue?` にする。
- `ConfigurationSnapshot` は deep Sendable な値だけで構成し、handler (`webSocketChannelHandlers` / `mediaChannelHandlers`) を含めない。event の購読は `0110` の Sendable event API が担う。`audioDevice` は internal のため `ConfigurationSnapshot` では表現せず、`ConnectionConfigurationSnapshot` の派生値 `requiresStereoAudioSDP` は `audioDevice` が公開利用者では常に nil であることから `audioStereoOutputEnabled` と同じ値として扱う。`isMultistream` / `isSender` は `Configuration` の computed property と同じ規則で再計算し、`usesCustomAudioDevice` は常に false とする (`audioDevice` を公開設定型が持たないため)。
- `Sora.connect(configurationSnapshot:handler:)` を追加し、既存の `connect(configuration:webRTCConfiguration:handler:)` は維持する。新 overload は `ConfigurationSnapshot` から `ConnectionConfigurationSnapshot` を直接構築し、metadata / `dataChannels` は `ConfigurationSnapshot` が保持する `JSONValue` をそのまま写す。この構築は変換済みの値の写しだけなので throw しない。`Configuration` へ復元してから `0102` の変換を再実行する経路は採らない (`dataChannels` の変換が `JSONSerialization` なため、`JSONValue` を受理せず失敗する)。`ConfigurationSnapshot` から `Configuration` への復元は `MediaChannel.configuration` の互換のためにだけ internal で用意し、snapshot 生成には使わない。新 overload の `MediaChannel.configuration` は復元した `Configuration` を返し、handler bag は既定値、`audioDevice` は nil になる。この差を `Sora.connect` と `MediaChannel.configuration` の doc に明記し、既存 overload の `MediaChannel.configuration` の挙動は変えない。復元した `Configuration` は `MediaChannel.configuration` の読み取り互換のためのもので、既存 overload の `ConnectionConfigurationSnapshot(configuration:)` へ再投入できることは保証しない (`dataChannels` が `JSONValue` のままで、`JSONSerialization` を経由する既存の変換には渡さない)。
- `Sora.connect(configurationSnapshot:handler:)` は既存 overload と同じ接続ライフサイクル (`Sora.finish()` の precondition、`ConnectionTask` の登録・終端、設定エラー経路の handler 呼び出しと `.connectFailed` の配送、`onDisconnect` の登録、`Sora` への `MediaChannel` の登録・解除) を通す。両 overload で共通する処理は `Sora.swift` の internal な関数へ抽出し、片方だけを変更して挙動が分岐しないようにする。
- 既存 `Configuration` から `ConfigurationSnapshot` への `public init(configuration:) throws` を用意し、利用者が段階的に移行できるようにする。変換は metadata などの encode に失敗し得るため、この init は失敗を `SoraError.configurationError(reason:)` として返す。`JSONValue.from(_:)` / `fromDataChannels(_:)` から `SoraError` への写像と `errorReason` 引数を外し、`EncodingError` / `DecodingError` などの変換エラーをそのまま throw する形へ変える。`ConnectionConfigurationSnapshot` と `ConfigurationSnapshot` の変換入口で、失敗を `SoraError.configurationError(reason:)` に写す。理由文字列は `ConnectionConfigurationSnapshot` 側の `ConfigurationSnapshotErrorReason` に集約し、この enum は internal にして `ConfigurationSnapshot` の変換からも使う。`ConfigurationSnapshot` には error 型も理由文字列も持たせない。`SoraError` に case は追加しない (利用者の網羅 switch を壊さないため。`0157` で `JSONValue` は public になったが、変換関数は internal のままで、公開型に SDK 固有のエラー写像と理由文字列を抱え込ませない設計は本 issue が扱う)。
- `0102` の完了を前提とする。`0102` が確定する snapshot のフィールド分類を再利用する。
- 本 issue は handler を `ConfigurationSnapshot` に含めないため、単独では `Configuration` を置き換えられない。handler bag の扱いは `0110` の event API、`audioDevice` の扱いは `0102` の範囲である。`0110` (完了 2026-10-07) / `0120` (完了 2026-10-06) により、actor の中で接続から event / statistics の処理までを `Configuration` なしで完結させられる形は成立している。RPC は `0109` (完了 2026-09-30) でこの形が成立している。

## 前提となる issue

- `0102` (完了 2026-09-16): 内部 snapshot の型と変換。フィールド分類を本 issue の設計に再利用する。
- `0110` (完了 2026-10-07): handler を Sendable な event API として提供する。`ConfigurationSnapshot` から handler を除外する前提である。
- `0123` (完了 2026-09-15): 公開 value type への `Sendable` 準拠。公開設定型がそのまま保持する型の前提である。
- `0107` (完了 2026-09-24): consumer package による strict concurrency 検証の基盤。
- `0157` (完了 2026-09-25): `JSONValue` の public 化。metadata / `dataChannels` / `ForwardingFilter.metadata` の表現に使う。

### 順序調整

- `0157` (完了 2026-09-25) の実装で公開 `JSONValue` が存在する。本 issue は `ConfigurationSnapshot` と、`Configuration` からの変換経路で使う変換エラーの設計を扱う。
- `0110` (完了 2026-10-07) / `0120` (完了 2026-10-06) の event / statistics API は実装済みである。`ConfigurationSnapshot` は handler を含めないため、event の購読は `0110` の API を使う。`0120` の statistics API も公開済みであり、actor 内で接続から event / statistics までを `Configuration` なしで扱う形は成立している。
- `0107` は完了しており、`TestConsumers/Swift6Consumer` の consumer package と gate が存在する。完了条件の compile scenario 検証はこの package で行う。

## 変更対象

- `Sora/` の新規ファイル (ファイル名は実装時に `Sora/` の既存の命名に合わせる): `ConfigurationSnapshot`、`ConfigurationSnapshot.ICEServer`、`ConfigurationSnapshot.ForwardingFilter`、`ConfigurationSnapshot.WebRTCConfiguration`、`Configuration` からの `public init(configuration:) throws`
- `Sora/ConnectionConfigurationSnapshot.swift`: `ConfigurationSnapshot` から `ConnectionConfigurationSnapshot` を直接構築する internal init、`JSONValue` の変換エラーの `SoraError.configurationError` への写像、`ConfigurationSnapshotErrorReason` を internal にする整理
- `Sora/JSONValue.swift`: `from(_:)` / `fromDataChannels(_:)` から `SoraError` への写像と `errorReason` 引数を外し、変換エラーをそのまま throw する変更
- `Sora/Sora.swift`: `connect(configurationSnapshot:handler:)` の追加、既存 overload と共通する接続ライフサイクル処理の internal 関数への抽出、既存 overload の維持、doc の更新
- `Sora/MediaChannel.swift`: `ConfigurationSnapshot` から復元した `Configuration` を `MediaChannel.configuration` として返す経路の追加、doc の更新
- `SoraTests/`: 変換の値の凍結、`Sendable` の表明、actor / Task 境界への受け渡し、`MediaChannel.configuration` の復元、変換エラーのテスト (新規ファイル。ファイル名は実装時に `SoraTests` の既存の命名に合わせる)
- `SoraTests/SendableConformanceTests.swift`: `ConfigurationSnapshot` と nested の `ICEServer` / `ForwardingFilter` / `WebRTCConfiguration` の `Sendable` 準拠の表明
- `TestConsumers/Swift6Consumer/Sources/ConsumerCore/`: `ConfigurationSnapshot` の compile scenario (nonisolated な文脈と `@MainActor` の両方)
- `TestConsumers/Swift6Consumer/NegativeChecks/`: `Configuration` を `@Sendable` closure / `Sendable` な stored property へ渡す負例
- `TestConsumers/Swift6Consumer/README.md`: 追加した scenario、公開 closure の表、担当表の更新
- `TestConsumers/Swift6Consumer/ApiBaseline/`: `make api-baseline` による再生成
- `skills/sora-ios-sdk/SKILL.md`: `Sendable` 準拠一覧への `ConfigurationSnapshot` の追加、接続手順と新 overload、`Sora.finish()` の記載、`Configuration` からの変換と復元、handler / `audioDevice` の差の記載
- `CHANGES.md`: `## develop` への `[ADD]` の追記

## スコープ外

- `0109` (完了 2026-09-30) / `0110` (完了 2026-10-07) / `0120` (完了 2026-10-06) の API (RPC / event / statistics) の設計と実装。
- `0153` (完了 2026-10-27) が `Sora.connect` の `webRTCConfiguration` 引数を `WebRTCConfiguration?` にして引数優先の挙動を実装済みである。本 issue は新 overload の追加のみで、既存 overload の引数は変更しない。引数の削除と `Configuration.webRTCConfiguration` との一本化 (後方互換のない変更) は本 issue でも `0153` でも扱わず、必要なら別 issue とする。
- `0058` (open) の async 版 `Sora.connect`。本 issue は同期版の新 overload だけを追加し、async 版は `0058` が扱う。`0058` の async overload は `ConfigurationSnapshot` を引数に取れるようにする。
- 既存 `Configuration` の非推奨化と削除 (後方互換のない変更)。

## 完了条件

- `ConfigurationSnapshot` が追加され、利用者が actor / Task 境界で設定値を渡せること (実測した需要は限定的であり、目的は `0102` の分類を公開 API として明示することにある。「実測: 境界越えの需要」を参照)。
- 公開型名 `ConfigurationSnapshot`、新 overload のラベル `configurationSnapshot`、nested の公開値型の名前を `CHANGES.md` / `skills/sora-ios-sdk/SKILL.md` / API baseline / consumer scenario に反映していること。
- `ConfigurationSnapshot` が handler を含まず、deep Sendable であること。nested の `ICEServer` / `ForwardingFilter` / `WebRTCConfiguration` も deep Sendable であること。
- `Configuration` から `ConfigurationSnapshot` への変換で、metadata / `dataChannels` / codec 別 params / `ForwardingFilter` / WebRTC 設定 / `disconnectCleanupTimeout` の値が失われておらず、`ConfigurationSnapshot` から `Configuration` への復元で `ConfigurationSnapshot` が表す値が同じになること (handler bag は既定値、`audioDevice` は nil。復元した `Configuration` を既存 overload の snapshot 生成へ再投入できることは保証しない)。
- 変換の失敗が `SoraError.configurationError(reason:)` として返り、`SoraError` に case が追加されていないこと。
- 新 overload が `Sora.finish()` の precondition、`ConnectionTask` の登録・終端、handler の呼び出し、event の配送、`Sora` への登録・解除を既存 overload と同じように行うこと。
- `0107` の consumer package へ `ConfigurationSnapshot` の compile scenario を追加し、consumer package の gate (Swift 6 言語モードと warnings-as-errors) により compile できること (strict concurrency は Swift 6 言語モードで complete 相当になるため `SWIFT_STRICT_CONCURRENCY` は設定しない。`0107` の決定)。
- `skills/sora-ios-sdk/SKILL.md` の `Sendable` 準拠一覧に `ConfigurationSnapshot` と nested の公開値型を追加し、接続手順・新 overload・`Sora.finish()` の記載・`Sora.connect(configurationSnapshot:handler:)` の引数 handler の executor 契約・`Configuration` からの変換と復元・handler / `audioDevice` の差を記載していること。
- `TestConsumers/Swift6Consumer/README.md` の scenario / 公開 closure の表 / 担当表を更新していること。
- `SoraTests/SendableConformanceTests.swift` に `ConfigurationSnapshot` と nested の公開値型の `Sendable` 表明と actor / Task 境界への受け渡しを追加していること。
- 公開設定型が無いと困ることを示す consumer package の負例は、脱出する `@Sendable` クロージャへ `Configuration` をキャプチャする形 (`NegativeChecks/core-sendable-capture.swift` が `MediaChannel` で使っている形と同じ)、または利用者自身の `Sendable` 準拠型の stored property へ `Configuration` を格納する形で作れること。`Configuration` を非脱出の文脈 (`@MainActor` で組み立てて `Sora.connect` へ渡す、`actor` のメソッド引数へ渡す、`nonisolated` な async 関数の引数へ渡すなど) で渡す形では診断が出ず負例にならない (実測)。`EXPECT-DIAGNOSTIC` の group 名は推測せず `swiftc -typecheck` の出力から確定する (`TestConsumers/Swift6Consumer/README.md` の負例の追加手順)。
- `ConfigurationSnapshot`・nested の公開値型・`Sora.connect` の新 overload の追加に伴い、同じ変更で `make api-baseline` を実行して `TestConsumers/Swift6Consumer/ApiBaseline/` を再生成し、`make api-check-fresh` が成功すること (API の追加は `make api-check` では検出できず、`api-check-fresh` が検出する。`CODEBASE.md` の規約)。
- 既存の `Configuration` と `Sora.connect` の公開 API が維持されていること。
- `CHANGES.md` に `[ADD]` として追記していること。
- 追加したテストと既存テストがすべて成功すること。

## 解決方法
