# `CameraSettingsSnapshot` を削除して `CameraSettings` を直接 actor 境界へ渡す

- Created: 2026-12-02
- Completed: {YYYY-MM-DD}
- Branch: feature/refactor-remove-camera-settings-snapshot
- Polished: 2026-12-17
- Deps-Closed: 0142, 0143

## 目的

`CameraSettings` が `Sendable` になったため、ハードミュート解除時のカメラ再起動へ設定を渡すための内部コピー `CameraSettingsSnapshot` は不要になっている。設定項目を追加するたびに写しの更新が必要になる重複をなくし、`CameraSettings` をそのまま actor 境界へ渡す。

## 現状

- `Sora/VideoMute.swift` の `CameraSettingsSnapshot` は `CameraSettings` の `resolution` / `frameRate` / `position` / `deviceID` と `videoFitSettings` を写し取る内部型で、コメントにも「公開 API の CameraSettings は Sendable のため、このスナップショットによる値の受け渡しは必須ではない。」とある。
- `Sora/MediaChannel.swift` は `CameraSettingsSnapshot(configuration.cameraSettings)` を `VideoHardMuteActor.setMute` に渡している。`setVideoHardMute(_:)` の有効化と無効化の両経路で渡している。
- `CameraSettings` は `0123` の完了により `Sendable` になっている。
- `0142` で `CameraSettingsSnapshot` に出力サイズとフィットモード (`videoFitSettings`) が追加され、`0143` で `deviceID` が追加された。両 issue は完了しているが、スナップショットを残すと `CameraSettings` に設定を追加するたびに写しの更新が必要になる。

## 設計方針

- `CameraSettingsSnapshot` を削除し、`VideoHardMuteActor.setMute` / `restartCameraVideoCapture` / `startCameraVideoCapture` は `CameraSettings` を直接受け取る。
- `MediaChannel` は `configuration.cameraSettings` をそのまま渡す。
- `CameraSettings` は `Sendable` なので actor 境界を越えられる。`CameraSettings` の `AVCaptureDevice.Position` も `Sendable` であることは `0123` で確認済みである。
- `CameraSettings` は値型なので、actor へ渡した値の変更は actor 内のローカルコピーに閉じる。
- 既存の `VideoHardMuteActor` の挙動は変えず、設定の受け渡し型だけを変更する。

## テスト方針

- `VideoHardMuteActorLeaseTests` / `MediaStreamEnabledOperationTests` の `CameraSettingsSnapshot` を `CameraSettings` に置き換える。`VideoHardMuteActorLeaseTests` の `makeDependencies` が返す `cameraSettings` も `CameraSettings` にする。
- `SoraTests/CameraSettingsTests.swift` の `CameraSettingsSnapshot` を検証するテスト (`testSnapshotCopiesDeviceID` / `testSnapshotKeepsNilDeviceID` / `testSnapshotCopiesVideoFit` / `testSnapshotDoesNotResolveInvalidVideoFit`) は、スナップショットの削除に伴い削除する。`CameraSettings` の `deviceID` と `videoFitSettings` は既存の `CameraSettingsTests` で検証され、出力サイズの解決は `CameraVideoFitTests` でも検証されている。
- `CameraSettings` を actor 境界へ渡せることは `SendableConformanceTests` で既に検証されているため、追加のテストは不要とする。既存テストが通ることを確認する。
- 実カメラに依存する設定の使用経路は型の置き換えで変更しないことをコードレビューで確認し、実カメラを使う追加の確認は不要とする。

## 完了条件

- `CameraSettingsSnapshot` が削除され、`CameraSettings` を直接 `VideoHardMuteActor` へ渡していること。
- `SoraTests` の既存テストが通り、`CameraSettingsSnapshot` が写し取っていた設定 (`resolution` / `frameRate` / `position` / `deviceID` / 出力サイズ / フィットモード) が従来どおりハードミュート解除時の再起動に使われること。
- 公開 API の変更はないため、API baseline の再生成は不要であること。

## 変更対象ファイル

- `Sora/VideoMute.swift`
- `Sora/MediaChannel.swift`
- `SoraTests/VideoHardMuteActorLeaseTests.swift`
- `SoraTests/MediaStreamEnabledOperationTests.swift`
- `SoraTests/CameraSettingsTests.swift`

## 解決方法
