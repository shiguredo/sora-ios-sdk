# AudioOutput が期待通りに機能しているか確認する

- Priority: Low
- Created: 2026-06-06
- Completed:
- Model: Sonnet 4.6
- Branch: feature/investigate-audiooutput-behavior
- Polished: 2026-12-10

## 概要

`AudioOutput` の設定（スピーカー出力またはデフォルト出力）が実際に機能しているかを実機で確認し、期待するスピーカーの定義を明確にする。本 issue は調査までを範囲とし、コードやドキュメントの変更は行わない。

## 背景

`AudioOutput` enum は `Sora/AudioMode.swift` に定義され、`AudioMode.default(category:output:)` と `AudioMode.voiceChat(output:)` の関連値として、`Sora/Sora.swift` の `setAudioMode` で使用される。`AudioMode.videoChat` は `AudioOutput` を持たないが、`AVAudioSession.Mode.videoChat` が `AVAudioSession.CategoryOptions.defaultToSpeaker` を自動適用するため、スピーカー出力になる（Apple の `videoChat` のドキュメント）。

`AudioOutput` には `.default`（端末のデフォルト出力）と `.speaker`（スピーカー出力）が定義されているが、実際にこの設定が有効に機能しているかが未確認。また「スピーカー」が具体的に何を指しているのかも不明確な部分がある。

現行実装の `setAudioMode` における `.speaker` の扱いは次のとおりである。

- `AudioMode.default(category:output:)` に `.speaker` を渡した場合: スピーカー向けの追加処理は `.defaultToSpeaker` カテゴリオプションの追加だけで、`overrideOutputAudioPort` は呼ばない
- `AudioMode.voiceChat(output: .speaker)`: `.defaultToSpeaker` オプションに加えて `overrideOutputAudioPort(.speaker)` を呼ぶ
- `output: .default`: `.defaultToSpeaker` を付けない。現在のカテゴリが `playAndRecord` のときだけ、設定前に `overrideOutputAudioPort(.none)` で出力経路をリセットする。`AudioMode.voiceChat(output: .default)` は設定後にも `overrideOutputAudioPort(.none)` を呼ぶ

`.defaultToSpeaker` は `AVAudioSession.Category.playAndRecord` でのみ設定できるオプションであり、`AudioMode.default(category:output:)` に `.playback` など対応しないカテゴリを渡した場合、`setCategory` がエラーになるか、オプションが無視される可能性がある。現行実装はカテゴリの対応を事前に検証せずに `.defaultToSpeaker` を追加するため、この場合の `setAudioMode` の戻り値と出力経路を確認する必要がある。また `setAudioMode` の既定の `options` は `[.allowBluetooth, .allowBluetoothA2DP, .allowAirPlay]` であり、`.playback` では `.allowAirPlay` を明示できないなど、カテゴリによっては `options` 自体が非対応になる。`.speaker` の効果を切り分けるときは、`options` をカテゴリに適合する値にした条件も確認する。

このため「スピーカーが `AVAudioSession` における `overrideOutputAudioPort(.speaker)` に相当する」という理解は現行実装と一致しない。`AudioOutput.default` のドキュメントコメントは「デフォルト。端末の状態に依存します。」とあるが、`.speaker` との挙動の違いは明確ではない。

Apple の一次資料では、`.defaultToSpeaker` は「内蔵スピーカーへ常にルーティングし、ヘッドホンや Bluetooth ヘッドホンを使用中でもスピーカーのままにする。ルート変更や割り込みではリセットされず、カテゴリ変更だけがリセットする」とされている。`overrideOutputAudioPort(.speaker)` は「`playAndRecord` カテゴリで、他の設定にかかわらず内蔵スピーカーとマイクへルーティングする。現在のルートが変わるか、再度 `.none` を呼ぶまで有効」とされている。この違いを期待値として、実測結果を解釈する。

接続時は `AudioSessionCoordinator` が共有 `RTCAudioSessionConfiguration` のカテゴリを `playAndRecord` に差し替えることがある。`setAudioMode` の前のカテゴリ・オプションを記録し、接続時の状態が結果に影響していないか確認する。

## 確認内容

- `AudioMode.default(category: .playAndRecord, output:)` と `AudioMode.voiceChat(output:)` のそれぞれで、`.default` と `.speaker` を切り替えたときに出力先が変わるか確認する。`.default(category:)` は `.playAndRecord` を主対象とし、`.playback` など `.defaultToSpeaker` に対応しないカテゴリも確認する
- 「スピーカー」が何を指すのかを確認する。`.defaultToSpeaker` と `overrideOutputAudioPort(.speaker)` のそれぞれが、どのカテゴリ・どの出力経路（内蔵スピーカー、受話口、有線ヘッドホン、Bluetooth HFP、Bluetooth A2DP）で有効かを分類する
- iPhone / iPad 双方で挙動を確認する。iPad には受話口がないため、`.default` の出力が iPhone とどう異なるかも記録する
- イヤホン接続時（有線・Bluetooth）の挙動も確認する。イヤホン接続中に `.speaker` を指定した場合、内蔵スピーカーへ戻るのかイヤホンのままかを記録する。Bluetooth は HFP と A2DP を分けて確認する
- `.default` と `.speaker` の切り替えは両方向で確認する。`.videoChat` や `.voiceChat(.speaker)` の後から `.default` / `.speaker` へ切り替えた場合も、前の状態が残らないか確認する
- `.videoChat` は `AudioOutput` を持たないが、`AVAudioSession.Mode.videoChat` によるスピーカー出力が実際に成立するか参考として確認する
- `setAudioMode` の既定の `options` がカテゴリに非対応な場合があるため、`.speaker` の効果と `options` の非対応を切り分ける。必要なら `options` を空またはカテゴリに適合する値にして再確認する

## 確認方法

実機で確認する。シミュレータは実際の出力経路を持たないため使わない。モックやスタブも使わない。

### 接続と設定の前提

- `Sora.setAudioMode` は接続完了後に呼ぶ。`Sora.connect` の完了ハンドラで `mediaChannel` が非 `nil`、`error` が `nil` であることを確認した後、`Sora.shared.setAudioMode` を呼ぶ
- 接続条件は次のとおり固定し、結果と一緒に記録する
  - SDK のバージョン（`Sora/PackageInfo.swift` の `SDKInfo.version` と `WebRTCInfo.version`）と libwebrtc のバージョン（`Package.swift` の `libwebrtcVersion`）
  - 端末種別、iOS / iPadOS のバージョン、アプリのビルド
  - `Configuration.role`（`recvonly` / `sendrecv`）、`audioEnabled`、`audioCodec`、`audioStereoOutputEnabled`、`bypassVoiceProcessing`
  - `audioStereoOutputEnabled` は既定の `false` を基本とし、`true` の場合は別条件として記録する。`setAudioMode(.voiceChat)` でモノラルへ戻る場合があるため
  - `bypassVoiceProcessing` は既定の `false` を基本とし、`true` の場合は別条件として記録する
  - Sora のテスト用接続環境（接続先 URL とチャネル ID の実値は記録しない）と、受信音声を再生できる状態にすること
  - `setAudioMode` に渡す `options`（既定値のままか、明示したか）
- 受信音声を再生できるよう、`recvonly` または `sendrecv` で接続し、別クライアントから音声を送信する。`sendonly` は受信音声を再生しないため使わない
- 出力経路は `AVAudioSession.sharedInstance().currentRoute.outputs`（または `RTCAudioSession.sharedInstance().currentRoute.outputs`）で取得し、各出力の `portType`（`AVAudioSession.Port` の raw value）と `portName` を記録する。`SoraAudioRouteSnapshot` は `SoraEventKind.audioRouteChanged` の `previousRoute` としてのみ公開されるため、現在のルートは `currentRoute` から取得する
- 経路変更の通知は `Sora.shared.handlers.onChangeAudioRoute` または `Sora.shared.subscribeEvents` の `.audioRouteChanged` で確認する。`.routeConfigurationChange` は配送されないため、通知の有無だけに依存せず、`setAudioMode` の前後で `currentRoute` を直接読む
- `setAudioMode` の前後で、`AVAudioSession` の `category`、`mode`、`categoryOptions`、`currentRoute.outputs` と、直前の `AudioMode`、`setAudioMode` に渡した `options`、`Result` を記録する。失敗した場合は `Error` の内容も記録する

### 確認する組み合わせ

各端末で、次の組み合わせを確認する。遷移の順序も記録する。

- `AudioMode.default(category: .playAndRecord, output: .default)` → `.speaker` → `.default`
- `AudioMode.default(category: .playback, output: .default)` → `.speaker` → `.default`（`.default` と `.speaker` の両方で、`options` を既定値にした場合と、カテゴリに適合する値にした場合を確認する）
- `AudioMode.voiceChat(output: .default)` → `.speaker` → `.default`
- `AudioMode.videoChat` → `AudioMode.default(category: .playAndRecord, output: .default)` → `.speaker`
- 各組み合わせを、イヤホン未接続 / 有線ヘッドホン / Bluetooth HFP / Bluetooth A2DP の状態で確認する
- iPhone と iPad のそれぞれで、`recvonly` と `sendrecv` の両方を確認する

### 一次資料に基づく期待値

- `.defaultToSpeaker`: `playAndRecord` カテゴリでのみ設定できる。内蔵スピーカーへ常にルーティングし、ヘッドホンや Bluetooth ヘッドホンを使用中でもスピーカーのままになる。ルート変更や割り込みではリセットされず、カテゴリ変更だけがリセットする
- `overrideOutputAudioPort(.speaker)`: `playAndRecord` カテゴリで、他の設定にかかわらず内蔵スピーカーとマイクへルーティングする。現在のルートが変わるか、再度 `.none` を呼ぶまで有効
- `AVAudioSession.Mode.videoChat`: Bluetooth HFP を許可するオプションと `defaultToSpeaker` を自動適用する
- `AVAudioSession.Mode.voiceChat`: Bluetooth HFP を許可するオプションを自動適用する。`defaultToSpeaker` は自動適用しない

実測が期待値と異なる場合は、その条件と差分を記録する。期待値どおりでも、SDK の `AudioOutput` として利用者が期待する挙動と一致するかを別に判断する。

## 完了条件

- `AudioMode.default(category: .playAndRecord, output:)` と `AudioMode.voiceChat(output:)` で `.default` / `.speaker` を切り替えたときの出力経路の変化が、iPhone / iPad のそれぞれとイヤホン未接続 / 有線ヘッドホン / Bluetooth HFP / Bluetooth A2DP の条件、および `recvonly` と `sendrecv` のそれぞれで確認され、端末種別、OS、SDK のバージョン、libwebrtc のバージョン、接続条件（`role`、`audioEnabled`、`audioCodec`、`audioStereoOutputEnabled`、`bypassVoiceProcessing`）、`category`、`mode`、`categoryOptions`、`setAudioMode` に渡した `options` と `Result`（失敗時は `Error` の内容を含む）、`portType`、`portName`、遷移順とともに `## 解決方法` に記録されている
- `.defaultToSpeaker` と `overrideOutputAudioPort(.speaker)` のそれぞれが有効になるカテゴリと出力経路、および `.playback` など対応しないカテゴリで `.speaker` を指定した場合の `setAudioMode` の戻り値と出力経路が、`options` の条件とともに記録されている
- 「スピーカー」の定義（内蔵スピーカーを指すのか、受話口とどう区別するのか、有効になるカテゴリ・出力経路の条件）が確定し、`## 解決方法` に記録されている
- `.videoChat` のスピーカー出力が実測でも成立するか、`AudioOutput` を持たないモードとしての位置づけとともに記録されている
- 機能しない条件がある場合、その条件（カテゴリ、端末、イヤホン接続状態、遷移順、`options`）と、`AudioOutput` の API 定義を見直すべきか、ドキュメントで制約を明記すれば足りるかの判断が記録されている
- 本 issue ではコード・ドキュメントの変更を行わない。変更が必要と判明した場合は、その内容を本 issue に記録し、別 issue の起票は本 issue の完了後に判断する

## 根拠

`AudioOutput` は SDK の公開 API として提供されているが、動作が保証されていない状態は利用者に誤解を与える。動作しない場合は修正または API の削除・変更を検討する必要があり、その判断材料を本 issue で揃える。

## 解決方法
