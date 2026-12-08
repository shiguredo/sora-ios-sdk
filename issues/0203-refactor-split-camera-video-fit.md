# カメラ映像変換の実装を別ファイルへ分割する

- Created: 2026-12-04
- Completed: {YYYY-MM-DD}
- Branch: feature/refactor-split-camera-video-fit
- Polished: {YYYY-MM-DD}

## 目的

0142 で追加したカメラ映像の変換サブシステムが `Sora/CameraVideoCapturer.swift` に同居し、ファイルが 2800 行を超えている。カメラの状態機械 (start / stop / restart / change / flip) と、フレームの計算・変換・pixel buffer pool は独立した責務であるため、ファイルを分割して見通しとレビュー容易性を改善する。挙動と公開 API は変更しない。

## 現状

- `Sora/CameraVideoCapturer.swift` に `CameraVideoFitSettings`、`CameraVideoFitSettingsUpdate`、`CameraVideoFit`、`CameraVideoPixelBuffer`、`CameraPixelBufferPoolTable` が定義されている。
- `CameraVideoFit` は設定の解決、cover / contain の plan、フレーム変換を担当する。
- `CameraVideoPixelBuffer` と `CameraPixelBufferPoolTable` は CVPixelBuffer の生成・コピー・プール管理を担当する。
- `CameraVideoCapturer` 本体はカメラの開始・停止・再起動・切り替え、状態管理、delegate を担当しており、変換サブシステムとは独立して読める。
- `SoraTests/CameraVideoFitTests.swift` は internal な `CameraVideoFit` の型を直接参照している。

## 設計方針

- `Sora/CameraVideoFit.swift` を追加し、`CameraVideoFitSettings`、`CameraVideoFitSettingsUpdate`、`CameraVideoFit` の型と実装を移す。
- `Sora/CameraVideoPixelBuffer.swift` を追加し、`CameraVideoPixelBuffer` と `CameraPixelBufferPoolTable` を移す。
- `CameraSettings` と `CameraVideoCapturer` は現在のファイルに残す。
- internal な可視性、型名、関数名、挙動は変更しない。公開 API と API baseline への影響はない。
- 移動後に `CameraVideoCapturer.swift` の変換サブシステムへの参照が新ファイルを指すことを確認する。

## テスト方針

- 既存の `CameraVideoFitTests` をそのまま実行し、plan、画素変換、fallback、再適応、buffer 非再利用のテストが通ることを確認する。
- 追加のテストは不要とする。ファイル移動だけであり、テストの検証内容は変えない。
- 公開 API の変更がないため、API baseline の再生成は不要である。

## 完了条件

- `CameraVideoFit` の計算・変換と、`CameraVideoPixelBuffer` の画素処理・プールが別ファイルへ移動していること。
- `CameraVideoCapturer.swift` から変換サブシステムの実装が分離され、カメラの状態機械が読みやすくなっていること。
- `make fmt-lint` / `make lint` / device build / 全 `SoraTests` / consumer build が成功すること。
- 公開 API と API baseline に変更がないこと。

## 変更対象ファイル

- `Sora/CameraVideoCapturer.swift`
- `Sora/CameraVideoFit.swift` (新規)
- `Sora/CameraVideoPixelBuffer.swift` (新規)
- `SoraTests/CameraVideoFitTests.swift` (参照の確認。原則変更なし)
