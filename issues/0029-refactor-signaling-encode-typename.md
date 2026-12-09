# Signaling メッセージのエンコード処理を typeName() に統一する

- Priority: Medium
- Created: 2026-06-03
- Completed:
- Model: Opus 4.8
- Branch: feature/refactor-signaling-encode-typename
- Polished: 2026-12-09

## 目的

`Signaling` のエンコード処理（`encode(to:)`）で type フィールドの文字列を生成する方法が統一されていない。`.reAnswer` のみ `typeName()` を使い、それ以外は `MessageType.<case>.rawValue` を使っている。`MessageType.reAnswer.rawValue` は "reAnswer"（camelCase）であり、wire 形式の "re-answer"（kebab-case）とは異なるため、誤って `.reAnswer` を `MessageType.reAnswer.rawValue` に置き換えた場合にワイヤーフォーマットが壊れる。記述の不統一を `typeName()` に一本化してこのリスクを排除する。

## 優先度根拠

- 過去のフォーマット修正で `.reAnswer` の type エンコードが `typeName()` から `MessageType.reAnswer.rawValue` に置き換えられ、wire 形式が "reAnswer" になる変更が入った履歴がある（後に誤りとして戻された）。再発防止の観点で単なる整理以上の価値がある。
- 一方で機能追加やユーザー影響のある現行バグではないため High ではなく Medium とする。

## 現状

`Signaling.typeName()` は各 case の wire 形式文字列を返す。`reOffer` → "re-offer"、`reAnswer` → "re-answer" のように kebab-case を明示的に返す。

`Signaling` の `Codable` 準拠の `encode(to:)` は以下の case を処理しており、`.reAnswer` のみ `typeName()` を使い、それ以外は `MessageType.<case>.rawValue` を使っている（type フィールドのエンコード行のみ抜粋。`message.encode(to: encoder)` の行は省略）。

```swift
// Sora/Signaling.swift の `encode(to:)` 内（変更対象箇所）
case .connect(let message):
  try container.encode(MessageType.connect.rawValue, forKey: .type)  // ← typeName() に変更
case .offer(let message):
  try container.encode(MessageType.offer.rawValue, forKey: .type)    // ← typeName() に変更
case .answer(let message):
  try container.encode(MessageType.answer.rawValue, forKey: .type)   // ← typeName() に変更
case .candidate(let message):
  try container.encode(MessageType.candidate.rawValue, forKey: .type) // ← typeName() に変更
case .update(let message):
  try container.encode(MessageType.update.rawValue, forKey: .type)   // ← typeName() に変更
case .reAnswer(let message):
  try container.encode(typeName(), forKey: .type)                    // ← 変更なし（既に typeName()）
case .pong:
  try container.encode(MessageType.pong.rawValue, forKey: .type)     // ← typeName() に変更
case .disconnect(let message):
  try container.encode(MessageType.disconnect.rawValue, forKey: .type) // ← typeName() に変更
default:
  throw SoraError.invalidSignalingMessage                            // ← 変更なし
```

`enum MessageType` は `encode(to:)` でのみ参照されており、デコード処理（`Signaling` の `Codable` 準拠の `init(from:)`）では文字列リテラルで直接 switch しているため `MessageType` を使用していない。

`default` ブランチで throw されるケース（`.notify`/`.ping`/`.push`/`.reOffer`/`.switched`/`.redirect`/`.close` 等）はサーバーがクライアントへ送信するものであり、クライアントがエンコードする必要はない。クライアントは re-offer / re-answer のうち `.reOffer` を送信せず、`.reAnswer` のみを送信する（`.reAnswer` は `encode(to:)` の個別 case で処理する）。この非対称性は現行実装のとおりであり、本 issue では `default` ブランチを変更しない。

## 設計方針

- `encode(to:)` 内の `.connect` / `.offer` / `.answer` / `.candidate` / `.update` / `.pong` / `.disconnect` の各 case の `MessageType.<case>.rawValue` を `typeName()` に置き換える。`.reAnswer` は既に `typeName()` を使っているため変更不要。
- ワイヤー上に出力される type 文字列の値は変更しない。`encode(to:)` で実際に使用されている 7 case については `typeName()` 返値と `MessageType.<case>.rawValue` が一致することを確認済み（connect="connect", offer="offer", answer="answer", candidate="candidate", update="update", pong="pong", disconnect="disconnect"）。なお `MessageType.reAnswer.rawValue` は "reAnswer"（camelCase）であるのに対し `typeName()` は "re-answer"（kebab-case）を返す——この不一致こそが本 issue のリスクの核心であり、`typeName()` への統一で解消される。
- `encode(to:)` の置き換え後、`MessageType` はコードベース全体で完全に未使用になるため、`enum MessageType` を削除する。デコード側は文字列リテラルで直接 switch しており `MessageType` に依存していない。

## テスト方針

モック・スタブは使用しない。

- 既存の全テストがパスすること（Xcode の `Sora-Package` scheme でテストを実行する。CI は `.github/workflows/e2e-test.yml` で `xcodebuild build-for-testing -scheme Sora-Package` の後に `xcodebuild test-without-building` を実行している）。
- `Signaling` の `encode(to:)` の type フィールドを検証する既存テストは無いため、`JSONEncoder` でエンコードした `type` が変更前後で各 case とも同じであることを確認すること。少なくとも `.reAnswer` が "re-answer"（kebab-case）のままであることを確認する。`.reOffer` はクライアントから送信しないため encode の確認対象外とする。

## 完了条件

- `encode(to:)` 内で type 文字列の生成がすべて `typeName()` に統一されていること（`.connect` / `.offer` / `.answer` / `.candidate` / `.update` / `.pong` / `.disconnect` の 7 case を変更）。
- エンコード結果の type 文字列が変更前後で完全に一致すること（特に `re-answer` の kebab-case）。
- `enum MessageType` が削除されていること。
- 既存のテストがすべて通ること。
- `CHANGES.md` の `## develop` セクションの `### misc` に以下を追記すること（`### misc` セクションが存在しない場合は新設すること）:
  ```
  - [UPDATE] Signaling エンコード処理の type フィールド生成を typeName() に統一する
    - @voluntas
  ```

## 解決方法
