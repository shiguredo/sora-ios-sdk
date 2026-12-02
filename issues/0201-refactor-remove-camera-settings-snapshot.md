# `CameraSettingsSnapshot` を削除して `CameraSettings` を直接 actor 境界へ渡す

- Created: 2026-12-02
- Completed: {YYYY-MM-DD}
- Branch: feature/refactor-remove-camera-settings-snapshot
- Polished: {YYYY-MM-DD}

## 目的

`CameraSettings` が `Sendable` になったため、ハードミュート解除時のカメラ再起動へ設定を渡すための内部コピー `CameraSettingsSnapshot` は不要になっている。設定項目を追加するたびに写しの更新が必要になる重複をなくし、`CameraSettings` をそのまま actor 境界へ渡す。

## 現状

- `Sora/VideoMute.swift` の `CameraSettingsSnapshot` は `CameraSettings` の `resolution` / `frameRate` / `position` を写し取る内部型で、コメントにも「公開 API の `CameraSettings` は `Sendable` のため、このスナップショットによる値の受け渡しは必須ではない」とある。
- `Sora/MediaChannel.swift` は `CameraSettingsSnapshot(configuration.cameraSettings)` を `VideoHardMuteActor.setMute` に渡している。
- `CameraSettings` は `0123` の完了により `Sendable` になっている。
- `0142` は `CameraSettingsSnapshot` に出力サイズとフィットモードを追加する方針で、`0143` は `deviceID` を追加する方針である。スナップショットを残すと、`CameraSettings` に設定を追加するたびに写しの更新が必要になる。

## 設計方針

- `CameraSettingsSnapshot` を削除し、`VideoHardMuteActor.setMute` / `startCameraVideoCapture` などは `CameraSettings` を直接受け取る。
- `MediaChannel` は `configuration.cameraSettings` をそのまま渡す。
- `CameraSettings` は `Sendable` なので actor 境界を越えられる。`CameraSettings` の `AVCaptureDevice.Position` も `Sendable` であることは `0123` で確認済みである。
- `CameraSettings` は値型なので、actor へ渡した値の変更は actor 内のローカルコピーに閉じる。
- 既存の `VideoHardMuteActor` の挙動は変えず、設定の受け渡し型だけを変更する。

## テスト方針

- `VideoHardMuteActorLeaseTests` / `MediaStreamEnabledOperationTests` の `CameraSettingsSnapshot` を `CameraSettings` に置き換える。
- `CameraSettings` を actor 境界へ渡せることは `SendableConformanceTests` で既に検証されているため、追加のテストは不要とする。既存テストが通ることを確認する。
- 実カメラに依存しないテストで、`setMute` の設定受け渡しが変わらないことを確認する。

## 完了条件

- `CameraSettingsSnapshot` が削除され、`CameraSettings` を直接 `VideoHardMuteActor` へ渡していること。
- `SoraTests` の既存テストが通り、`CameraSettings` の各設定が従来どおりハードミュート解除時の再起動に使われること。
- 公開 API の変更はないため、API baseline の再生成は不要であること。

## 変更対象ファイル

- `Sora/VideoMute.swift`
- `Sora/MediaChannel.swift`
- `SoraTests/VideoHardMuteActorLeaseTests.swift`
- `SoraTests/MediaStreamEnabledOperationTests.swift`

## 前提となる issue

- `0142` / `0143` の完了後に着手する。両 issue が `CameraSettingsSnapshot` に設定を追加するため、先に削除すると手戻りになる。

## 解決方法
