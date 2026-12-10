# iOS SDK 用 DevTools を作成する

- Priority: Medium
- Created: 2026-06-06
- Completed:
- Model: Sonnet 4.6
- Branch: feature/add-devtools
- Polished: 2026-12-10

## 目的

iOS SDK の開発・デバッグを支援する検証ツール (DevTools) を作成する。接続状態・統計情報・シグナリングメッセージなどを可視化・操作できるようにし、SDK が提供する主要な機能を確認できるものとする。

## 背景

- SDK は `Sora.subscribeEvents` / `MediaChannel.subscribeEvents` で接続・ストリーム・DataChannel・受信シグナリングのイベントを取得でき、`MediaChannel.getStats` で統計情報も取得できる。ただし、それらを GUI で可視化・操作するツールはなく、確認のたびにアプリへコードを書くかログを読む必要があり、デバッグ・動作確認に手間がかかる
- `sora-ios-sdk-samples` に検証用の機能を足し続けるのは望ましくない。samples は機能を軽く試したり実装の参考にするためのサンプルであり、検証のためにあるものではない
- Sora には開発者向けの `sora-devtools` (Web) があり、クライアント側にも同等のデバッグ手段があることで問題の切り分けがしやすくなる

## 実装方針

- `sora-ios-sdk-devtools` リポジトリを新設し、検証ツールをそこへ集約する（既存のリポジトリは存在しない）。`Branch:` は新設する `sora-ios-sdk-devtools` で切るブランチ名であり、sora-ios-sdk 本体と sora-ios-sdk-samples のコードは変更しない
- SDK 本体には検証用途のコードを入れない。samples にも検証機能を足さない
- `sora-ios-sdk` を SwiftPM のローカルパッケージとして参照し、`develop` ブランチをチェックアウトした `sora-ios-sdk` をそのまま使ってビルドできる構成にする
- 基本コンセプトは `sora-devtools` (Web) と揃える。ただし、sora-devtools (Web) の全機能を一度に揃えるのではなく、初版は「作成するもの」に挙げた 7 サンプルの機能、接続中の操作、接続情報を対象とし、それ以外の検証項目は検証のたびに追加していく
- 受信シグナリングは `MediaChannel.onReceiveSignalingJSON`、統計情報は `MediaChannel.getStats` から取得する
- 送信シグナリングと ICE 接続状態は、`Sora.logLevel` を `.debug` にして `Logger.shared.onOutputHandler` で受け取る `LogType.signalingChannel` / `LogType.peerChannel` のデバッグログから取得する。ICE 候補は送受信のシグナリング JSON の `candidate` から取得する
- これらの取得のために SDK 本体へ API を追加しない

## 提供候補機能

- `getStats` 結果の構造化・表示
- シグナリングメッセージのログ表示（送受信の JSON を閲覧できる）
- 接続パラメーター（`Configuration` の内容）の確認
- ICE 接続状態・候補の確認

## 作成するもの

- `sora-ios-sdk-samples` の SamplesApp が提供する次の既存サンプルをマージした検証ツールを作成する
  - VideoChatSample
  - SimulcastSample
  - SpotlightSample
  - DataChannelSample
  - DecoStreamingSample
  - ScreenCastSample
  - RPCSample
- 接続中の操作を行えるようにする
  - 接続 / 切断
  - 映像のソフトミュート / ハードミュート / アンミュート
  - 音声のソフトミュート / ハードミュート / アンミュート
  - データチャネルメッセージの送受信（送信したメッセージと受信したメッセージの履歴表示を含む）
- 接続情報を表示できるようにする
  - connection_id
  - 受信ストリームごとの受信映像の解像度（`getStats` の inbound-rtp の `frameWidth` / `frameHeight`）
  - 受信ストリームごとの受信音声のレベル（`getStats` の inbound-rtp の `audioLevel`）
- 追加する検証項目は、sora-ios-sdk-samples の実装（ビットレート指定や音声・映像ミュートボタンなど）を踏襲する

## 完了条件

- `sora-ios-sdk-devtools` リポジトリが新設され、`develop` ブランチをチェックアウトした `sora-ios-sdk` を SwiftPM のローカルパッケージとして参照してビルドできること
- 検証ツールで接続 / 切断、映像・音声のソフトミュート / ハードミュート / アンミュート、データチャネルメッセージの送受信（履歴表示を含む）が行えること
- VideoChatSample / SimulcastSample / SpotlightSample / DataChannelSample / DecoStreamingSample / ScreenCastSample / RPCSample が提供する機能を DevTools から実行できること
- 接続情報として connection_id を表示でき、受信ストリームごとに受信映像の解像度と受信音声のレベルを表示できること
- SDK 本体に検証用途のコードが追加されておらず、sora-ios-sdk-samples に新規の検証機能が追加されていないこと
