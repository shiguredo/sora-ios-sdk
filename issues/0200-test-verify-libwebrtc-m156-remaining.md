# libwebrtc m156 更新後の残りの実機確認を行う

- Created: 2026-11-12
- Completed:
- Branch: feature/update-libwebrtc-m156-verification
- Polished: 2026-12-17

## 目的

libwebrtc を m156.8078.5.1 に更新する 0194 は 2026.5.0 でリリース済みで、2026.5.1 が現行のリリースである。ただし、m156 の変更で影響し得る次の項目が実機で未確認のまま残っている。これらを確認し、結果を記録する。

- re-offer で受信コーデックが変わったときのデコード継続とキーフレーム要求
- 音声品質 (AEC / AGC / 遅延)
- Simulcast の送信パラメーターと帯域制限時の挙動

## 現状

0194 では次を確認済みである。

- `Package.swift`、`Sora/PackageInfo.swift`、`README.md`、`skills/sora-ios-sdk/SKILL.md`、`CHANGES.md`、`THIRD_PARTY_LICENSES.md` の更新
- CI の Build / E2E / Consumer Test の成功
- 録音インジケーター (プライバシーインジケーター) の消灯 / 点灯
- VP8 / VP9 / AV1 / H.264 / H.265 の 5 コーデックの送受信
- ステレオ出力の聴感 (iOS 実機 / ヘッドホン)
- スポットライト切り替え時の `re-offer` / `re-answer`、映像継続、キーフレーム要求なし、ICE の connected 維持

次の項目は未確認である。

- re-offer で受信コーデックが変わった場合のデコード継続とキーフレーム要求
- 音声品質 (AEC / AGC / 遅延)
- Simulcast の送信パラメーター (answer の 3 層 rid と `sender.parameters` の `degradationPreference` / `networkPriority`)
- Simulcast の帯域制限時の挙動

ステレオ入力は 0009 が pending のため対象外とする。

## 確認方法

### 1. re-offer で受信コーデックが変わる場合

- 送信側は `role = .sendonly` にし、片方を `Configuration.videoCodec = .vp8`、もう片方を `.vp9` にして同じチャンネルに接続する。どちらも音声を有効にして、スポットライトのフォーカスが音量で切り替わるようにする
- 受信側は `role = .recvonly`、`Configuration.videoCodec = .default` のままにし、`Configuration.isSpotlightEnabled = true` でスポットライト接続する
- 受信側をスポットライトで接続し、VP9 の送信者から VP8 の送信者へフォーカスを切り替える。フォーカスは Sora が送信者の音量で自動的に切り替えるため、音声を出す送信者を VP9 から VP8 に入れ替える
- `Configuration.mediaChannelHandlers.onReceiveSignalingJSON` で `type: re-offer` のシグナリングを受信し、SDP の video セクションのコーデックが切り替わることを確認する
- `getStats` の `inbound-rtp` 映像で、切り替え前後も `framesDecoded` が増え続け、`pliCount` が急増せず、`freezeCount` / `totalFreezesDuration` が増えないことを確認する
- 受信する `mid` が切り替わる場合は、統計は `mid` ごとに確認する

### 2. 音声品質 (AEC / AGC / 遅延)

- `audioStereoOutputEnabled = false`、`bypassVoiceProcessing = false` の既定の Voice Processing 経路で確認する
- 送信側の端末を接続完了後に `Sora` のインスタンスの `setAudioMode(_:options:)` に `.voiceChat(output: .speaker)` を渡してスピーカー出力にする
- AEC: 送信側のスピーカーから受信側の音を出し、同じ端末のマイクで拾わせる。受信側の端末で、自分の声が送信側を経由して遅れて返ってこないこと、エコーやハウリングが起きないことを確認する
- AGC: 小さい声、普通の声、大きい声で話し、受信側の音量が極端に変わらず、大きい声で割れないことを確認する。必要なら `getStats` の `audioLevel` と `totalAudioEnergy` を記録する
- 遅延: 会話して不自然な間合いにならないことを確認する。`getStats` の `jitterBufferDelay` / `jitterBufferEmittedCount` と `roundTripTime` を記録する。ループバックで測る場合は往復時間を 2 で割る
- 出力経路 (内蔵スピーカー / 受話口 / Bluetooth HFP / A2DP) を記録する

### 3. Simulcast の送信パラメーターと帯域制限時の挙動

- `Configuration.simulcastEnabled = true`、`role = .sendrecv`、映像有効で接続する
- `Configuration.webRTCConfiguration.degradationPreference` に値を設定し、Sora サーバーの `simulcast_encodings` に `networkPriority` を含める。Sora ドキュメントでは `networkPriority` は Chrome でしか利用できないと記載されているため、iOS クライアントへ offer されるかは Sora サーバーの実装を確認し、offer されない場合は `networkPriority` を除いた結果を記録する
- `Configuration.mediaChannelHandlers.onReceiveSignalingJSON` で `type: answer` のシグナリングを受信し、SDP の video セクションに 3 層の rid (`r0` / `r1` / `r2`) が含まれることを確認する
- `degradationPreference` / `networkPriority` が `sender.parameters` に残ることを確認する。SDK の公開 API では `sender.parameters` を取得できないため、`Sora.logLevel = .debug` にして `PeerChannel.initializeSenderStream(mid:)` と `RTCRtpSender.updateOfferEncodings(_:)` のデバッグログ (`sender.parameters => ...` と `networkPriority: ...`) を確認するか、`RTCRtpSender.parameters` を確認するテストで検証する
- `SoraTests/SimulcastE2ETests.swift` のテストが成功することを確認する (0194 の E2E で確認済みだが再実行する)
- Network Link Conditioner や Sora 側の帯域制限で帯域を絞り、レイヤーが落ちても切断せず、映像が継続することを確認する
- `getStats` の `qualityLimitationReason` / `qualityLimitationDurations` を記録する

## 完了条件

- 上の 3 項目を実機で確認し、結果と検証環境を「解決方法」に記録していること
- コーデック変更では、re-offer の SDP で受信コーデックが変わり、映像が継続し、`pliCount` が急増しないことを確認していること
- 音声品質では、AEC / AGC / 遅延に問題がないことを確認していること
- Simulcast では、answer の SDP に 3 層の rid が含まれ、`sender.parameters` に `degradationPreference` / `networkPriority` が残り、帯域制限でレイヤーが落ちても切断せず、映像が継続することを確認していること
- 確認できなかった項目がある場合は、その理由と代替の確認方法を記録していること
- 確認の結果コード変更が必要になった場合は、別 issue を作成していること

## 解決方法

実機確認の結果をここに記録する。
