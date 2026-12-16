# カメラ映像変換失敗時のログ出力を抑制する

- Created: 2026-12-04
- Completed: {YYYY-MM-DD}
- Branch: feature/change-camera-video-fit-failure-log
- Polished: 2026-12-17

## 目的

`CameraVideoFit.convert` の変換失敗は元フレームへフォールバックする設計であり、正常系の一部でもある。しかし現在は失敗するたびに `CameraVideoFit` から `Logger.error` を呼ぶため、未対応ピクセルフォーマットやプール枯渇が継続すると 30 / 60 fps で同じエラーログが出続け、ログの可読性とログハンドラの負荷を悪化させる。同じ失敗が連続しても毎フレーム ERROR を出さないようにする。

## 現状

- `Sora/CameraVideoFit.swift` の `CameraVideoFit.convert` は、`plan` の失敗、`coverFrame` の `cropAndScaleWith` 失敗、cover の実体化失敗、`containFrame` の合成失敗で `Logger.error` を呼び、元のフレームを返す。
- 変換失敗の理由は、カメラのピクセルフォーマット、出力サイズ、フィットモードが変わらない限り同じまま継続し得る。
- `CameraVideoFit.convert` と `CameraVideoCapturerHandlers.onCapture` の doc では、変換できないフレームを破棄せず元のフレームを送ることが契約になっている。失敗時のフォールバック自体は変更しない。

## 設計方針

- 失敗理由 (plan 失敗、cover の crop / 実体化失敗、contain の合成失敗) と、入力ピクセルフォーマット・出力設定 (`CameraVideoFitSettings` の幅・高さ・フィットモード) の組を同一状態の単位とし、直前の失敗状態と同じ組の失敗が連続している間だけログを抑制する。
- 最初の失敗だけ `Logger.warn` で出し、同じ状態が継続している間は `Logger.debug` に落とす。組が変わったときは再び `Logger.warn` を出す。変換に成功した場合は状態をクリアし、次の失敗を `Logger.warn` で出す。
- 抑制の状態は `CameraVideoFit` 内の lock 付きストレージに保持する。状態はプロセス全体で共有されるため、テストから状態をリセットできる internal な関数を用意する。
- 失敗時のフォールバック (元フレームを返す) と、変換できないフレームを送る契約は変更しない。
- ログメッセージは英語のままにする。

## テスト方針

- 実カメラを使わず、未対応ピクセルフォーマット (`kCVPixelFormatType_420YpCbCr8Planar`) の `CVPixelBuffer` を `fitMode: .contain` の `CameraVideoFitSettings` で `CameraVideoFit.convert` に繰り返し渡す。
- 既存の `LoggerCapture` で `Logger` の出力を収集し、同じ失敗を複数回発生させても ERROR は出力されず、WARN が初回だけ、2 回目以降は DEBUG だけが出力されることを確認する。
- 変換に成功した後に同じ失敗を発生させると再び WARN が出ること、`CameraVideoFitSettings` の出力サイズまたはフィットモードを変えた後に同じピクセルフォーマットで失敗させると再び WARN が出ることを確認する。テストの先頭では internal なリセット関数で状態を初期化し、テストの実行順に依存しないようにする。
- 既存の `CameraVideoFitTests` のフォールバック検証が引き続き通ることを確認する。

## 完了条件

- 同じ変換失敗が連続しても ERROR は出力されず、同じ状態の WARN が初回だけ、2 回目以降は DEBUG だけ出力されること。
- 変換失敗時の元フレーム返却と、`RTCVideoSource` へ渡すフレームの契約が変わらないこと。
- `CameraVideoFitTests` にログ抑制の回帰テストが追加され、全テストが通ること。
- `make fmt-lint` / `make lint` / device build / 全 `SoraTests` が成功すること。

## 変更対象ファイル

- `Sora/CameraVideoFit.swift` (`CameraVideoFit` の失敗ログと抑制状態)
- `SoraTests/CameraVideoFitTests.swift` (ログ抑制の回帰テスト)
