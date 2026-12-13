# WebRTC Encoded Transforms 対応のサンプルアプリと E2E テスト

- Priority: Medium
- Created: 2026-08-06
- Completed:
- Model: DeepSeek V4 Flash
- Branch: feature/add-encoded-transforms
- Polished: 2026-12-13
- Deps-Open: 0085, 0086

## 目的

WebRTC Encoded Transforms の利用例をサンプルアプリに追加し、E2E テストで機能の動作確認と回帰防止を実現する。

## 現状

- サンプルアプリ（sora-ios-sdk-samples の SamplesApp / VideoChat）に Encoded Transform のサンプルは存在しない。VideoChat は `VideoChatConfigViewController.swift` の `roleSegmentedControl` で sendonly / recvonly / sendrecv を、`videoCodecSegmentedControl` で `.default` / `.vp8` / `.vp9` / `.av1` / `.h264` / `.h265` を選択できる
- sora-ios-sdk-samples は SDK を `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` の `exactVersion` で固定しており、0086 の API を含むリリースへ更新する必要がある（0160 の実施後は `project.xcproj`）
- E2E テスト（`SoraTests/` 配下のテスト種別ごとのクラスに分割されており、ベースクラスは `SoraTests/E2ETestBase.swift`。`SoraTests/SignalingE2ETests.swift` は 0089 の分割で存在しない）に Encoded Transform のテストは存在しない
- 前提として 0085（webrtc-build パッチ + リリース）と 0086（SDK API 追加）の完了が必要。`Deps-Open` に両方を記載する。0086 で追加される公開 API（送信側: `Configuration.videoFrameTransformer` / `audioFrameTransformer`、受信側: `MediaStream.setVideoFrameTransformer(_:)` / `setAudioFrameTransformer(_:)`）を本 issue の実装で使用する

## 設計方針

### サンプルアプリ（sora-ios-sdk-samples）

- sora-ios-sdk-samples の VideoChat に Encoded Transform のサンプルを追加する。sora-ios-sdk-samples は別リポジトリであり、変更はそのリポジトリで行い、本 issue で管理する（0124 / 0018 と同様の運用）。`Branch:` は sora-ios-sdk 側のブランチ名であり、sora-ios-sdk-samples 側は `feature/add-encoded-transforms-sample` を切る
- 0054（samples に検証用途の機能を足さない）と 0167（samples を VideoChat 1 種類に集約する）の方針に従い、コミットするコードには検証専用の UI・ログ・分岐を追加せず、公開 API の利用例（実装の参考）として追加する。サンプルアプリの動作確認は VideoChat の通常の映像・音声が継続する範囲に限定し、サンプルアプリ側の SEI の有無の確認は実機の一時的なログ出力で行う（E2E テストは SDK API の transform を別途検証する）
- 送信側: `configuration.videoCodec == .h264` のときだけ、H.264 の NAL ユニットを解析して SEI NAL（NAL ユニット種別 6）の user_data_unregistered（payload type 5）を付加し、`setData` の後に `enqueue` する。H.264 以外のコーデックでは transform を設定しない。VideoChat はコーデックを選択できるため、無条件に H.264 として扱うと VP8 / VP9 / AV1 / H.265 のストリームを破損する。sora-python-sdk の E2E テスト（`tests/test_encoded_transform.py`）はフレームデータ末尾に 4 バイトのマーカーを付加する方式であり、SEI 付加の参考にはならないため、SEI の実装は H.264 の NAL ユニットの仕様に従う
- 受信側: `VideoChatRoomViewController.handleUpdateStreams` で `receiverStreams` の各 `MediaStream` に `setVideoFrameTransformer(_:)` / `setAudioFrameTransformer(_:)` を設定する。受信側 transform はフレームを確認した後も必ず `enqueue` する（0086 の契約: enqueue しなかったフレームは失われる）。映像は `frame.mimeType == "video/H264"` のときだけ SEI を解析し、それ以外はそのまま enqueue する。音声はフレームをそのまま enqueue する利用例とし、音声のフレーム改変は E2E テストで扱う
- 送信側の transform は `role` が sendonly / sendrecv のときだけ設定し、受信側は recvonly / sendrecv のときだけ設定する
- H.264 SEI の付加が実際に効いていることは、実機で一時的に受信側 transform から `Logger.debug` を出力して確認し、確認用のコードはコミットしない（CI 対象外）

### E2E テスト

- `SoraTests/EncodedTransformsE2ETests.swift` を新設する。`E2ETestBase` を継承し、0075 の 2 クライアント接続パターンに倣う。0089 の分割方針に従い、テスト種別ごとの新しいクラスファイルとし、既存の `SendonlyE2ETests` / `RecvonlyE2ETests` には追加しない
- `buildChannelId(unique: true)` で一意な channelId を作る（CI の `TEST_CHANNEL_ID_PREFIX` / `TEST_CHANNEL_ID_SUFFIX` を含み、`e2e-test` を含むため Sora サーバーの要件を満たす）
- sendonly を先に接続し、接続完了後に recvonly を接続する。sendonly は `Configuration.videoFrameTransformer` / `audioFrameTransformer` を設定し、接続後に `senderStream` へ DummyVideoCapturer を設定して開始する。recvonly は `MediaChannelHandlers.onAddStream` で受信 `MediaStream` を取得し、`setVideoFrameTransformer(_:)` / `setAudioFrameTransformer(_:)` を設定する
- 受信側 transform は、フレームを確認した後も必ず `enqueue` する（0086 の契約）
- Video: sendonly は `videoCodec = .h264` + DummyVideoCapturer とし、送信 transform で SEI NAL の user_data_unregistered に連番を格納して付加し、`setData` の後に `enqueue` する。recvonly の transform で SEI NAL の存在と連番を確認する
- Audio: sendonly は DummyAudioDevice（0068 の方式）で音声を送信し、送信 transform でフレームデータ末尾に固定マーカーと連番を格納した 4 バイトを付加する。recvonly の transform で末尾 4 バイトを確認してから除去し、`enqueue` する。先頭バイトを書き換えると Opus の TOC を壊すため、先頭への付加は行わない
- sendonly / recvonly の DummyAudioDevice には `playoutHandler: { _, _ in }` を指定し、AVAudioSession と音声ハードウェアに触れない（Simulator CI で実行するため。`SendonlyE2ETests.testSendonlyDummyAudio` と同じ）
- 送信 transform の連番は `NSLock` などで排他したカウンタから採番する（0086 の契約: closure が捕捉する状態の排他は利用者の責任）
- 受信側 transform がビデオ・オーディオそれぞれ 1 回以上呼ばれることを expectation で待ち、0 回の場合は失敗させる。複数フレーム（例: 10 フレーム以上）を受信してから、連番の重複が無いことを確認する
- 受信は SFU 経由であり、ネットワークの再順序・欠落の影響を受け得るため、E2E では重複が無いことだけを確認し、欠番・逆順は許容する。順序保証そのものは libwebrtc の変換パイプラインの契約であり、0085 の設計方針に基づく（E2E の対象外）
- H.264 の Simulator 可否: 実装の最初に Simulator で H.264 エンコード可否を実測し、結果を本 issue に記録する。利用できる場合は上記の SEI で検証する。利用できない場合は、E2E のビデオを VP8 のフレームデータ末尾への 4 バイトマーカー付加（受信側で確認・除去）に切り替え、transform の動作と重複なしを検証する。サンプルアプリ側の H.264 SEI の確認は実機の一時的なログ出力で行い、E2E テストの完了条件には含めない（E2E テスト自身は、H.264 が利用できる場合に SEI を検証する）
- 接続・切断は 0075 と同様に expectation で待ち、失敗時も両チャンネルを切断して後始末する。切断は `E2ETestBase.disconnectAndVerify` を使う
- sendonly と recvonly の両方に同じ `videoCodec` を設定し、`initialCameraEnabled = false` で物理カメラを起動しない

### ドキュメント

- `CHANGES.md` の `## develop` の `### misc` に E2E テスト追加のエントリを追加する（issue 番号は書かない。担当者行を含め、shiguredo-changelog に従う）
- sora-ios-sdk-samples の `CHANGES.md` の `## develop` に `[ADD]` エントリを追加する（0018 / 0124 と同じ扱い。担当者行を含める）
- sora-ios-sdk-samples の `README.md` の SDK バージョン表記を、0086 の API を含むリリースに更新する（0124 と同じ）

## 変更対象ファイル

- `SoraTests/EncodedTransformsE2ETests.swift`（新規）
- `CHANGES.md`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/VideoChat/VideoChatConfigViewController.swift`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/VideoChat/VideoChatRoomViewController.swift`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp.xcodeproj/project.pbxproj`（0160 の実施後は `project.xcproj`）
- `sora-ios-sdk-samples/README.md`
- `sora-ios-sdk-samples/CHANGES.md`

## Sora サーバー要件

- 同一チャンネルへの sendonly と recvonly の同時接続を受け付けること
- H.264 と VP8 の送受信をサポートすること（H.264 は Simulator で利用できない場合があるため、VP8 も必要）
- Opus の送受信をサポートすること
- `e2e-test` を含む channelId を拒否しないこと
- `metadata.access_token` による認証を受け入れること（0075 と同じ）

## 完了条件

- VideoChat に Encoded Transform のサンプル（送信側の H.264 SEI 付加と受信側の transform 設定例）が追加され、H.264 以外のコーデックでは transform を設定しないこと。受信側はフレームを enqueue すること
- サンプルアプリの完了条件は、VideoChat の sendrecv / sendonly / recvonly で Encoded Transform を設定した接続が成功し、通常の映像・音声が継続すること。検証専用の UI・ログ・分岐を追加しないこと
- サンプルアプリ側の H.264 SEI の付加は、実機の一時的なログ出力で確認し、確認用のコードを残さないこと（CI 対象外）
- E2E テスト（ビデオ・オーディオ）が追加され、通ること。H.264 が Simulator で利用できない場合は、VP8 の末尾マーカー方式でビデオの transform を検証し、その旨を本 issue に記録すること
- E2E で受信側 transform の連番に重複が無いこと。欠番・逆順は許容する（SFU / ネットワークの影響）。順序保証は libwebrtc の変換パイプラインの契約であり、E2E の対象外とする
- `CHANGES.md`（`### misc`）と sora-ios-sdk-samples の `CHANGES.md` にエントリが追加されていること
- sora-ios-sdk-samples の SDK 依存と README のバージョン表記が、0086 の API を含むリリースに更新されていること

## 解決方法

（未定）
