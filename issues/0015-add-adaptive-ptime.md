# adaptivePtime に対応する

- Priority: Medium
- Created: 2026-06-03
- Completed:
- Model: Opus 4.8
- Branch: feature/add-adaptive-ptime
- Polished: 2026-12-09

## 目的

音声送信における adaptivePtime（適応的パケット化時間）を設定できるようにする。現行 libwebrtc（`Package.swift` の `libwebrtcVersion`）の iOS 向けヘッダー `RTCRtpEncodingParameters.h` に `@property(nonatomic, assign) BOOL adaptiveAudioPacketTime;` が公開 API として存在することを確認済みである。これを有効化することで音声送信のフレーム長を動的に変更できる。ただし libwebrtc の Audio Network Adaptor は Opus のみ対応するため、効果があるのは Opus 使用時だけである。

## 優先度根拠

Medium とする。libwebrtc 側の API が利用可能であることを確認済みであり、音声品質や帯域効率に関わる機能追加であるため Medium が妥当である。緊急のバグ修正ではないため High ではない。

## 現状

iOS SDK には adaptivePtime を制御する API が存在しない。音声送信トランシーバーは `Sora/PeerChannel.swift` の `PeerChannel.initializeSenderStream(mid:)` 内の `if let audioMid = mid["audio"]` ブロックで構成されているが、`sender.parameters.encodings` の `adaptiveAudioPacketTime` を設定する処理がない。

映像向けには `degradationPreference` を `sender.parameters` 経由で設定するパターンが確立している（`PeerChannel.initializeSenderStream(mid:)` 内の `videoTransceiver.sender.parameters` の取得・書き戻し処理）。音声向けも同様のパターンで実装できるが、`degradationPreference` が `Optional` 値であるのに対し、`adaptivePtimeEnabled` は `Bool` 値であるため、ガードの書き方が異なる（`if let` でなく `if snapshot.adaptivePtimeEnabled { ... }` となる）。`PeerChannel` は `Configuration` を保持せず、接続開始時に写し取った `ConnectionConfigurationSnapshot` を `let snapshot` として保持する。そのため、フラグは `ConnectionConfigurationSnapshot` にも追加する必要がある。

## 設計方針

1. `Sora/Configuration.swift` に `public var adaptivePtimeEnabled: Bool = false` を追加する（既存の `bypassVoiceProcessing: Bool = false` 等のパターンに倣う）。デフォルト `false` で後方互換を維持する。`Configuration.init` のシグネチャは変更しない。doc comment には、接続開始時の snapshot に写し取られて接続中の動的変更には対応しないこと、送信側ロールでのみ有効であること、adaptivePtime が libwebrtc の Audio Network Adaptor を通じて Opus でのみ有効であることを記載する。
2. `Sora/ConnectionConfigurationSnapshot.swift` に `let adaptivePtimeEnabled: Bool` を追加し、`init(configuration:)` で `configuration.adaptivePtimeEnabled` を写す（`bypassVoiceProcessing` と同じメディア設定の並び）。`PeerChannel` は `Configuration` ではなく `ConnectionConfigurationSnapshot` を `let snapshot` として保持するため、この追加がないと `PeerChannel` から値を参照できない。
3. `PeerChannel.initializeSenderStream(mid:)` の `if let audioMid = mid["audio"]` ブロック末尾に、`snapshot.adaptivePtimeEnabled` が `true` の場合の処理を追加する。映像向け `degradationPreference` パターンと同様に `let parameters = audioTransceiver.sender.parameters` でコピーを取得し、各 `encoding` の `adaptiveAudioPacketTime` を `true` に設定して `audioTransceiver.sender.parameters = parameters` と書き戻す。libwebrtc の Objective-C API では `parameters` プロパティはアクセスのたびにコピーを返すため、書き戻しは必須である（書き戻さないと変更が無視されるがエラーにもならない）。`encodings` が空配列の場合は設定対象がないためループが空振りする（エラーにはしない）。`snapshot.audioCodec` が `.default` または `.opus` の場合だけ設定し、`.pcmu` の場合は設定しない。`audioEnabled = false` の場合でも、前述のコーデック条件を満たしていれば `sender.parameters.encodings` に要素があるときに `adaptiveAudioPacketTime` が `true` に設定されるが、音声トラックが存在しないため実際には影響がなく正常動作として許容する。`initializeSenderStream(mid:)` の直後に `PeerChannel.updateSenderOfferEncodings()` が呼ばれるが、`updateOfferEncodings(_:)`（`RTCRtpSender` の extension）は `parameters` のコピーに対して rid が一致した encoding の `isActive` / `maxBitrate` などを変更するだけで、`adaptiveAudioPacketTime` には触れない。コピーには設定済みの `adaptiveAudioPacketTime` が含まれるため、書き戻されても上書きされない。
4. `PeerChannel.initializeSenderStream(mid:)` は `PeerChannel.createAnswer(isSender:offer:constraints:initialOffer:mid:generation:handler:)` 内の `if isSender { if initialOffer { ... } }` ブロックからのみ呼ばれるため、受信専用ロールではこの関数自体が呼ばれず、`adaptivePtimeEnabled` の設定処理も実行されない。これは意図した動作である。

## テスト方針

`Configuration.adaptivePtimeEnabled` のデフォルト値（`false`）を後方互換の確認としてユニットテストで検証する:

- `makeTestURL()` で得た URL を使い、`Configuration(urlCandidates: [url], channelId: "test", role: .sendonly)` で生成したインスタンスの `adaptivePtimeEnabled` が `false` であること。

`PeerChannel` は `Configuration` ではなく `ConnectionConfigurationSnapshot` を保持するため、`Configuration.adaptivePtimeEnabled` が snapshot に写し取られることを `SoraTests/ConnectionConfigurationSnapshotTests.swift` に追加する。既存の `testSnapshotCopiesDisconnectCleanupTimeout` に倣い、`adaptivePtimeEnabled = true` に設定した `Configuration` から snapshot を生成して `snapshot.adaptivePtimeEnabled` が `true` であることを確認する。

`PeerChannel.initializeSenderStream(mid:)` の sender 反映を単体テストで再現するには接続状態の組み立てが必要なため、反映の確認は実機・シミュレータでの結合テストで行う。

テストの追加先は既存の `SoraTests/ConfigurationTests.swift` と `SoraTests/ConnectionConfigurationSnapshotTests.swift` に追記すること（`ConfigurationTests` は `makeTestURL()` と `Configuration(urlCandidates:channelId:role:)`、`ConnectionConfigurationSnapshotTests` は `makeConfiguration()` と `testSnapshotCopiesDisconnectCleanupTimeout` の使い方に倣う）。

## 完了条件

- `Configuration` に `public var adaptivePtimeEnabled: Bool = false` プロパティが追加されること。
- `Configuration.adaptivePtimeEnabled` の doc comment に、接続開始時の snapshot に写し取られて接続中の動的変更には対応しないこと、送信側ロールでのみ有効であること、adaptivePtime が Opus でのみ有効であることが記載されていること。
- `ConnectionConfigurationSnapshot` に `adaptivePtimeEnabled` が追加され、`Configuration.adaptivePtimeEnabled` が写し取られること。
- `PeerChannel.initializeSenderStream(mid:)` が `snapshot.adaptivePtimeEnabled` を参照していること。
- `adaptivePtimeEnabled` が `true` かつ `audioCodec` が `.default` または `.opus` の場合、音声送信トランシーバーの `sender.parameters.encodings` 各エンコーディングの `adaptiveAudioPacketTime` が `true` に設定されること。
- `audioCodec` が `.pcmu` の場合、`adaptiveAudioPacketTime` を設定しないこと。
- `adaptivePtimeEnabled` が `false`（デフォルト）の場合、既存の挙動が変更されていないこと（後方互換）。
- テスト方針に記載したユニットテストが通ること。
- `CODEBASE.md` の手順に従い、Xcode 26.6 / iphoneos26.5 で `make consumer-build SCHEME=ConsumerCore` と `make api-baseline` を実行し、`TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` / `iphoneos26.5.info.txt` を再生成して `make api-check-fresh` が成功すること。baseline の差分に `Configuration.adaptivePtimeEnabled` の追加が含まれることを確認する。
- `skills/sora-ios-sdk/SKILL.md` の音声プロパティ表に `adaptivePtimeEnabled` を追加し、Opus のみ有効であることを記載すること。
- `CHANGES.md` の `develop` セクションに以下の形式で追記すること（担当者行は変更内容より 2 文字分インデントを下げた `- @voluntas`）:

```
- [ADD] `Configuration.adaptivePtimeEnabled` を追加して音声送信の adaptivePtime を設定できるようにする
  - @voluntas
```

## 解決方法
