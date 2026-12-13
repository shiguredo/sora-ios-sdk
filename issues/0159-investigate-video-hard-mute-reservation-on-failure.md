# setVideoHardMute(true) 失敗後に videoSourceCoordinator のカメラ予約が残る条件を明確にする

- Created: 2026-09-16
- Completed: {YYYY-MM-DD}
- Priority: Low
- Branch: feature/investigate-video-hard-mute-reservation-on-failure
- Polished: 2026-12-13

## 目的

`MediaChannel.setVideoHardMute(true)` が失敗した場合に `videoSourceCoordinator.releaseCamera()` が呼ばれないため、呼び出し前から `.camera` の予約があるときに失敗後もその予約が残る条件と、それが以後の操作へ与える影響を明確にする。

## 現状

- `Sora/MediaChannel.swift` の `setVideoHardMute(true)` は `VideoHardMuteActor.setMute` が成功した後にだけ `videoSourceCoordinator.releaseCamera()` を呼ぶ。失敗時は予約が解放されない。
- `Sora/CameraVideoCapturer.swift` の `VideoSourceCoordinator.beginCamera` は `state == nil` または `.camera` のみを許可する (`State.cameraStarting` は拒否)。一方 `beginScreen` は `state == nil` を要求する。
- このため、失敗後に `.camera` の予約が残ると `setVideoHardMute(false)` は予約を再取得できるが、`startScreenCapture` は `beginScreen` が `.failure(.cameraInUse)` を返して拒否され、`SoraError.mediaChannelError(reason: "camera capture is running on senderStream, call setVideoHardMute(true) before startScreenCapture")` を throw する。失敗後に `.cameraStarting` が残った場合は `setVideoHardMute(false)` の `beginCamera` も nil を返し、`SoraError.mediaChannelError(reason: "screen capture is active, stopScreenCapture before setVideoHardMute(false)")` を throw する。`startScreenCapture` も `.failure(.cameraInUse)` になるため、両方の後続操作が行き詰まり得る。
- この接続の予約の破棄経路は、`setVideoHardMute(true)` 成功時の `releaseCamera()`、接続終了時の `videoSourceCoordinator.revoke()` (`MediaChannel.prepareForDisconnect` と `MediaChannel.deinit`、`PeerChannel.basicDisconnect` が呼び、`.camera` 系の state を nil にする)、`PeerChannel.terminateSenderStream` の `releaseCamera()` である。加えて `Registry.releaseCameraReservations` は同じ送信ストリームの `.camera` のみを解放し、`.cameraStarting` は対象外である (`PeerChannel.initializeCameraVideoCapture` の接続時カメラ奪取と `CameraVideoCapturer.stop` の停止完了時に呼ばれる)。
- `mute = true` の失敗経路は、設定前の拒否 (`operationTracker.begin` と設定前の `checkNotRevoked`)、設定後の所有権不一致 (`"camera is owned by another connection"`)、カメラ停止の直前・直後の取消 (`"video hard mute operation was cancelled"`) である。`VideoHardMuteActor` と `VideoHardMuteOperationTracker` は全接続で共有されるため、`operationTracker.begin` の `"video hard mute operation is in progress"` は別接続の操作中でも発生する。取消は接続終了経路でのみ発生し、`prepareForDisconnect` が `videoHardMuteLease.revoke()` の直後に `videoSourceCoordinator.revoke()` を呼ぶため、取消で失敗した場合も `prepareForDisconnect` の完了後は予約が残らない。どの経路で予約がどの状態 (nil / `.cameraStarting` / `.camera`) に残るかは、失敗の発生位置によって異なる。
- `0136` は `videoEnabled` の復元に限定し、失敗時の `releaseCamera()` の呼び出し可否を変更しない。`0103` は `CameraVideoCaptureCoordinator` / `VideoSourceCoordinator` / `CameraCaptureOwnership` の設計変更をスコープ外にしている。

## 設計方針

- `setVideoHardMute(true)` の各失敗経路について、呼び出し前・失敗後・後続操作時の `VideoSourceCoordinator` の予約状態 (`state` / `generation`) を実装を読んで整理する。対象は `State` の全状態 (nil / `.cameraStarting` / `.camera` / 画面共有系) とし、`.cameraStarting` が残る場合を含める。`setVideoHardMute(true)` 自身は `beginCamera` を呼ばないため、この呼び出しが `.cameraStarting` を残すことはない。`.cameraStarting` は同時に進行する接続時カメラ起動または `setVideoHardMute(false)` の予約が残した場合にだけ観測されるため、どの操作が残した予約かを区別して整理する。
- 予約が残ることが以後の `setVideoHardMute(false)` / `startScreenCapture` / 切断処理 (`MediaChannel.prepareForDisconnect` の `videoSourceCoordinator.revoke()` と `PeerChannel.terminateSenderStream`) へ与える影響を列挙する。取消で失敗した場合に `prepareForDisconnect` が `videoHardMuteLease.revoke()` の直後に `videoSourceCoordinator.revoke()` を呼ぶ順序を確認し、`prepareForDisconnect` の完了後は予約が残らないことと、完了前に取消を観測した場合の予約状態を区別する。
- 失敗時に `releaseCamera()` を呼ぶべきか、残すべきかを判断し、予約と実際のカメラ状態が一致しない場合の扱いを含めて判断根拠を `## 解決方法` に記載する。
- 予約状態をテストから観測する方法を整理する。`VideoSourceCoordinator.isValid(_:)` は保持した予約が現行世代で有効かを返すだけで、現在の `state` を直接は観測できないため、`beginCamera` / `beginScreen` の成否や後続操作の成否を観測手段として整理する。

## 完了条件

- `setVideoHardMute(true)` の各失敗経路で `VideoSourceCoordinator` の予約がどうなるかが一覧になっている。取消経路で `revoke()` により予約が残らないことの確認を含む。
- 失敗後に予約が残ることで利用者が観測できる影響 (後続の `setVideoHardMute(false)` / `startScreenCapture` の成否とそのエラー文言、切断時のクリーンアップ) が明確になっている。
- 失敗時に `releaseCamera()` を呼ぶかどうかの判断と根拠が `## 解決方法` に書かれている。
- 修正が必要と判断した場合は、その修正を本 issue に含めるか別 issue として起票するかを明記する。

## 関連 issue

- `0136`: `setVideoHardMute(true)` 失敗時の `videoEnabled` 復元。失敗時の `releaseCamera()` の扱いを本 issue へ切り出した。
- `0103`: camera state owner への集約。`VideoSourceCoordinator` の設計変更をスコープ外としている。

## 解決方法
