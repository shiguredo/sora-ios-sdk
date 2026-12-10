# カメラ映像変換の実装を別ファイルへ分割する

- Created: 2026-12-04
- Completed: 2026-12-10
- Branch: feature/refactor-split-camera-video-fit
- Polished: 2026-12-10

## 目的

0142 で追加したカメラ映像の変換サブシステムが `Sora/CameraVideoCapturer.swift` に同居し、ファイルが 2800 行を超えている。カメラの状態機械 (start / stop / restart / change / flip) と、フレームの計算・変換・pixel buffer pool は独立した責務であるため、ファイルを分割して見通しとレビュー容易性を改善する。挙動と公開 API は変更しない。

## 現状

- `Sora/CameraVideoCapturer.swift` に `CameraVideoFitSettings`、`CameraVideoFitSettingsUpdate`、`CameraVideoFit`、`CameraVideoPixelBuffer`、`CameraPixelBufferPoolTable` が定義されている。
- `CameraVideoFitSettings` は出力サイズとフィットモードの解決 (`resolve`) を、`CameraVideoFit` は cover / contain の plan とフレーム変換を担当する。
- `CameraVideoPixelBuffer` と `CameraPixelBufferPoolTable` は CVPixelBuffer の生成・コピー・プール管理を担当する。どちらも `private` で定義されており、`CameraVideoPixelBuffer` は `CameraVideoFit` の変換処理から参照されている。
- `CameraVideoCapturer` 本体はカメラの開始・停止・再起動・切り替え、状態管理、delegate を担当しており、変換サブシステムとは独立して読める。
- `SoraTests/CameraVideoFitTests.swift` は internal な `CameraVideoFit` の型を直接参照している。

## 設計方針

- `Sora/CameraVideoFit.swift` を追加し、`CameraVideoFitSettings`、`CameraVideoFitSettingsUpdate`、`CameraVideoFit` の型と実装を移す。`CameraVideoFit` の `extension` (`convert` / `coverFrame` / `containFrame` / `releasePixelBufferPools`) も同じファイルへ移す。
- `Sora/CameraVideoPixelBuffer.swift` を追加し、`CameraVideoPixelBuffer` と `CameraPixelBufferPoolTable` を移す。
- `CameraVideoPixelBuffer` は別ファイルへ移すと `CameraVideoFit.swift` から参照できなくなるため、`private` から `internal` へ広げる。モジュール外には公開しないため、公開 API と API baseline には影響しない。
- `CameraPixelBufferPoolTable` は `CameraVideoPixelBuffer.swift` の中だけで参照するため `private` のままにする。
- `CameraSettings` と `CameraVideoCapturer` は現在のファイルに残す。
- 型名、関数名、挙動、公開 API は変更しない。可視性の変更は `CameraVideoPixelBuffer` の `internal` 化だけとする。
- Swift の同一モジュール内の参照はファイルに依存しないため、移動に伴う参照側の import やパスの書き換えは不要である。

## テスト方針

- 既存の `CameraVideoFitTests` をそのまま実行し、plan、画素変換、fallback、再適応、buffer 非再利用のテストが通ることを確認する。
- 追加のテストは不要とする。ファイル移動だけであり、テストの検証内容は変えない。
- 公開 API の変更がないため、API baseline の再生成は不要である。

## 完了条件

- `CameraVideoFit` の計算・変換と、`CameraVideoPixelBuffer` の画素処理・プールが別ファイルへ移動していること。
- `CameraVideoCapturer.swift` から変換サブシステムの実装が分離され、カメラの状態機械が読みやすくなっていること。
- `make fmt-lint` / `make lint` / device build / 全 `SoraTests` / consumer build が成功すること。
- `make api-check-fresh` が成功し、公開 API と API baseline に変更がないこと。
- 内部型の可視性の変更が `CameraVideoPixelBuffer` の `internal` 化だけであること。

## 変更対象ファイル

- `Sora/CameraVideoCapturer.swift`
- `Sora/CameraVideoFit.swift` (新規)
- `Sora/CameraVideoPixelBuffer.swift` (新規)
- `SoraTests/CameraVideoFitTests.swift` (参照の確認。原則変更なし)

## 解決方法

- `Sora/CameraVideoFit.swift` を追加し、`CameraVideoFitSettings`、`CameraVideoFitSettingsUpdate`、`CameraVideoFit` と変換処理の extension (`convert` / `coverFrame` / `containFrame` / `releasePixelBufferPools`) を `Sora/CameraVideoCapturer.swift` から移した。
- `Sora/CameraVideoPixelBuffer.swift` を追加し、`CameraVideoPixelBuffer` と `CameraPixelBufferPoolTable` を移した。`CameraVideoPixelBuffer` は別ファイルの `CameraVideoFit` から参照するため `private` から `internal` へ広げ、理由を型 doc に記載した。`CameraPixelBufferPoolTable` は同じファイル内からのみ参照するため `private` のままとした。
- 移動したコードは import、`CameraVideoPixelBuffer` の可視性と doc の追加を除いて移動前と同一とし、型名・関数名・挙動・公開 API は変更していない。`SoraTests` の変更と API baseline の再生成も不要である。
- この変更は未リリースの `[ADD]` に含まれるため、`CHANGES.md` に独立したエントリは追加せず、`[ADD] 送信するカメラ映像の出力サイズと contain / cover の指定に対応する` に実装ファイルの分割を追記した。
- `make fmt-lint` / `make lint` / device build (`-warnings-as-errors`、Xcode 27.0 / iphoneos27.0) / Simulator (iPhone 17 Pro, iOS 26.5) での全 `SoraTests` (706 tests, 43 skipped, 0 failures) / Swift6 consumer package の build が成功した。
- `make api-check-fresh` は、実行環境が Xcode 27.0 / iphoneos27.0 で baseline の生成環境 (Xcode 26.6 / iphoneos26.5) と一致しないため未実行である。移動対象の型は internal で baseline に含まれないため、公開 API の差分はない。
- レビューで見つかった cover の奇数 offset が WebRTC 側で偶数へ丸められることによる 1 画素のずれと、contain の奇数 fit 次元の色差コピーのテスト不足は、移動前から存在するため本 issue では変更していない。
