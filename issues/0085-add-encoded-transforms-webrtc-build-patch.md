# WebRTC Encoded Transforms 対応の libwebrtc パッチとリリース

- Priority: Medium
- Created: 2026-08-06
- Completed:
- Model: DeepSeek V4 Flash
- Branch: feature/add-encoded-transforms-webrtc-build-patch
- Polished: 2026-12-12

## 進行ステータス

本 issue の実装対象は shiguredo-webrtc-build リポジトリであり、sora-ios-sdk のコード変更を含まない。`Branch:` は shiguredo-webrtc-build 側で切る。sora-ios-sdk の `/auto-resolve` の対象外とし、`Polished:` は磨き上げ完了の記録として扱う。

## 目的

WebRTC Encoded Transforms を iOS SDK から利用できるようにするため、shiguredo-webrtc-build に Encoded Transform の ObjC API を追加するパッチを実装し、WebRTC.xcframework をリリースする。

## 現状

以下は 2026-12-12 時点の sora-ios-sdk の `Package.swift` が参照する libwebrtc m156.8078.5.1（ branch-heads/8078 ）と、shiguredo-webrtc-build master の `VERSION` の `WEBRTC_VERSION` が参照する m159.8154.1（ branch-heads/8154 ）、および 0205 が予定する m160.8195.0.1（ branch-heads/8195 ）で確認した内容である。0084 の調査対象は m150.7871 だったが、ここに挙げる API の有無は m156 / m159 / m160 でも同じである。パッチの対象は実装着手時点の `VERSION` とし、0205 の完了後は m160.8195.0.1 を対象にする。

- libwebrtc ネイティブ C++ には `FrameTransformerInterface` / `TransformableFrameInterface` / `TransformableVideoFrameInterface` / `TransformableAudioFrameInterface` / `TransformedFrameCallback` が存在する（ `api/frame_transformer_interface.h` ）
- `api/rtp_sender_interface.h` の `RtpSenderInterface` に `SetFrameTransformer()` と `GenerateKeyFrame(rids)`、`api/rtp_receiver_interface.h` の `RtpReceiverInterface` に `SetFrameTransformer()` が存在する
- 一方、iOS ObjC API（ `sdk/objc/` ）には Encoded Transforms のブリッジが存在しない（ `RTCRtpSender.h` / `RTCRtpReceiver.h` に `frameTransformer` はなく、`RTCEncodedVideoFrame` / `RTCEncodedAudioFrame` / `RTCFrameTransformer` は存在しない）。upstream の最新版（ main ）でも追加されていないため、パッチでの追加が必要である
- sora-ios-sdk は WebRTC.xcframework を GitHub Releases から取得している（ `Package.swift` の `binaryTarget` ）
- `h265_ios.patch` が ObjC API を追加するパッチの参考実装となる（ `sdk/objc/` に新規ファイル + `sdk/BUILD.gn` に sources / common_objc_headers 追加）
- 関連する方針として `0070`（ WebRTC.xcframework から libwebrtc_c.xcframework への移行、open / High ）がある。移行完了後は ObjC パッチが不要になり、webrtc-rs の C API 経由になる（ sora-rust-sdk の `issues/closed/0106-add-webrtc-encoded-transform.md` で webrtc-rs 0.152 系に FrameTransformer の C ラッパーと Rust API が追加済み）。0070 は 2026-12-12 時点で Phase 0 前であり、Phase 0 の着手はユーザー指示で行う方針である。本 issue は現行 WebRTC.xcframework 向けの暫定対応として実施し、0070 の進行次第で本 issue を再評価する
- `0205`（ libwebrtc を m160.8195.0.1 に更新する、open ）が完了すると sora-ios-sdk の libwebrtc は m160 になる。0205 の完了後に本 issue を実装する場合は m160 向けにパッチを作成し、0205 より先に実装する場合はその時点の `VERSION`（ 2026-12-12 時点では m159 ）向けにパッチとリリースを行ったうえで、0205 の完了後に m160 向けへ rebase して再リリースする

## 設計方針

- sora-python-sdk の C++ 実装（ `src/sora_frame_transformer.h` ）を ObjC に移植する
- `h265_ios.patch` と同方式でパッチ（ `patches/encoded_transform_ios.patch` ）を追加し、 `run.py` の `PATCHES` に登録する
- sora-rust-sdk の設計方針（ `sora-rust-sdk/issues/closed/0106-add-webrtc-encoded-transform.md` ）を参照する:
  - コールバックは webrtc-rs の「関数ポインタ構造体 + `Box<dyn Trait>` の user_data」パターン（ `VideoEncoderEncodedImageCallback` と同型）に相当する方式とし、ObjC ではデリゲートパターンで実現する
  - バックプレッシャーは持たない。ObjC 層はフレームをキューに積まず、libwebrtc が呼び出したスレッド上でデリゲートを同期呼び出しする。同一ストリーム内の順序は libwebrtc の呼び出し順で保たれるが、アプリが別スレッドへディスパッチする場合はアプリ側で順序と重複防止を保証する。ドロップの判断はアプリに委ね、ObjC 層では行わない
  - 変換後のフレームは元の順序を保ち、重複なく返す（ MDN の「Using WebRTC Encoded Transforms」にも明記されている: https://developer.mozilla.org/en-US/docs/Web/API/WebRTC_API/Using_Encoded_Transforms ）

### 追加する ObjC API（ビデオ・オーディオ両対応）

- `RTCFrameTransformer`: 具象クラス + デリゲートプロトコル（ `RTCFrameTransformerDelegate` ）
  - `initWithKind:delegate:` で処理対象のフレーム種別（ `RTCFrameTransformerKindVideo` / `RTCFrameTransformerKindAudio` ）とデリゲートを指定
  - 1 つの `RTCFrameTransformer` は 1 つの sender / receiver にだけ設定する。シミュラカストの SSRC は同一 sender 内として扱い、複数の sender / receiver で共有しない（共有すると `Transform()` が並行に呼ばれ得るため）。この契約を doc コメントに明記する
  - デリゲートプロトコル `RTCFrameTransformerDelegate` の `frameTransformer:didReceiveVideoFrame:` / `frameTransformer:didReceiveAudioFrame:` でフレームを受け取り、 `RTCFrameTransformer` の `enqueueVideoFrame:` / `enqueueAudioFrame:` でストリームに戻す
  - 内部に C++ `FrameTransformerInterface` の実装（ `ObjCFrameTransformer` ）を保持
  - Audio は `RegisterTransformedFrameCallback`（ default ）、Video は `RegisterTransformedFrameSinkCallback`（ SSRC ごと ）の両方を実装
  - Video の enqueue はフレームの SSRC に対応する `TransformedFrameCallback` へ返し、Audio の enqueue は default callback へ返す
  - 破棄時は登録済みの `TransformedFrameCallback` に対して `StartShortCircuiting` を呼び、以後のフレームを変換なしで直接パイプラインに戻す
  - `Transform()` は libwebrtc の内部スレッドから呼ばれる。送信側はエンコーダーまたは RTP sender のワーカースレッド、受信側はネットワークスレッドであり、正確なスレッドは送受信とメディア種別で異なる。コールバックはそのスレッド上で直接呼び出すため、アプリ側で必要なディスパッチを行う（ doc コメントに明記 ）
  - `GetData` はネイティブ所有バッファのため、ObjC 側にはコピーして渡す（ UAF 回避 ）。`setData:` で差し替えたデータは enqueue 時に C++ の `SetData` へ渡す
  - デリゲートは弱参照で保持し、解放済みの場合はフレームをそのままパイプラインに戻す（映像・音声が止まらないようにする）
  - 送信側はシミュラカストの rid ごとにフレームが届くため、 `RTCEncodedVideoFrame` に rid を含める
- `RTCEncodedVideoFrame`: `TransformableVideoFrameInterface` のラップ（ data / setData: / payloadType / ssrc / timestamp / mimeType / isKeyFrame / rid / width / height ）。`data` はネイティブ所有バッファのコピーを返し、`setData:` で差し替えたデータを enqueue 時に `SetData` で C++ フレームへ反映する。timestamp は非推奨の `GetTimestamp` ではなく `GetRtpTimestampInfo` から取得し、`RtpTimestampWithOffset` / `RtpTimestampWithoutOffset` のどちらかを区別できる形で公開する（ sora-rust-sdk の設計方針（ 0106 ）も「非推奨の API は wrap しない」としている）。width / height は `Metadata()` の `GetWidth()` / `GetHeight()` から取得する
- `RTCEncodedAudioFrame`: `TransformableAudioFrameInterface` のラップ（ data / setData: / payloadType / ssrc / timestamp / mimeType / contributingSources / sequenceNumber / audioLevel ）。`data` と `setData:` の扱いは `RTCEncodedVideoFrame` と同じで、timestamp の取得元と区別の扱いも同じとする
- `RTCEncodedVideoFrame` / `RTCEncodedAudioFrame` は C++ フレームの `unique_ptr` を保持し、`enqueueVideoFrame:` / `enqueueAudioFrame:` に渡すまで有効とする。enqueue 後は所有権が libwebrtc に移るため、フレームを再利用しない。デリゲートが別スレッドへディスパッチして enqueue する場合は、フレームオブジェクトを enqueue まで保持する
- `RTCRtpSender.frameTransformer` プロパティ + `- (BOOL)generateKeyFrameForRids:(NSArray<NSString *> *)rids;`。ネイティブの `GenerateKeyFrame(rids)` が返す `RTCError` が OK 以外の場合は NO を返し、エラー内容をログに出力する
- `RTCRtpReceiver.frameTransformer` プロパティ
- `RTCRtpSender.frameTransformer` / `RTCRtpReceiver.frameTransformer` は `strong` プロパティとし、設定中は transform を保持する
- `RTCRtpSender.frameTransformer` / `RTCRtpReceiver.frameTransformer` は `nullable` とし、nil を設定した場合は既存の transform を `StartShortCircuiting` でバイパス化して解除する。解除した `RTCFrameTransformer` は再利用せず、再度設定する場合は新しいインスタンスを作る。libwebrtc の受信側の `SetDepacketizerToDecoderFrameTransformer` には null を受け付けない経路（ `RTC_DCHECK(frame_transformer)` ）があるため、`SetFrameTransformer(nullptr)` を直接呼ばない
- `RTCRtpSender.frameTransformer` の setter は signaling thread、`RTCRtpReceiver.frameTransformer` の setter は network thread で実行する必要がある。ObjC 側で必要なスレッドへディスパッチするか、呼び出しスレッドの契約を doc コメントに明記する。`generateKeyFrameForRids:` も signaling thread で実行する

### 初版で公開しないもの

- `direction` / ビデオの `frameId` / `spatialIndex` / `temporalIndex` などのメタデータ、オーディオの `receiveTime` は公開しない（必要な要望が出たら別途追加する）
- 受信側キーフレーム要求（ `sendKeyFrameRequest` ）は提供しない。ネイティブ API が存在せず、Sora は SFU でありキーフレーム要求はサーバー側の自動 PLI / FIR で管理される（ 0084 で確定済み ）

## 完了条件

- 上記 ObjC API を追加したパッチ（ `patches/encoded_transform_ios.patch` ）が shiguredo-webrtc-build リポジトリに作成され、 `run.py` の `PATCHES` に登録されていること。登録先は WebRTC.xcframework.zip を生成する `ios_sdk` を含むこと（ `ios` / `macos_arm64` など他の対象への登録は、`h265_ios.patch` が登録されている対象を参考に判断する ）
- パッチは実装着手時点の shiguredo-webrtc-build の `VERSION` が参照する libwebrtc に適用でき、`ios_sdk` 向けにビルドして WebRTC.xcframework.zip が生成されること（ 2026-12-12 時点の master の `VERSION` は `WEBRTC_VERSION=159.8154.1`、`WEBRTC_BUILD_VERSION=159.8154.1.0`。0205 の完了後は m160.8195.0.1 を対象にする ）
- WebRTC.xcframework.zip が shiguredo-webrtc-build の GitHub Releases にアップロードされていること
- shiguredo-webrtc-build の規約に従い、`patches/README.md` と CHANGES.md（ webrtc-build 側）に変更内容が追記されていること
- パッチ適用後の `ios_sdk` ビルドで、追加した ObjC クラス・プロトコル・プロパティ・メソッドのヘッダと実装が WebRTC.xcframework に含まれ、ObjC からコンパイル・リンクできること（ビデオ・オーディオの実際の送受信による動作確認は、0086 の組み込み後の 0087 で行う。本 issue の完了はパッチとリリースまでとし、SDK 側の実装を待たない）

## 解決方法

（未定）
