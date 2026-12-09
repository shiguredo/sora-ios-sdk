# WrapperVideoEncoderFactory を接続単位インスタンスにして simulcastEnabled のグローバル状態を解消する

- Priority: Low
- Created: 2026-06-03
- Completed:
- Model: Opus 4.8
- Branch: feature/refactor-singleton-usage-review
- Polished: 2026-12-09
- Updated: 2026-08-27
- Deps-Closed: 0102, 0185

## 目的

`WrapperVideoEncoderFactory.simulcastEnabled` がグローバル状態として共有されており、複数接続が並行して存在するときにサイマルキャスト設定が混線し得る。`NativePeerChannelFactory` は既に接続単位のインスタンスとして扱われているため、エンコーダーファクトリーも接続単位に持たせ、グローバル状態を解消する。

本 issue のスコープは `WrapperVideoEncoderFactory.simulcastEnabled` の混線解消のみとする。`CameraVideoCapturer`・`Logger.shared`・`Sora.shared` の共有静的状態は本 issue のスコープ外とする。

`simulcastEnabled` の read / write のデータ競合は `0185` が `NSLock` で解消済みである。本 issue はその排他を維持したまま、シングルトン共有による設定の混線だけを解消する。

## 優先度根拠

- 複数接続が並行するユースケースで `simulcastEnabled` が上書きされるリスクがあるが、単一接続の通常利用では問題が顕在化しない。
- `NativePeerChannelFactory` 自体は既に接続単位インスタンス化されており、残る影響範囲は `simulcastEnabled` の一変数に限られる。急ぐ必要がないため Low とする。
- `simulcastEnabled` のデータ競合は `0185` (2026-10-02 完了) で解消済みであり、本 issue に残るのは複数接続間の設定の混線だけである。
- 現在の simulcast E2E は shared state の混線を避けるため、同一プロセス内の全接続で `simulcastEnabled = true` に統一しており、異なる設定の並行利用は検証できていない。

## 現状

`Sora/NativePeerChannelFactory.swift` の `WrapperVideoEncoderFactory` は `static let shared` のシングルトンで `simulcastEnabled` を可変プロパティとして保持している。`simulcastEnabled` の get / set は `0185` で `NSLock` により排他されており、データ競合は解消済みである。本 issue が扱うのは、シングルトンを複数接続で共有することによる設定の混線である。

`NativePeerChannelFactory.init(bypassVoiceProcessing:audioDevice:audioSessionUsage:audioSessionCoordinator:)` は、custom `RTCAudioDevice` を利用する経路と通常の `RTCAudioDeviceModule` を利用する経路の両方で、このシングルトンを `RTCPeerConnectionFactory` の `encoderFactory:` 引数に渡す。

`Sora/PeerChannel.swift` の `PeerChannel.connect(handler:)` と `PeerChannel.handleSignalingOverWebSocket(_:)` は、接続開始時と `type: offer` 受信時にこのグローバル状態を書き換える。接続開始時に書き込む値は `0102` で snapshot 化された `snapshot.simulcastEnabled` である。

`PeerChannel.connect(handler:)` には次の TODO コメントが存在する。

```swift
// TODO(zztkm): WrapperVideoEncoderFactory は type: offer メッセージを受け取ったときに
// 設定されるので、ここでの設定は不要かもしれない
```

この TODO が示すとおり、接続開始時の設定は `type: offer` 受信時の設定と二重になっている可能性がある。実装前に要否を確認し、不要であれば接続開始時の設定も削除する。

`SoraTests/SimulcastE2ETests.swift` の `testSimulcastDummyVideo` は同一プロセスで複数接続を作るが、shared state の混線を避けるため全接続で `simulcastEnabled = true` に統一しており、その理由をコメントに書いている。設定値 `true` はサイマルキャストの検証自体に必要な値でもあるため、コメントの削除と設定値の変更を混同しない。

`SoraTests/ConcurrencyStressTests.swift` の `testVideoEncoderFactorySimulcastEnabledReadWriteRace` は `WrapperVideoEncoderFactory.shared` を直接使って `simulcastEnabled` の読み書きを交差させている。`static let shared` を削除するとこのテストはコンパイルできないため、テストの改修も本 issue に含める。

## 設計方針

**`WrapperVideoEncoderFactory` を接続単位インスタンスにする**:

- `NativePeerChannelFactory` に `private let videoEncoderFactory: WrapperVideoEncoderFactory` を追加し、`init(bypassVoiceProcessing:audioDevice:audioSessionUsage:audioSessionCoordinator:)` 内で `WrapperVideoEncoderFactory()` をインスタンス化する。
- custom `RTCAudioDevice` と通常の `RTCAudioDeviceModule` の両方の初期化経路へ、同じ接続単位の `videoEncoderFactory` を渡す。
- `NativePeerChannelFactory.init(bypassVoiceProcessing:audioDevice:audioSessionUsage:audioSessionCoordinator:)` のコーデックログも `videoEncoderFactory.supportedCodecs()` を使用する。
- `NativePeerChannelFactory` に `var simulcastEnabled: Bool` を forwarding プロパティとして追加し、`videoEncoderFactory.simulcastEnabled` への委譲とする。
- `PeerChannel.connect(handler:)` と `PeerChannel.handleSignalingOverWebSocket(_:)` の shared 参照を `nativePeerChannelFactory.simulcastEnabled` への設定に変更する。
- `WrapperVideoEncoderFactory.shared` への参照がなくなった時点で `static let shared` 宣言を削除する。
- `WrapperVideoEncoderFactory` のクラスコメントを接続単位インスタンスの実態に合わせて更新する。`0185` が追加した「可変状態は `simulcastEnabled` だけで、その読み書きは lock が排他する」という根拠は残す。
- `SoraTests/ConcurrencyStressTests.swift` の `testVideoEncoderFactorySimulcastEnabledReadWriteRace` は、`WrapperVideoEncoderFactory.shared` ではなくテスト内で生成した `WrapperVideoEncoderFactory()` を使う。singleton 前提のコメントと `defer` による値の復元を削除し、lock の排他を検証する目的は変えない。

**スレッドセーフ性**:

`simulcastEnabled` の read / write は `0185` が `NSLock` で排他しており、この排他を維持する。接続単位インスタンスにしても、`type: offer` 受信時の書き込みが残る限り libwebrtc のスレッドからの読み取りとの競合は解消しないため、lock を削除したり、初期化後に値を不変にしたりしない。`type: offer` 受信時の上書きは `CHANGES.md` の 2024.3.0 の `[FIX]` (`type: offer` の `simulcast` の値が反映されない不具合への対応) で追加された挙動であり、削除すると同じ不具合に戻る。

`NativePeerChannelFactory` に追加する forwarding の `simulcastEnabled` は、`videoEncoderFactory.simulcastEnabled` の lock 付き get / set へ委譲するだけで、新しい排他機構を追加しない。`NativePeerChannelFactory` 自身は `@unchecked Sendable` のままとし、追加する `let videoEncoderFactory` は `init` 後に再代入しない。

`WrapperVideoEncoderFactory` の `@unchecked Sendable` は残す。根拠コメントは、WebRTC の non-Sendable object を保持することに加えて、`simulcastEnabled` の読み書きが lock で排他されることを日本語で記載する (`0185` の記載を維持する)。

**接続開始時の TODO 調査**:

`type: offer` 受信時の設定だけで `simulcastEnabled` が正しく機能するかを確認し、接続開始時の設定が冗長であれば削除する。接続開始時の設定は `NativePeerChannelFactory` の生成後、`PeerChannel.startConnection` と `createClientOfferSDP` より前に実行されるため、接続単位の `videoEncoderFactory` に対して行う。`NativePeerChannelFactory.createClientOfferSDP` が一時 PeerConnection を生成する時点と、`type: offer` 受信後に `createAndSendAnswer` が PeerConnection を生成する時点のどちらで encoder factory の選択が必要かを確認し、判断根拠を `## 解決方法` に記載する。

**本 issue のスコープ外**:

- `CameraVideoCapturer` の共有状態は `0103` (2026-09-16 完了)、`Logger.shared` は `0106` (2026-09-18 完了)、`Sora.shared` は `0111` (2026-11-20 完了) で扱い済みであり、本 issue では扱わない。
- 接続状態の owner は `0100` (2026-09-08 完了)、接続設定の snapshot は `0102` (2026-09-16 完了) で扱い済みである。`0102` の完了により `PeerChannel.connect` は `snapshot.simulcastEnabled` を読む。
- `simulcastEnabled` のデータ競合の排他は `0185` (2026-10-02 完了) で扱い済みであり、本 issue では排他方式を変更しない。
- WebRTC C API への移行は `0070` で扱う。`0026` を先行する場合は接続単位の ownership を移行後も維持し、`0070` が先行する場合は C bridge に global mutable flag を再導入しない。

## 変更対象

- `Sora/NativePeerChannelFactory.swift`: `WrapperVideoEncoderFactory` の `static let shared` の削除、`NativePeerChannelFactory` への `private let videoEncoderFactory` と forwarding の `simulcastEnabled` の追加、コーデックログの参照先の変更、クラスコメントの更新
- `Sora/PeerChannel.swift`: `WrapperVideoEncoderFactory.shared.simulcastEnabled` の 2 箇所を `nativePeerChannelFactory.simulcastEnabled` へ変更し、`connect(handler:)` の TODO を調査結果に合わせて削除する
- `SoraTests/ConcurrencyStressTests.swift`: `testVideoEncoderFactorySimulcastEnabledReadWriteRace` を `WrapperVideoEncoderFactory.shared` から接続単位の `WrapperVideoEncoderFactory()` へ変更し、singleton 前提のコメントと `defer` を削除する
- `SoraTests/SimulcastE2ETests.swift`: shared state を理由にしたコメントを削除し、`simulcastEnabled` の異なる 2 接続を同一プロセスで同時に接続維持する E2E を追加する
- `CHANGES.md`: `## develop` の主リストへの `[UPDATE]` の追記

## テスト方針

モック・スタブは使用しない。

- `SoraTests/SimulcastE2ETests` に、`simulcastEnabled` の異なる 2 接続を同一プロセス内で同時に接続維持するテストを追加する。既存の `testSimulcastDummyVideo` の接続順 (直列接続) と検証内容は変えない。ここでの「並行」は接続処理の同時実行ではなく、異なる設定の接続が同時に存在することを指す。
- `SimulcastE2ETests` の「全接続で `simulcastEnabled = true` に統一する」という shared state を理由にしたコメントを削除する。設定値 `true` はサイマルキャストの検証に必要な値であり、コメントの削除と設定値の変更を混同しない。
- `SoraTests/ConcurrencyStressTests` の `testVideoEncoderFactorySimulcastEnabledReadWriteRace` が、接続単位の `WrapperVideoEncoderFactory()` を使って成功すること。
- 既存の全テストがパスすること (`xcodebuild` でテストを実行)。
- 単一接続での通常の映像送受信 (サイマルキャストあり・なし両方) が引き続き正常に動作することを実機または Simulator で手動確認すること。

## 完了条件

- `WrapperVideoEncoderFactory` が `NativePeerChannelFactory` 内で接続単位インスタンスとして保持され、`static let shared` が削除されていること。
- `PeerChannel` から `WrapperVideoEncoderFactory.shared` への直接参照がなくなっていること。
- `PeerChannel.connect(handler:)` の TODO を調査し、判断根拠を `## 解決方法` に記載していること。不要であれば接続開始時の設定を削除していること。
- `0185` が追加した `simulcastEnabled` の `NSLock` による排他が維持され、接続単位化によって排他が失われていないこと。`type: offer` 受信時の書き込みを残すため、値を初期化後不変にしていないこと。
- `WrapperVideoEncoderFactory` のクラスコメントが接続単位インスタンスの実態を反映し、`@unchecked Sendable` を残す場合は全 mutable state の同期根拠が明記されていること。
- `simulcastEnabled` の異なる 2 接続を同一プロセスで同時に接続維持する E2E が成功し、`SimulcastE2ETests` の shared state を理由にしたコメントが削除されていること。
- `SoraTests/ConcurrencyStressTests.swift` の `testVideoEncoderFactorySimulcastEnabledReadWriteRace` が `WrapperVideoEncoderFactory.shared` を使わずに成功すること。
- 既存の全テストがパスすること。
- 単一接続での映像送受信の挙動が変わらないこと。
- `CHANGES.md` の `## develop` の主リストに `[UPDATE]` として以下を追記すること (利用者に見える挙動が変わる主リストの `[UPDATE]` とする。`### misc` は利用者影響が無いリファクタなどに使われている):
  ```
  - [UPDATE] WrapperVideoEncoderFactory を接続単位インスタンスにして simulcastEnabled のグローバル状態を解消する
    - @voluntas
  ```

## 解決方法
