# 公開 API の所有権契約を明示する方針を検討する

- Created: 2026-12-21
- Completed: {YYYY-MM-DD}
- Branch: feature/investigate-public-api-ownership-contract
- Polished: 2026-12-21

## 目的

利用者から、Sora iOS SDK の公開 API で `borrowing` / `consuming` / `~Copyable` を明示し、所有権契約を型でも分かるようにしてほしいという要望が届いている。現状の公開 API は所有権の移動を doc comment の契約として説明しているが、コンパイラは違反を検出しない。Swift の所有権機能でどの契約をどこまで型に載せられるかを整理し、文書のみとするか、新しい API を追加するか、破壊的変更を行うかを決定する。

## 現状

- 公開 API に `borrowing` / `consuming` / `~Copyable` の指定はなく、公開 API baseline にも Sora 由来の指定はない。
- 所有権の移動を doc comment で明示している公開 API は次のとおりである。
  - `Sora/MediaStream.swift` の `MediaStream.send(videoFrame:)`: 呼び出し側は frame の所有権を SDK へ移し、`send` が戻った後に frame と画素データを参照・変更しない。
  - `Sora/CameraVideoCapturer.swift` の `CameraVideoCapturerHandlers.onCapture`: 返した frame の所有権は SDK へ移り、返却後は frame と画素データを参照・変更しない。
  - `Sora/ScreenCapture.swift` の `ScreenCaptureSettings.videoSampleBufferTransformer`: 引数と戻り値の `CMSampleBuffer` の所有権は SDK に委ねられ、戻り値を返した後に書き換えない。
  - `Sora/MediaChannel.swift` の `MediaChannel.startScreenCapture(settings:)`: 同じ `videoSampleBufferTransformer` の契約を記載している。
- `Sora/StreamFrameOwner.swift` の `StreamOwnedFrame` は `@unchecked Sendable` の安全性の根拠の一つとして、`send(videoFrame:)` の呼び出し側が所有権を移すことを前提にしている。この前提は doc 契約であり、型では検証されない。
- `Sora/ScreenCapture.swift` の `ScreenCaptureOwnedSampleBuffer` と `ScreenCaptureOwnedFrame` は internal な `ScreenCaptureController` の入れ子型である。型 doc の所有権移動の記述は ReplayKit callback の executor から `sendVideoFrameQueue` と owner queue へ渡す内部経路について `@unchecked Sendable` の根拠を示すもので、公開 API の契約を表すものではない。
- `Sora/VideoFrame.swift` の `VideoFrame` は Copyable な public enum で、`RTCVideoFrame` と `RTCVideoCapturer?` の参照型を保持する。`CMSampleBuffer` も参照型である。Swift の値の移動を型で制約しても、参照先の画素データの排他所有をそのまま保証するわけではない。
- 直近の所有権関連の変更 (`issues/closed/0104-refactor-screen-capture-buffer-ownership.md` と `issues/closed/0105-refactor-media-stream-frame-executor.md`) は、公開 API のシグネチャを変えずに内部の所有境界や executor を変更している。0104 は公開 API と観測挙動を変えず、0105 は frame 処理 executor・配送・破棄の観測挙動を変え、`send(videoFrame:)` の doc 契約を追加している。公開 API の所有権契約を型で明示する issue は確認した範囲で存在しない。

## 調査項目

- 公開 API のうち、所有権の移動、貸し借り、書き換え禁止の契約を持つものを `MediaStream` / `CameraVideoCapturerHandlers` / `VideoFilter` / `VideoRenderer` / `ScreenCaptureSettings` / `MediaChannel` から洗い出し、borrow / consume / transfer のどれに当たるかを分類する。
- `borrowing` / `consuming` / `~Copyable` を公開 API に付けた場合の Swift の意味論を確認する。特に、Copyable な `VideoFrame` の引数に `consuming` を付けても呼び出し後の利用を防げないことを含め、型で契約を強制するために必要な変更を特定する。
- `VideoFrame` を `~Copyable` にし、関連する公開 API を `consuming` / `borrowing` にした場合のソース互換性への影響を、`TestConsumers/Swift6Consumer`、`SoraTests`、`sora-ios-sdk-samples`、`sora-ios-sdk-quickstart` と `skills/sora-ios-sdk/SKILL.md` の利用例で確認する。既存コードのコンパイル失敗の有無と、代替の書き方を記録する。
- `RTCVideoFrame` や `CMSampleBuffer` の参照型が持つ寿命と、Swift の非 Copyable 化で表現できる範囲の差を確認する。Objective-C 相互運用と `Sendable` 境界への影響も確認する。
- 既存 API を変更せずに型で明示できる経路 (新しい非 Copyable なラッパー型と新しい送信 API の併設)、doc comment の拡充だけで対応する経路、メジャーバージョンで既存 API を変更する経路を比較する。
- Rust SDK が所有権を公開 API でどう表現しているかを確認し、Swift に持ち込める設計があるかを整理する。Rust では move / borrow が言語で強制されているが、`sora-rust-sdk` の映像入力は `shiguredo_webrtc` の `VideoTrackSource` / `VideoTrack` 経由で、Sora iOS SDK の `MediaStream.send(videoFrame:)` と同じ形の API ではない。
- open issue (`0017` / `0027` / `0057` / `0062` / `0070` / `0072` / `0086` / `0192`) が `VideoFrame` や `ScreenCaptureSettings`、所有権契約を持つ公開 API に対して追加・移行を予定している内容も確認し、方針がそれらと衝突しないかを整理する。

## 検証方法

- 検証はリポジトリ外の一時ディレクトリに PoC を作って行い、リポジトリには残さない。モックやスタブは使わず、実際の Swift / Xcode のコンパイルで確認する。
- 使用した Xcode / SDK / Swift のバージョン、実行コマンド、確認した `sora-ios-sdk-samples` / `sora-ios-sdk-quickstart` のブランチとコミットを記録する。
- 調査結果と利用者への回答文面はこの issue に記録する。

## 完了条件

- 公開 API の所有権契約を持つ API と、その契約が borrow / consume / transfer のどれに当たるかが一覧化されていること。
- `borrowing` / `consuming` / `~Copyable` で契約を強制できる範囲と、ソース互換性・Objective-C 相互運用・`Sendable` 境界・参照型の寿命への影響が、`## 検証方法` に従った実際のコンパイル確認に基づいて記録されていること。
- 文書のみで明示するか、新しい API を追加するか、メジャーバージョンで既存 API を変更するかの方針が決まり、その理由が記録されていること。
- 方針が決まった場合、実装に必要な変更対象とテスト方法を含む別 issue または実装計画が用意されていること。文書のみで行う場合も、対象の doc comment と変更内容が特定されていること。
- 利用者への回答 (現状の契約、予定、検討結果) の文面が確定し、この issue に記録されていること。

## 関連 issue

- `0104`: ScreenCapture の sample buffer 所有境界を内部型で明確にした。
- `0105`: MediaStream の frame 処理 executor を単一化し、内部の所有権移動を整理した。
- `0017`: `VideoFrame.pixelBuffer` を追加する open issue。`VideoFrame` の型を変える方針との整合を確認する。
- `0027`: `MainActorVideoRenderer` を追加する open issue。`render(videoFrame: VideoFrame?)` を含む公開 API との整合を確認する。
- `0057`: `VideoProcessor` と `Configuration.videoProcessor` を追加する open issue。`process(frame:completion:)` と `completion` の所有権契約との整合を確認する。
- `0062`: `SoraObjC` を追加する open issue。`VideoFrame` から `SoraObjCVideoFrame` への写像を含む Objective-C 相互運用への影響を確認する。
- `0070`: WebRTC.xcframework から libwebrtc_c.xcframework へ移行する open issue。Phase 4 の `VideoFrame` 移行との整合を確認する。
- `0072`: `SampleBufferVideoRenderer` を追加する open issue。`render(videoFrame: VideoFrame?)` との整合を確認する。
- `0086`: WebRTC Encoded Transforms の公開 API を追加する open issue。`EncodedVideoFrame` / enqueue の所有権契約との整合を確認する。
- `0192`: ScreenCaptureKit 対応の open issue。`ScreenCaptureSettings.videoSampleBufferTransformer` の契約と `startScreenCapture(target:settings:)` との整合を確認する。
