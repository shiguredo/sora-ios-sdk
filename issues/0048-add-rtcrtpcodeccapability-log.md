# RTCRtpCodecCapability をログに出力する機能を追加する

- Priority: Low
- Created: 2026-06-06
- Completed:
- Model: Sonnet 4.6
- Branch: feature/add-rtcrtpcodeccapability-log
- Polished: 2026-12-09

## 目的

接続時に、この SDK の WebRTC エンジンが RTP ネゴシエーションで送受信に使えるコーデック情報（`RTCRtpCodecCapability`）を DEBUG レベルのログとして出力する。コーデック関連のバグ調査時に「この端末の WebRTC エンジンがどのコーデックを送受信に使えるか（音声・映像の送受信別）」を即座に把握できるようにする。

## 優先度根拠

コーデック関連バグ（0039: サイマルキャスト複数コーデッククラッシュ）の調査において、WebRTC エンジンの RTP コーデックサポート状況が分かると切り分けが容易になる。ただし必須の修正ではなくデバッグ補助的な追加機能であるため Low とする。

## 現状

### 既存のコーデックログ

`NativePeerChannelFactory.init()` では `encoder.supportedCodecs()` および `decoder.supportedCodecs()` によって映像エンコーダー・デコーダーがサポートするコーデック（`RTCVideoCodecInfo`）を DEBUG ログに出力している。ただしこれは映像のみであり、音声コーデックは含まれない。また「WebRTC エンジンのコーデックエンコード能力」と「RTP ネゴシエーションで使える能力（`RTCRtpCodecCapability`）」は異なる概念である。

### 不足している情報

接続ごとに `RTCPeerConnectionFactory.rtpSenderCapabilitiesForKind:` / `rtpReceiverCapabilitiesForKind:` で取得できる「RTP コーデック能力」は音声・映像の送受信別のコーデック情報を含むが、現在これを確認するログが存在しない。

## 設計方針

`PeerChannel.connect(handler:)` の `Logger.debug(type: .peerChannel, message: "try connecting")` の直後、`beginConnectionStart()` を呼ぶ直前（その間にあるコメント行より前）に以下を追加する。この位置は `beginConnectionStart()` が取得する接続開始のロックを保持する前であり、`beginConnectionStart()` が false を返して `SoraError.connectionCancelled` で終了する経路でも出力される。`PeerChannel` は `nativePeerChannelFactory` プロパティ（`NativePeerChannelFactory` 型）を持つため、そこから `nativeFactory`（`RTCPeerConnectionFactory`）にアクセスできる。`rtpSenderCapabilities(forKind:)` は `RTCPeerConnectionFactory` のインスタンスメソッドであり、`RTCPeerConnection` インスタンスを必要としない。`PeerChannel` の接続状態の排他や `RTCPeerConnection` の生成とは独立に呼べる。

`forKind:` には `kRTCMediaStreamTrackKindAudio` / `kRTCMediaStreamTrackKindVideo` を渡すこと。現行の libwebrtc m156.8078.5.1 の `RTCPeerConnectionFactory.mm` の `+[RTCPeerConnectionFactory mediaTypeForKind:]` は引数を定数とのポインタ比較 (`kind == kRTCMediaStreamTrackKindAudio`) で判定するため、Swift の文字列リテラル `"audio"` / `"video"` を渡すと一致せず、`MediaType::UNSUPPORTED` として空の一覧になる（`RTC_DCHECK_NOTREACHED()` が有効なビルドでは停止する）。

```swift
let audioSendCodecs = nativePeerChannelFactory.nativeFactory.rtpSenderCapabilities(forKind: kRTCMediaStreamTrackKindAudio).codecs
Logger.debug(
    type: .peerChannel,
    message: "audio send codec capabilities: \(audioSendCodecs.map { "\($0.mimeType)/\($0.clockRate?.intValue ?? 0)" }.joined(separator: ", "))"
)
let audioRecvCodecs = nativePeerChannelFactory.nativeFactory.rtpReceiverCapabilities(forKind: kRTCMediaStreamTrackKindAudio).codecs
Logger.debug(
    type: .peerChannel,
    message: "audio receive codec capabilities: \(audioRecvCodecs.map { "\($0.mimeType)/\($0.clockRate?.intValue ?? 0)" }.joined(separator: ", "))"
)
let videoSendCodecs = nativePeerChannelFactory.nativeFactory.rtpSenderCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
Logger.debug(
    type: .peerChannel,
    message: "video send codec capabilities: \(videoSendCodecs.map { "\($0.mimeType)/\($0.clockRate?.intValue ?? 0)" }.joined(separator: ", "))"
)
let videoRecvCodecs = nativePeerChannelFactory.nativeFactory.rtpReceiverCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
Logger.debug(
    type: .peerChannel,
    message: "video receive codec capabilities: \(videoRecvCodecs.map { "\($0.mimeType)/\($0.clockRate?.intValue ?? 0)" }.joined(separator: ", "))"
)
```

- `RTCPeerConnectionFactory` のメソッド名は `rtpSenderCapabilities(forKind:)` / `rtpReceiverCapabilities(forKind:)`（Swift での呼び名。Obj-C では `rtpSenderCapabilitiesForKind:` / `rtpReceiverCapabilitiesForKind:`）
- `RTCRtpCodecCapability.mimeType` は `"audio/opus"` や `"video/H264"` という `kind/name` 形式の文字列
- `RTCRtpCodecCapability.clockRate` は `NSNumber?`（nullable）のため `?.intValue ?? 0` でアンラップする
- 出力例: `"audio send codec capabilities: audio/opus/48000, audio/PCMU/8000, ..."`
- ログメッセージは英語で書くこと（CLAUDE.md の規約）

## 完了条件

- `PeerChannel.connect(handler:)` の busy 判定を通過した接続開始の試行ごとに、音声・映像の送受信コーデック能力リストが 4 行の DEBUG ログとして出力されること（`beginConnectionStart()` が false を返す経路でも出力される）
- ログ形式が `"audio send codec capabilities: audio/opus/48000, ..."` の形式で出力されること（`mimeType` と `clockRate` が `/` で結合されたカンマ区切りリスト）
- ログメッセージが英語で書かれていること
- `CHANGES.md` の `## develop` セクションの主リスト（`### misc` を除く）にある既存の `[ADD]` エントリの最後、`- [UPDATE] ステレオ設定の維持だけのために保持していた未接続の PeerConnection を削除する` の直前に以下を追記すること（種別順 CHANGE → ADD → UPDATE → FIX を守る）

```
- [ADD] 接続時に RTCRtpCodecCapability の一覧を DEBUG ログとして出力するようにする
  - @voluntas
```
