# WebRTC Encoded Transforms 対応の Sora iOS SDK API 追加

- Priority: Medium
- Created: 2026-08-06
- Completed:
- Model: DeepSeek V4 Flash
- Branch: feature/add-encoded-transforms-sdk-api
- Polished: 2026-12-12
- Deps-Open: 0085

## 目的

WebRTC Encoded Transforms を Sora iOS SDK の公開 API として提供し、エンドツーエンド暗号化・フレーム改変（SEI 付加等）・送信側のキーフレーム制御（ `generateKeyFrame` ）をアプリケーション側から実現できるようにする。

## 現状

- `Configuration`（ `Sora/Configuration.swift` ）にフレーム変換のフックは存在しない
- `PeerChannel` は transceiver 経由で sender を操作している。送信初期化は `Sora/PeerChannel.swift` の `initializeSenderStream(mid:)` で行い、`nativeChannel.transceivers` を mid で検索して `audioTransceiver.sender` / `videoTransceiver.sender` に track を設定している
- 受信ストリームは `RTCPeerConnectionDelegate` の `peerConnection(_:didAdd:)` で `BasicMediaStream` として追加され、`MediaChannelHandlers.onAddStream`（ `Sora/MediaChannel.swift` ）でアプリケーションへ通知される。`nativeChannel.receivers` は `finishConnecting()`（ `Sora/PeerChannel.swift` ）のデバッグログでのみ参照されている
- `onAddStream` は受信ストリームだけでなく、`initializeSenderStream(mid:)` が `add(stream:)` で追加するパブリッシャーストリームにも配送される。`skills/sora-ios-sdk/SKILL.md` の sendrecv の例も `stream.streamId != config.publisherStreamId` で受信ストリームを判別している
- 前提として 0085（webrtc-build パッチ + リリース）の完了が必要。0085 の ObjC API（ `RTCFrameTransformer` / `RTCFrameTransformerDelegate` / `RTCEncodedVideoFrame` / `RTCEncodedAudioFrame` / `RTCRtpSender.frameTransformer` / `RTCRtpReceiver.frameTransformer` / `RTCRtpSender.generateKeyFrameForRids:` ）を前提とし、フレームデータの差し替え（SetData 相当）が 0085 の ObjC API に含まれることを前提とする
- 0085 と同様、本 issue は現行 WebRTC.xcframework 向けの暫定対応である。0070（WebRTC.xcframework から libwebrtc_c.xcframework への完全移行、open）の進行次第で再評価する。新規の公開 API に raw WebRTC 型（ `RTCRtpSender` / `RTCRtpReceiver` / 0085 の ObjC 型など）を露出しない（0057 と同じ方針）

## 設計方針

sora-python-sdk の API 設計を移植する（ビデオ・オーディオ両対応）。

- 送信側: `Configuration` に `videoFrameTransformer` / `audioFrameTransformer` を追加して接続時に設定する
- 受信側: トラックではなく、アプリケーションが `MediaChannelHandlers.onAddStream` で受け取る `MediaStream` に対して設定する（sora-python-sdk の `SoraMediaTrack.set_frame_transformer` が `RtpReceiverInterface::SetFrameTransformer` を呼ぶのと同じ対応。`src/sora_track_interface.h` の `SoraMediaTrack::SetFrameTransformer` を参照）
- 送信側キーフレーム要求: 0085 の `RTCRtpSender.generateKeyFrameForRids:` を `MediaChannel.generateKeyFrame(rids:)` として公開する。受信側の `sendKeyFrameRequest` は提供しない
- frame transformer は `ConnectionConfigurationSnapshot`（Sendable、 `Sora/ConnectionConfigurationSnapshot.swift` ）には含めない。`Sora.connect` と `MediaChannel(configuration:)` が `Configuration` の値を `MediaChannel` の designated init（ `init(snapshot:configuration:audioDevice:...)` ）へ snapshot とは別の引数として渡し、designated init から `PeerChannel.init` の引数として引き渡す。`PeerChannel.init` は現行では `audioDevice` ではなく `NativePeerChannelFactory` を受け取るため、「`audioDevice` と同様」ではなく「snapshot に含めず接続開始時に 1 回だけ読む」という扱いを 0057 の設計（ `Configuration.videoProcessor` ）に合わせる。0057 は open で未実装のため、現行コードに `videoProcessor` は存在しない
- `MediaChannel` の designated init と `PeerChannel.init` に追加する transformer 引数は既定値 `nil` とし、既存のテストが直接生成する `MediaChannel` / `PeerChannel` を壊さない（ `BasicMediaStream.init` は変更しない）
- コールバックの実行契約は sora-python-sdk と同じ:
  - コールバックは libwebrtc のワーカースレッドから呼ばれる（0085 の doc コメントと同じ契約）。SDK はコールバックの実行キューを切り替えない
  - フレームデータはコピーで渡るため、加工したデータをフレームへ入れ替える
  - コールバックはフレームごとに 1 回だけ呼ばれ、アプリケーションは `enqueue` を 1 回だけ呼ぶ。`enqueue` しなかったフレームはストリームへ戻らず、そのフレームは失われる
  - `enqueue()` 後はフレームの所有権がライブラリに移るため、再利用しない。`enqueue` は任意のスレッドから呼べるが、フレームは `enqueue` まで 1 つの実行経路だけが所有する
  - 同じクロージャーを複数の sender / receiver に設定した場合、呼び出しは並行し得る。クロージャーが捕捉する状態の排他は利用者の責任とする

### アダプタの保持とスレッド契約

- 内部アダプタは sender / receiver ごとに 1 つ作り、0085 の `RTCFrameTransformer` / `RTCFrameTransformerDelegate` を包む。1 つのアダプタを複数の sender / receiver で共有しない（0085 の契約）
- 送信側は `PeerChannel` が `RTCPeerConnection` の世代ごとにアダプタを保持し、`initializeSenderStream(mid:)` で sender に設定する。`createAndSendAnswer` で `nativeChannel` を再生成したときは新しいアダプタを作り、旧世代のアダプタは旧 `RTCPeerConnection` の解放に合わせて short-circuit して解放する。re-offer / update では同じ sender を使い続けるため、同じアダプタを維持する
- 受信側は `BasicMediaStream` がアダプタを保持し、`MediaStream.terminate()`・切断・redirect・`BasicMediaStream` の deinit で short-circuit して解放する
- SDK は `RTCRtpSender.frameTransformer` / `RTCRtpReceiver.frameTransformer` の strong 保持だけに頼らず、アダプタ自身を保持する。保持しないと `RTCFrameTransformer` の破棄で `StartShortCircuiting` が呼ばれ、transform が外れる
- transform の解除は 0085 の `frameTransformer = nil` を使う。`SetFrameTransformer(nullptr)` を直接呼ばない（0085 の受信側の `RTC_DCHECK(frame_transformer)` を踏まないため）
- 0085 は `RTCRtpSender.frameTransformer` の setter を signaling thread、`RTCRtpReceiver.frameTransformer` の setter を network thread で実行する必要があるとしている。`RTCRtpSender.generateKeyFrameForRids:` も signaling thread で実行する。0086 の公開 API は呼び出しスレッドを問わない契約とし、0085 の ObjC setter / メソッドがスレッド契約を吸収しない場合は、SDK 内部で 0085 の要求スレッドへディスパッチする
  - 設定 API は 0085 の setter の完了を待ってから戻る（同期）契約とし、戻った後のフレームは transform の対象になる。非同期にディスパッチして戻ると、戻った直後のフレームが transform されない窓が生まれるため。この同期契約は 0085 の実装時に確認する
  - 呼び出し元が既に 0085 の要求スレッド上にいる場合は、ディスパッチせずにそのまま setter を呼ぶ（同じスレッドへの同期ディスパッチでデッドロックしないため）
  - 送信側は `initializeSenderStream(mid:)` から設定する。`setRemoteDescription` の完了スレッドが signaling thread でない場合は、signaling thread へディスパッチする
  - 受信側は `MediaStream.setVideoFrameTransformer(_:)` / `setAudioFrameTransformer(_:)` の呼び出し元スレッドを問わず、network thread へディスパッチする。`onAddStream` は main thread 以外から呼ばれ得るため、main thread 前提にしない
  - `MediaChannel.generateKeyFrame(rids:)` は 0085 の `generateKeyFrameForRids:` を signaling thread で同期呼び出し、既に signaling thread 上にいる場合はディスパッチしない

### 公開 API

次の型とシグネチャを追加する。raw WebRTC 型は公開しない。フレーム型は所有権の移動が 1 回だけであること、enqueue 型は `enqueue` が任意のスレッドから呼べることを根拠に `@unchecked Sendable` とし、doc コメントで説明する。コールバック型は `@Sendable` とし、`@MainActor` のクラスから設定する場合に MainActor 隔離を継承しないようにする。

```swift
/// エンコード済み映像フレーム
public final class EncodedVideoFrame: @unchecked Sendable {
  public var data: Data { get }
  public func setData(_ data: Data)
  public var payloadType: UInt8 { get }
  public var ssrc: UInt32 { get }
  public var mimeType: String { get }
  public var isKeyFrame: Bool { get }
  public var rid: String? { get }
  public var width: Int? { get }
  public var height: Int? { get }
  // timestamp は 0085 の timestamp 関連プロパティをそのまま公開する
}

/// エンコード済み音声フレーム
public final class EncodedAudioFrame: @unchecked Sendable {
  public var data: Data { get }
  public func setData(_ data: Data)
  public var payloadType: UInt8 { get }
  public var ssrc: UInt32 { get }
  public var mimeType: String { get }
  public var contributingSources: [UInt32] { get }
  public var sequenceNumber: UInt16? { get }
  public var audioLevel: UInt8? { get }
  // timestamp は 0085 の timestamp 関連プロパティをそのまま公開する
}

/// enqueue 手段
public final class EncodedVideoFrameEnqueuer: @unchecked Sendable {
  public func enqueue(_ frame: EncodedVideoFrame)
}
public final class EncodedAudioFrameEnqueuer: @unchecked Sendable {
  public func enqueue(_ frame: EncodedAudioFrame)
}

public typealias VideoFrameTransformer =
  @Sendable (EncodedVideoFrame, EncodedVideoFrameEnqueuer) -> Void
public typealias AudioFrameTransformer =
  @Sendable (EncodedAudioFrame, EncodedAudioFrameEnqueuer) -> Void
```

- 既存の `Configuration` に `videoFrameTransformer: VideoFrameTransformer?` / `audioFrameTransformer: AudioFrameTransformer?` を追加する。既定値は `nil` とし、接続開始時に 1 回だけ読み、接続後の変更は反映しない
- 既存の `MediaStream` に `setVideoFrameTransformer(_:)` / `setAudioFrameTransformer(_:)` を追加する。1 メソッドに kind を渡す案は採らない（ビデオとオーディオでフレーム型と enqueue 型が異なるため）
  - 呼び出し時点で `nativeChannel.receivers` から対象 track の `RTCRtpReceiver` を特定し、設定する。track の同一性は `trackId` で判定し、オブジェクトの同一性には依存しない
  - 受信トラックを持たない `MediaStream`（ `initializeSenderStream(mid:)` が追加するパブリッシャーストリームなど）では何もせず、警告ログを出す。`nil` を設定すると transform を解除し、以後のフレームは変換せずに流す
  - 設定するたびに新しい内部アダプタを作り、以前のアダプタは解放する（0085 の破棄時の `StartShortCircuiting` に従う）。`MediaStream.terminate()` でも同じ後始末を行う。`terminate()` からの解除も、下記の受信側 setter と同じスレッド契約に従い、解除の完了を待ってからアダプタを解放する
  - `enqueue` はアダプタが有効な間だけ有効で、解除・`terminate()` 後の呼び出しは何もしない。2 回目以降の `enqueue` も何もしない
- 既存の `MediaChannel` に `generateKeyFrame(rids: [SimulcastRid]) -> Bool` を追加する。`SimulcastRid` は `r0` / `r1` / `r2` の文字列へ変換し、`PeerChannel` 経由で video sender の `generateKeyFrameForRids:` を signaling thread で同期呼び出し、成功した場合だけ `true` を返す。video sender が無い場合（recvonly、切断後、video 無効）は `false` を返す
- `timestamp` は 0085 の `RTCEncodedVideoFrame` / `RTCEncodedAudioFrame` が公開する timestamp 関連のプロパティをそのまま公開し、`RtpTimestampWithOffset` / `RtpTimestampWithoutOffset` の区別を SDK 側で潰さない
- `data` / `setData(_:)` は 0085 の契約をそのまま公開する。`data` はネイティブ所有バッファのコピーを返し、`setData(_:)` で差し替えたデータは `enqueue` 時に C++ フレームへ反映される
- コールバック内の基本形は、`data` の取得 → 加工 → `setData(_:)` → `enqueue` の順とする（sora-python-sdk の `on_transform` / `SoraTransformableFrame` / `enqueue` と同じ流れ）
- コールバックの引数には、0085 の `RTCFrameTransformer` を包んだ SDK 型の enqueue 手段を渡す。0085 の `RTCFrameTransformer` / `RTCFrameTransformerDelegate` は内部アダプタで包み、raw WebRTC 型を公開しない（ `SoraRTCAudioSessionDelegateAdapter`（ `Sora/Sora.swift` ）と同じパターン）
- Swift 6 の利用契約:
  - コールバック型は `@Sendable` とし、`@MainActor` のクラスから設定する場合は `@Sendable` を付けて隔離を外す（ `skills/sora-ios-sdk/SKILL.md` の既存のコールバックの扱いと同じ）
  - `EncodedVideoFrame` / `EncodedAudioFrame` / enqueue 型は `@unchecked Sendable` とし、フレームは `enqueue` まで所有権が 1 回だけ移ることを doc コメントに書く。アプリが別キューへディスパッチする場合は、フレームと enqueue 型をそのまま `@Sendable` closure へ渡せる
  - クロージャーは SDK がディスパッチしないため、UI 更新はアプリが main queue / main actor へ束ねる

### PeerChannel への適用

- 送信: `PeerChannel` は `init` で受け取った `videoFrameTransformer` / `audioFrameTransformer` から sender ごとのアダプタを作り、`initializeSenderStream(mid:)` 内で `audioTransceiver.sender` / `videoTransceiver.sender` に設定する
  - 新規 offer では `createAndSendAnswer` が `nativeChannel` を再生成し、`createAnswer(initialOffer: true)` 経由で `initializeSenderStream(mid:)` が再実行されるため、新しい `RTCPeerConnection` の sender に transform が再適用される
  - re-offer / update（ `createAndSendReAnswer` / `createAndSendUpdateAnswer` ）では同じ `RTCPeerConnection` の transceiver / sender を使い続けるため、一度設定したアダプタを維持する
  - sora-python-sdk の `OnSetOffer` パターン（ `src/sora_connection.cpp` の `OnSetOffer` で `SetFrameTransformer` を再適用）の目的である「transform が外れないようにする」は、上記の 2 点で実現する
- 受信: `MediaStream` の設定 API 呼び出し時に対応する `RTCRtpReceiver` に設定する。`PeerChannel` は `nativeChannel.receivers` を返す経路を提供し、`BasicMediaStream` がアダプタを保持する

### 変更対象

- `Sora/Configuration.swift`: `videoFrameTransformer` / `audioFrameTransformer` と doc
- `Sora/EncodedFrameTransformer.swift`（新規）: `EncodedVideoFrame` / `EncodedAudioFrame` / enqueue 型 / 型エイリアスと、0085 の ObjC API を包む内部アダプタ
- `Sora/MediaStream.swift`: `MediaStream` の受信側 API と `BasicMediaStream` の実装・アダプタ保持
- `Sora/MediaChannel.swift`: designated init と convenience init で transformer を受け取り、`PeerChannel.init` へ渡す。`generateKeyFrame(rids:)` を追加する
- `Sora/PeerChannel.swift`: transformer の保持、`initializeSenderStream(mid:)` での sender 設定、`nativeChannel.receivers` の経路、video sender の `generateKeyFrameForRids:` 呼び出し
- `Sora/Sora.swift`: `Sora.connect` から transformer を渡す
- `Package.swift` / `Sora/PackageInfo.swift` / `README.md` / `skills/sora-ios-sdk/SKILL.md`: 0085 のリリースに合わせたバージョン更新と利用方法
- `THIRD_PARTY_LICENSES.md`: 0085 のリリースの `LICENSE.md` の全ライセンスを反映する（更新がある場合）
- `TestConsumers/Swift6Consumer/ApiBaseline/`: `make api-baseline` で再生成する

### 提供しない機能（初版）

- `sendKeyFrameRequest`（受信側キーフレーム要求）: ネイティブ API が存在しないため提供しない（0084 で確定済み）。Sora は SFU でありサーバー側の自動 PLI/FIR で管理される。送信側のキーフレーム制御は `MediaChannel.generateKeyFrame(rids:)` として提供する

## 完了条件

- 公開 API（送信側: `Configuration.videoFrameTransformer` / `audioFrameTransformer`、受信側: `MediaStream.setVideoFrameTransformer(_:)` / `setAudioFrameTransformer(_:)`）と、`EncodedVideoFrame` / `EncodedAudioFrame` / enqueue 型が追加されていること
- `PeerChannel` が送信側の `RTCRtpSender` にアダプタを設定し、`MediaStream` の API が受信側の `RTCRtpReceiver` にアダプタを設定すること。新規 offer による `nativeChannel` の再生成後も送信側の transform が維持され、旧世代のアダプタが解放されること
- アダプタが SDK 側で保持され、受信側の `nil` 設定・再設定・`MediaStream.terminate()`・切断で short-circuit して解放されること。解除後の `enqueue` は何もせず、フレームを再利用しないこと
- 受信側 API が受信トラックを持たない `MediaStream` で no-op になり、`nil` 設定で transform が解除されること。設定 API が戻った後のフレームが transform の対象になること
- コールバックがワーカースレッドから呼ばれ、`enqueue` が 1 回だけ有効で、`enqueue` 後のフレームが再利用されないこと
- `MediaChannel.generateKeyFrame(rids:)` が追加され、video sender の `generateKeyFrameForRids:` が signaling thread で実行されること。受信側の `sendKeyFrameRequest` は提供しないこと
- `Package.swift` の `libwebrtcVersion` と `checksum` が 0085 のリリースに更新され（0205 が先に完了した場合は、0085 が m160 向けに再リリースしたバージョンに合わせる）、`Sora/PackageInfo.swift` の `WebRTCInfo` が 0085 のリリースの `build_info.json` と一致し、`README.md` のバッジと `skills/sora-ios-sdk/SKILL.md` のバージョン表記が同じリリースに揃っていること
- `THIRD_PARTY_LICENSES.md` が 0085 のリリースの `LICENSE.md` の全ライセンスを反映していること（更新がある場合）
- ビデオ・オーディオ両対応であること
- 新規の公開 API に raw WebRTC 型が露出していないこと（0070 との整合）
- 既存のテストが通ること（SoraTests の全テスト。件数は固定しない）
- 公開 API の追加に伴い、`make api-baseline` で `TestConsumers/Swift6Consumer/ApiBaseline/` を再生成し、`make api-check-fresh` が通ること（CODEBASE.md の運用に従う）
- `skills/sora-ios-sdk/SKILL.md` に利用方法が記載されていること（ `@Sendable` と、フレーム / enqueue 型を別キューへ渡す場合の注意を含む）

## 解決方法

（未定）
