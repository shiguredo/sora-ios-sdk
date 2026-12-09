# VideoFrame に pixelBuffer プロパティを追加する

- Priority: Low
- Created: 2026-06-03
- Completed:
- Model: Opus 4.8
- Branch: feature/add-video-frame-raw-data
- Polished: 2026-12-09

## 目的

`VideoFrame` から映像フレームの生データ（`CVPixelBuffer`）を取得する `pixelBuffer` プロパティを追加する。これにより、`CMSampleBuffer` 経由で生成したフレームや `RTCCVPixelBuffer` として格納されたフレームを、機械学習の入力や画像処理などに加工可能なデータとして利用できるようになる。

**注意**: WebRTC がネットワーク経由で受信してソフトウェアデコードしたフレームのバッファ型は `RTCI420Buffer`（YUV I420）であり、この場合 `pixelBuffer` は `nil` を返す。本 issue のスコープは `RTCCVPixelBuffer` として格納されているフレームのみを対象とし、`RTCI420Buffer` の `CVPixelBuffer` への変換は本 issue では扱わない。

## 優先度根拠

- 具体的なユーザー要望ではなく、ユースケースの想定に基づく機能追加であり緊急性は低い。
- プロパティ追加のみの小さな機能拡張のため Low とする。

## 現状

`VideoFrame` から生データを直接取得するプロパティが存在しない。`Sora/VideoFrame.swift` の `VideoFrame` は `case native` のみを定義しており、公開しているプロパティは `width` / `height` / `timestamp` だけで、フレームバッファーの生データを取り出すプロパティが無い。`case native` が保持する `RTCVideoFrame.buffer` を `RTCCVPixelBuffer` にキャストする間接経路はあるが、利用者が WebRTC の型とキャストを意識する必要がある。そのため `pixelBuffer` プロパティを追加する。

`Sora/VideoFrame.swift` の `init?(from:)` では `RTCCVPixelBuffer(pixelBuffer:)` で明示的にラップしているため、`CMSampleBuffer` 経由で生成した `VideoFrame` のバッファは常に `RTCCVPixelBuffer` になる。一方、ネットワーク受信フレームのバッファ型は WebRTC のデコード処理に依存しており、`RTCI420Buffer` になる場合がある。

`RTCVideoFrame.buffer` は `RTCVideoFrameBuffer` プロトコルであり、`RTCCVPixelBuffer` にキャストすれば `.pixelBuffer` プロパティ（`CVPixelBuffer` 型）を取得できる。

## 設計方針

1. `Sora/VideoFrame.swift` の `// MARK: - プロパティ` セクション内、`timestamp` プロパティの直後に `public var pixelBuffer: CVPixelBuffer?` を追加する。既存の `width` / `height` / `timestamp` と同様の `switch self` パターンで実装する。
2. 実装は `frame.buffer as? RTCCVPixelBuffer` でキャストし、成功した場合は `.pixelBuffer` を返し、失敗した場合は `nil` を返す。これにより `RTCI420Buffer` を持つフレーム（ネットワーク受信時等）では `nil` を返す。この動作は `pixelBuffer` の doc comment に日本語で明記する。
3. 既存の `case native` および各プロパティの挙動は変更せず、プロパティの追加のみを行う。後方互換性を維持する。

## テスト方針

モック・スタブは使用しない。`CMSampleBuffer` から生成した `VideoFrame` は `RTCCVPixelBuffer` を持つため、実際の `CVPixelBuffer` を使った純粋なユニットテストで検証できる。`RTCI420Buffer` も実 API で生成できるため、`nil` を返す経路もモックなしで検証する。

以下をテストする:

- `CMSampleBuffer` から生成した `VideoFrame` の `pixelBuffer` が非 `nil` であること。
- 取得した `CVPixelBuffer` のサイズ（幅・高さ）が `VideoFrame.width` / `height` と一致すること。
- `RTCI420Buffer` を持つ `VideoFrame` の `pixelBuffer` が `nil` であること。`SoraTests/CameraVideoFitTests.swift` の `testConvertWithoutRTCCVPixelBufferReturnsSameFrame` と同じく、`RTCVideoFrame(buffer: RTCI420Buffer(width: 64, height: 48), rotation: ._0, timeStampNs: 1)` を `VideoFrame.native(capturer: nil, frame:)` で包んで生成する。

テストの追加先は新規ファイル `SoraTests/VideoFrameTests.swift` を作成すること（`SoraTests/` 配下に `VideoFrame` 専用のテストファイルは存在しない。`SoraTests/StreamFrameOwnerTestHelpers.swift` の `makeVideoFrameForTesting` ヘルパーと、`SoraTests/StreamFrameOwnerTests.swift` の `VideoFrame` を使うテストを参考にする）。テスト用の `CMSampleBuffer` は `CVPixelBufferCreate` で `CVPixelBuffer` を作り、`CMVideoFormatDescriptionCreateForImageBuffer` で `CMVideoFormatDescription` を作成し、`CMSampleBufferCreateReadyWithImageBuffer`（iOS 14 でも利用可能）で生成する。`SoraTests/ScreenCaptureFrameGenerationTests.swift` の `makeSampleBuffer` と同じ手順であり、外部依存はない。なお `CVPixelBufferGetWidth` / `CVPixelBufferGetHeight` はロックなしで呼び出せる。

## 完了条件

- `VideoFrame` に `public var pixelBuffer: CVPixelBuffer?` プロパティが追加されること。
- `pixelBuffer` の doc comment に、`RTCCVPixelBuffer` を持つフレームでは `CVPixelBuffer` を返し、それ以外のバッファー（`RTCI420Buffer` など）では `nil` を返すことが日本語で記載されていること。
- `RTCCVPixelBuffer` を持つフレームでは `CVPixelBuffer` を返し、`RTCI420Buffer` を持つフレームや不明バッファの場合は `nil` を返すこと。
- 既存の `width` / `height` / `timestamp` / `init?(from:)` の挙動が変更されていないこと（後方互換）。
- テスト方針に記載したテストがすべて通ること。
- `VideoFrame` は公開 API のため、同じ変更で `make consumer-build SCHEME=ConsumerCore` と `make api-baseline` を実行し、`TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` / `iphoneos26.5.info.txt` を再生成して `make api-check-fresh` が成功すること（Xcode 26.6 / iphoneos26.5。`CODEBASE.md` の規約。公開 API の追加は `make api-check` では検出できず、`api-check-fresh` が検出する）。baseline の差分に `VideoFrame.pixelBuffer` の追加が含まれることを確認する。
- `CHANGES.md` の `develop` セクションの `[ADD]` エントリの並び（`### misc` ではない）に以下の形式で追加すること:

```
- [ADD] `VideoFrame.pixelBuffer` を追加して CVPixelBuffer を取得できるようにする
  - @voluntas
```

## 解決方法
