# Media Processors 対応

- Priority: Low
- Created: 2026-06-06
- Completed:
- Model: Sonnet 4.6
- Branch: feature/add-media-processors
- Polished: 2026-12-10
- Deps-Closed: 0105

## 概要

送信前の映像にリアルタイム処理（背景ぼかし・エフェクトなど）を適用できる映像プロセッサー (`VideoProcessor`) を iOS SDK でサポートする。Media Processors のうち、本 issue は映像だけを対象とする。

音声プロセッサーは本 issue では対象外とする (「スコープ外」参照)。

## 方針

- 処理モジュールは SDK 本体に組み込まない
- 処理モジュールを差し替え可能な設計にし、利用者が独自のプロセッサーを実装・導入できるようにする
- 既存の `VideoFilter` は同期・非 optional の契約であり、非同期処理と drop を追加すると既存の conformer を壊す。そのため、非同期かつ drop 可能な `VideoProcessor` を別 protocol として追加し、`VideoFilter` は processor の後に実行する
- 時雨堂の `shiguredo/media-processors`（ブラウザ向けの TypeScript ライブラリ）が使う技術スタックを参考にする。同リポジトリの virtual-background は MediaPipe Selfie Segmentation、noise-suppression は RNNoise (WASM) を使う (2026-12-10 時点の `develop` で確認)
- 外部プロセッサーの実装とサンプルの提供は本 issue の完了条件に含めない。本 issue は SDK がプロセッサーを差し込めるフックだけを実装する

## 前提となる issue (0105 は着手の前提、0070 は整合先)

- `0105` (closed): frame ingress (frame の受理、`VideoFilter` の実行 executor、上限超過の破棄、`terminate()` 後の破棄) は完了済みであり、`Sora/StreamFrameOwner.swift` の `StreamFrameOwner` と `BasicMediaStream.send(videoFrame:)` に実装されている。本 issue の processor はこの ingress の executor (owner queue) 上で frame ごとに直列に実行する
- `0070` (open): 着手の前提ではなく、公開 API の型を `0070` の Phase 4 (`VideoFrame` を含むメディア層の webrtc_c 移行) と衝突させないための整合先である。`0070` の Phase 4 で `VideoFrame` を移行するとき、本 issue で追加する `VideoProcessor` の入出力型も同じ移行に追随させる

責務境界:

- frame の受理順、実行 executor、上限超過と `terminate()` による破棄の判断は `0105` の ingress が担う。本 issue の processor は「受理された frame をどう加工するか」だけを担い、ingress の順序と破棄の判断を processor へ委ねない (`0105` の `VideoFilter` と同じ位置付け)
- processor の drop 契約は「processor が加工を完了できなかった frame をどうするか」であり、`0105` の滞留上限による破棄とは別の契約として定義する。processor は `completion(nil)` で自分の加工対象の frame だけを drop できる
- 新しい公開 API の直接の引数・戻り値に raw WebRTC 型 (`RTCVideoFrame` / `RTCVideoSource` / `RTCVideoCapturer` など) を追加しない。ただし、既存の `VideoFrame` は `.native(capturer: RTCVideoCapturer?, frame: RTCVideoFrame)` を公開しており、raw WebRTC 型を間接的に露出している。この既存の露出は本 issue では変更せず、`0070` の Phase 4 で `VideoFrame` を移行するときに解消する。processor の入出力は SDK の型である `VideoFrame` を使う (公開 API に processor 専用の値型は追加しない。`VideoFilter` も同じ `VideoFrame` を使っている。SDK 内部の executor 間の運搬には `@unchecked Sendable` の payload を使う)

## 対応内容

### SDK 側

映像フレームの処理を非同期かつ drop 可能にフックできるプロトコルを定義する。

```swift
// 映像フレームプロセッサーの例
public protocol VideoProcessor: AnyObject {
  func process(
    frame: VideoFrame,
    completion: @escaping (VideoFrame?) -> Void)
}
```

- `completion` に `nil` を渡すと frame が破棄される (drop 契約)。加工後の `VideoFrame` を渡すとその frame が送信される。`completion(nil)` で drop した frame は `VideoFilter` にも `RTCVideoSource` にも渡さず、`discardedFrameCount` には加算しない (ingress の上限超過の破棄と区別し、debug ログに出す)
- `process(frame:completion:)` は `0105` の ingress (owner queue) 上で frame ごとに直列に呼ばれる。同じ stream で同時に 2 つの frame が processor へ入ることはない。owner queue は completion を受けるまで次の frame へ進まない。completion は任意の executor から呼んでよい (process 内で同期的に呼んでもよい)
- owner queue が completion を待つ間は、その stream の frame 処理だけでなく、renderer の `added` / `removed` / `disconnect` を含む配送も停止する。`terminate()` は owner queue を待たずに無効化し、in-flight の processor が completion を呼んだ後に無効化を再確認して、無効化済みなら frame を配送しない。`onDisconnect` は in-flight の完了後に配送される
- `completion` は 1 回だけ呼ぶこと。2 回目以降の呼び出しは無視する。`completion` が呼ばれない場合、その stream の owner queue は停止したままになり、後続の frame 処理と renderer 配送も再開しない。SDK はタイムアウトを設けないため、利用者は必ず 1 回呼ぶ責任を負う
- `Configuration.videoProcessor` にプロセッサーを設定できる API を追加する。複数の加工を組み合わせたい場合は利用者が 1 つの processor に合成する (SDK はチェーンを提供しない)
- カメラキャプチャー・画面キャプチャ・利用者による直接送信は `0105` の ingress に統一されているため、processor はすべての入力元へ適用される。processor は送信経路の ingress frame だけに適用し、renderer 経由の受信 frame (`submitRendererFrame` / `deliverNextOnMainQueue`) には適用しない
- 既存の `VideoFilter` (`MediaStream.videoFilter`) と併用する場合は、processor の後に実行される。processor が `completion(nil)` で drop した frame は `VideoFilter` を実行しない
- `Configuration.videoProcessor` は `ConnectionConfigurationSnapshot` (Sendable) には含めない。`Sora.connect` と `MediaChannel(configuration:)` が `configuration.videoProcessor` を `MediaChannel` の designated init へ渡し、designated init が `PeerChannel` を経由して送信 stream 生成時に `BasicMediaStream` へ移す (接続開始時に 1 回だけ渡し、接続後は変更しない)
- `MediaChannel` の designated init、`PeerChannel.init`、`BasicMediaStream.init` の `videoProcessor` 引数は既定値 `nil` とし、既存のテストが直接生成する `BasicMediaStream(peerChannel:nativeStream:)` と `PeerChannel(...)` を壊さない。`Sora.connect` は `configuration.videoProcessor` を明示的に渡す

#### 所有権と executor の契約

- `process` に渡す frame は SDK が所有する。processor は `completion` を呼ぶまでその frame を参照・変更してよいが、`completion` を呼んだ後は参照・変更しない
- `completion` で渡す frame の所有権は SDK へ移る。processor は `completion` を呼んだ後にその frame と保持する画素データを参照・変更しない。`completion` の後に入力 frame を保持しない
- `completion` は任意の executor から呼べる。SDK は受け取った frame を owner queue へ戻し、owner queue 上で `VideoFilter` を実行してから `RTCVideoSource.capturer(_:didCapture:)` を呼ぶ。completion の呼び出し元 executor で `VideoFilter` や `RTCVideoSource` を呼ばない
- `VideoFilter` は processor の completion 後に owner queue 上で lock 区間から読む。processor の実行中に `videoFilter` が交換された場合、その frame は交換後の filter を使う (既存の「実行直前に読む」契約を processor の後に適用する)
- `VideoFrame` は `Sendable` ではない。SDK 内部では、`StreamOwnedFrame` と同じ「所有権を 1 回だけ executor 間で移す」`@unchecked Sendable` の payload で completion の結果を owner queue へ運ぶ。`StreamFrameOwner` の `@unchecked Sendable` の根拠に、processor の storage と completion の payload を追加する
- `VideoProcessor` と `completion` に `Sendable` を要求しない。同じ `VideoProcessor` instance を複数の接続 (別々の owner queue) で共有した場合、`process` は並行して呼ばれ得る。processor 内部の排他は利用者の責任である
- SDK は `RTCVideoCapturer` の `delegate` を読まない。processor が `VideoFrame.native` の `capturer.delegate` を読む場合の排他は利用者の責任である
- `pendingFrameCount` は processor の完了後に減算する。processor の処理時間は ingress の上限 (`maxPendingFrameCount`) に含まれる

### 外部プロセッサーの参考実装 (本 issue の完了条件には含めない)

- ブラウザ向け `shiguredo/media-processors` の virtual-background (MediaPipe Selfie Segmentation) と noise-suppression (RNNoise WASM) を参考に、iOS 向けの実装は本 issue では扱わない
- モデルは利用者が差し替えられるように設計する
- 背景ぼかしは Apple の Vision だけでも実装できるため、MediaPipe を使わない選択肢は本 issue では扱わない

#### 背景ぼかし

Apple の Vision フレームワークが提供する `VNGeneratePersonSegmentationRequest` で人物領域のマスクを生成できる。2021 年 (iOS 15) に追加された API で、既存の画像や動画から人物を切り抜ける。追加のモデルを同梱せず iOS 標準 API だけで人物セグメンテーションを実行できるため、MediaPipe を使わない背景ぼかしの実装候補になる。

参考:

- Apple Developer Documentation `VNGeneratePersonSegmentationRequest`: https://developer.apple.com/documentation/vision/vngeneratepersonsegmentationrequest
- Qiita「iOS で人物きりぬき PersonSegmentation（バーチャル背景、背景ぼかし、合成）」: https://qiita.com/john-rocky/items/dc1b736791dccbaf5c66

実装上の検討事項:

- `VNGeneratePersonSegmentationRequest` は状態保持 (Stateful) のリクエストで、`VNSequenceRequestHandler` にフレームを順次渡して実行する。`qualityLevel` は `.fast` / `.balanced` / `.accurate` から選べ、精度と実行速度がトレードオフになる。ストリーミング用途は `.fast` が想定される
- 実行結果は人物マスクを保持する観測として返る (`VNPixelBufferObservation` の `pixelBuffer`)。`CIBlendWithMask` などで元フレームとぼかし背景を合成する。加工後のフレームは SDK の `VideoFrame` で返す (既存の `VideoFrame.init?(from:)` が `CMSampleBuffer` から生成できるため、`CVPixelBuffer` から `CMSampleBuffer` を組んで使う)
- マスク生成は重い処理のため、毎フレーム同期に処理すると映像送信経路 (owner queue) を滞留させ、`0105` の上限 (`maxPendingFrameCount = 4`) で frame が破棄される。processor 内部で非同期にマスクを生成し、生成中は直前のマスクで合成した frame を返す間引きを行う (間引きは processor 側の実装であり、SDK の契約ではない)
- 背景のぼかし処理は SDK 本体に組み込まず、利用者が差し込める processor として提供する。処理時間・精度・消費電力の実機計測とサンプルの提供方法は本 issue では扱わない

## スコープ外

- 音声プロセッサー。SDK には送信側の音声フレームを取得する ingress が存在しない (`MediaStream.addAudioTrackSink(_:)` は受信側の PCM 取得であり、送信側の音声は libwebrtc の ADM が取得する)。音声プロセッサーをサポートするには送信側の音声フレーム ingress の設計・実装が必要であり、本 issue では扱わない
- `MediaStream.videoFilter` の挙動変更。`VideoFilter` の protocol と実行 executor は変更しない。processor を設定しない場合の `VideoFilter` の挙動は変えず、processor を設定した場合だけ processor の出力を `VideoFilter` の入力にする

## 変更対象

- `Sora/VideoProcessor.swift` (新規): `VideoProcessor` プロトコルと、実行 executor・直列性・completion の 1 回呼び出し・任意 executor からの呼び出し・drop・所有権・複数接続での共有を説明する doc
- `Sora/Configuration.swift`: `Configuration.videoProcessor` の追加と doc (接続開始時に 1 回だけ読み、接続後の変更は反映しない)
- `Sora/Sora.swift`: `Sora.connect` が `configuration.videoProcessor` を `MediaChannel` の designated init へ渡す
- `Sora/MediaChannel.swift` / `Sora/PeerChannel.swift` / `Sora/MediaStream.swift`: snapshot とは別に受け取った processor を送信 stream (`BasicMediaStream`) へ引き渡す。`MediaChannel` の designated init、`PeerChannel.init`、`BasicMediaStream.init` の `videoProcessor` 引数は既定値 `nil` とし、既存のテストの直接生成を壊さない。`MediaStream.videoFilter` と `send(videoFrame:)` の doc に processor → `VideoFilter` → `RTCVideoSource` の順序を追記する
- `Sora/StreamFrameOwner.swift`: processor の storage と、owner queue 上での実行 (completion の待ち合わせ、1 回だけの呼び出し、無効化の再確認、drop の扱い、`pendingFrameCount` の減算)。`StreamFrameOwner` の `@unchecked Sendable` の根拠に processor と completion payload を追加する
- `Sora/VideoFrame.swift`: `.native` の `capturer` が `VideoFilter` に加えて `VideoProcessor` の入力にも使われることを doc に追記する (型は変更しない)
- `SoraTests/StreamFrameOwnerTestHelpers.swift`: 実 protocol に対する観測用の `RecordingVideoProcessor` と、completion を任意の executor から呼ぶためのゲートを追加する
- `SoraTests/StreamFrameOwnerTests.swift`: processor の直列実行、別 executor からの completion、`completion(nil)` の drop、2 回目の completion の無視、`terminate()` 後の completion の破棄、ingress の上限超過との関係を検証する
- `SoraTests/SendableConformanceTests.swift`: completion の payload を新設する場合、その `@unchecked Sendable` の表明を追加する
- `TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` / `iphoneos26.5.info.txt`: 公開 API の追加に伴い `make api-baseline` で再生成する (CODEBASE.md の公開 API baseline の運用)
- `skills/sora-ios-sdk/SKILL.md` / `CHANGES.md`: `VideoProcessor` / `Configuration.videoProcessor` の doc と変更履歴

## テスト方針

- モックやスタブは使用しない。テスト用の `VideoProcessor` 実装は実 protocol に対する観測用の実装とする (`0105` の `RecordingVideoFilter` と同じ方針)。`SoraTests/StreamFrameOwnerTestHelpers.swift` に `RecordingVideoProcessor` と completion のゲートを追加する
- processor の直列実行、completion による drop、上限超過と `terminate()` 後の破棄 (`0105` の ingress 契約) との関係を `SoraTests/StreamFrameOwnerTests.swift` の拡張で検証する
- completion を別の executor から呼び、frame が owner queue に戻ってから `VideoFilter` と `RTCVideoSource` へ順に渡ることを検証する。`completion(nil)` では `VideoFilter` が呼ばれないこと、`completion` を 2 回呼んでも 1 回だけ配送されること、`terminate()` の後に completion した frame が配送されないことも検証する
- renderer 経由の受信 frame (`submitRendererFrame`) が processor を通らず、renderer の `render` へそのまま配送されることを検証する
- processor の処理中は owner queue が停止するため、`drainOwnerAndMainQueue` を main thread から呼ぶテストでは、completion を main queue へ配送する構成にしない (main queue を待つ前に owner queue が停止して deadlock するため)。completion は background queue から呼ぶか、owner queue の drain を main thread 以外で行う
- processor を設定しない場合の既存の `VideoFilter` のテストと、`BasicMediaStream` / `PeerChannel` を直接生成する既存テストが、`videoProcessor` 引数の既定値 `nil` でそのまま成功することを確認する

## 完了条件

- `VideoProcessor` プロトコルと `Configuration.videoProcessor` が公開されていること
- `Sora.connect` と `MediaChannel(configuration:)` が `configuration.videoProcessor` を `MediaChannel` の designated init へ渡し、送信 stream の `BasicMediaStream` まで届くこと (コードとテストで確認する)
- processor が送信 stream の ingress (owner queue) 上で frame ごとに直列に実行され、completion の `nil` が drop として扱われ、`VideoFilter` と `RTCVideoSource` へ配送されないこと (テストで検証する)
- processor が送信経路の ingress frame だけに適用され、renderer 経由の受信 frame には適用されないこと (テストで検証する)
- processor の実行順序、`0105` の上限超過の破棄、`terminate()` 後の破棄が ingress の契約に従い、ingress の受理順・上限超過・無効化による破棄の判断を processor がしないこと。processor は自分の加工失敗だけを `completion(nil)` で drop できること (テストで検証する)
- `completion` が任意の executor から呼ばれても frame が owner queue に戻り、owner queue 上で `VideoFilter` と `RTCVideoSource` へ渡ること。`completion` の 2 回目以降が無視されること。`terminate()` の後に completion した frame が配送されないこと (テストで検証する)
- `completion` が呼ばれない場合に owner queue が停止したままになり、後続の frame 処理と renderer 配送が再開しないことが doc に書かれていること
- 新しい公開 API の直接の引数・戻り値に raw WebRTC 型 (`RTCVideoFrame` / `RTCVideoSource` / `RTCVideoCapturer` など) を追加していないこと。既存の `VideoFrame` の `.native` が持つ raw WebRTC 型の露出は本 issue では変更せず、`0070` の Phase 4 に委ねることを doc に明記していること
- processor を設定しない場合の既存の `VideoFilter` (`MediaStream.videoFilter`) の挙動が変わっていないこと。processor を設定した場合は processor の出力が `VideoFilter` の入力になり、`VideoFilter` は processor の completion 後に読まれ、processor が drop した frame は `VideoFilter` に渡らないこと (テストで検証する)
- `Sora/VideoProcessor.swift` の doc に、実行 executor (owner queue)、同一 stream での直列性、completion の 1 回呼び出し、任意の executor からの呼び出し、drop、所有権、複数接続で共有した場合の排他が利用者責任であることが書かれていること
- `Sora/VideoFrame.swift` の `.native` の doc に、`capturer` が `VideoFilter` に加えて `VideoProcessor` の入力にも使われることが書かれていること
- `MediaStream.videoFilter` と `send(videoFrame:)` の doc に、processor → `VideoFilter` → `RTCVideoSource` の順序が書かれていること
- `Configuration.videoProcessor` の doc に、接続開始時に 1 回だけ読み、接続後の変更は反映しないことが書かれていること
- `MediaChannel` の designated init、`PeerChannel.init`、`BasicMediaStream.init` の `videoProcessor` 引数の既定値 `nil` により、既存のテストの直接生成が壊れていないこと
- `make fmt-lint` と `make lint` が違反 0 であること
- Simulator のユニットテスト (`SoraTests`) が成功すること
- CODEBASE.md の公開 API baseline の手順に従い、`make consumer-build SCHEME=ConsumerCore`、`make api-baseline`、`make api-check-fresh` が成功し、`TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` と `iphoneos26.5.info.txt` が同じ変更に含まれていること
- `skills/sora-ios-sdk/SKILL.md` と `CHANGES.md` に記載されていること

## 根拠

Edge デバイス上での映像処理は、ビデオ会議・配信のユーザー体験向上において重要度が増している。SDK がプロセッサーを差し込める構造を提供することで、利用者が独自の AI 処理や画像処理を組み合わせやすくなる。音声処理は本 issue のスコープ外であり、送信側の音声 ingress の設計が必要である。
