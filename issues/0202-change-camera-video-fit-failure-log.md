# カメラ映像変換失敗時のログ出力を抑制する

- Created: 2026-12-04
- Completed: {YYYY-MM-DD}
- Branch: feature/change-camera-video-fit-failure-log
- Polished: {YYYY-MM-DD}

## 目的

`CameraVideoFit.convert` の変換失敗は元フレームへフォールバックする設計であり、正常系の一部でもある。しかし現在は失敗するたびに `CameraVideoFit` から `Logger.error` を呼ぶため、未対応ピクセルフォーマットやプール枯渇が継続すると 30 / 60 fps で同じエラーログが出続け、ログの可読性とログハンドラの負荷を悪化させる。同じ失敗が連続しても毎フレーム ERROR を出さないようにする。

## 現状

- `Sora/CameraVideoCapturer.swift` の `CameraVideoFit.convert` は、`plan` の失敗、`coverFrame` の `cropAndScaleWith` 失敗、cover の実体化失敗、`containFrame` の合成失敗で `Logger.error` を呼び、元のフレームを返す。
- 変換失敗の理由は、カメラのピクセルフォーマット、出力サイズ、フィットモードが変わらない限り同じまま継続し得る。
- 0142 の変換仕様では、変換できないフレームを破棄せず元のフレームを送ることが契約になっている。失敗時のフォールバック自体は変更しない。

## 設計方針

- 失敗理由 (plan 失敗、cover の crop / 実体化失敗、contain の合成失敗) と、入力ピクセルフォーマット・出力設定を単位として、同一状態の失敗ログを抑制する。
- 最初の失敗だけ `Logger.warn` で出し、同じ状態が継続している間は `Logger.debug` に落とす。状態が変わったときは再び `Logger.warn` を出す。状態は `CameraVideoFit` 内の lock 付きストレージに保持し、変換成功または設定変更でリセットする。
- 失敗時のフォールバック (元フレームを返す) と、変換できないフレームを送る契約は変更しない。
- ログメッセージは英語のままにする。

## テスト方針

- 実カメラを使わず、未対応ピクセルフォーマットの `CVPixelBuffer` を `CameraVideoFit.convert` に繰り返し渡す。
- `Logger` の出力を収集するテスト用 handler を使い、同じ失敗を複数回発生させても ERROR が毎回出ず、WARN は初回だけであることを確認する。
- 変換成功または設定変更後に失敗が再びログ出力されることを確認する。
- 既存の `CameraVideoFitTests` のフォールバック検証が引き続き通ることを確認する。

## 完了条件

- 同じ変換失敗が連続しても ERROR が毎フレーム出力されず、同じ状態の WARN が初回だけ出力されること。
- 変換失敗時の元フレーム返却と、`RTCVideoSource` へ渡すフレームの契約が変わらないこと。
- `CameraVideoFitTests` にログ抑制の回帰テストが追加され、全テストが通ること。
- `make fmt-lint` / `make lint` / device build / 全 `SoraTests` が成功すること。

## 変更対象ファイル

- `Sora/CameraVideoCapturer.swift` (`CameraVideoFit` の失敗ログ)
- `SoraTests/CameraVideoFitTests.swift` (ログ抑制の回帰テスト)
