# 接続時のカメラ起動が別接続のカメラを無通知で停止して奪う

- Created: 2026-09-17
- Completed:
- Priority: Low
- Branch: feature/fix-camera-takeover-on-connect
- Polished: 2026-09-23

## pending にした理由

2026-12-13 時点で、本 issue は設計判断待ちである。設計方針は 3 案 (接続時カメラ起動を所有権 guard で拒否 / 譲渡を仕様として維持して前の接続へ通知 / 譲渡を明示的なオプションにする) のまま未決定であり、どの案を採るかで変更対象・公開 API・完了条件が変わる。実装者に選択を委ねると同じ issue から異なる設計の変更が入り得るため、方針を確定するまで実装に着手できない。

各案を現行コードと突き合わせた結果は次のとおり。

- 拒否する案: `Sora/PeerChannel.swift` の `initializeCameraVideoCapture` に所有権 guard を追加すれば停止は防げるが、接続経路のカメラ起動失敗は `Logger.error` だけで利用者へ返らない (`failed to initialize camera` / `CameraVideoCapturer.format failed` / `camera capture cannot start while screen capture is reserved` の各経路と同じ)。「要求した側に拒否が通知されること」を満たすには、`onConnect` に `SoraError.cameraError` を返して接続を失敗させるか、新しいイベント / handler を追加するかの判断が必要であり、いずれも接続の成否または公開 API の意味を変える。
- 譲渡を維持する案: 停止前に前の接続の `MediaStream.videoEnabled` を `false` に確定して `MediaStreamHandlers.onSwitchVideo(false)` を発火させる実装は可能だが、`0098` と `0103` が確立した「別接続が使用中のカメラを停止・再開しない」という `VideoHardMuteActor` の不変条件と、接続経路だけを例外として許すことを仕様として明記する必要がある。本 issue の目的にある「奪う挙動」の扱いとも調整が必要になる。
- 明示的なオプション案: 公開設定 (`Configuration` または `CameraSettings`) に項目を追加する必要があり、既定値と既存利用者への影響を決める必要がある。`Priority: Low` の根拠 (複数接続でカメラを同時に使うユースケースが未確認) に対して、公開 API を増やす判断の材料が無い。

現行コードの事実確認は次のとおり。

- `Sora/PeerChannel.swift` の `initializeCameraVideoCapture` は、`CameraVideoCapturer.current` の `stream` が自分の送信ストリームと異なる場合に `stopForSDK()` で停止し、`VideoSourceCoordinator.releaseCameraReservations(for:excluding:)` で前の接続の予約を解放してから `startForSDK` で自分の送信ストリームへ付け替える。強奪は現行実装でも再現する。
- `Sora/VideoMute.swift` の `VideoHardMuteActor.setMute` は `currentCapturer.stream === senderStream.stream` を満たさない場合に `camera is owned by another connection` を throw する。接続経路とハードミュート経路の可否判定は現行でも逆のままである。
- `CameraCaptureOwnership` は `Sora/MediaChannel.swift` の init で接続ごとに生成され、`Sora/PeerChannel.swift` の `initializeCameraVideoCapture` の `clear(ifOwnedBy:)` は奪う側の接続が保持する所有情報だけを対象にする。前の接続の所有情報は残るため、本 issue の現状にあった「前の接続の所有情報を破棄する」という記述は誤りだった (修正済み)。
- `CameraVideoCapturerHandlers.onStop` は停止時点の `CameraVideoCapturer.stream` を読めるため、利用者が自分の送信ストリームと照合すれば停止を識別できる。SDK が接続単位の通知を提供していない点だけが問題である (現状の記述を修正済み)。

以上から、バグ自体は現行実装に存在するが、どの設計を採るかと、拒否をどう通知するかが未決定である。`Priority: Low` の根拠であるユースケースも未確認のため、方針を決めずに実装すると手戻りや公開 API の後方互換性の問題を生む。設計方針を確定できた時点で reopened にして実装する。

## 目的

カメラを要求して接続した接続が、既に別接続が使用中のカメラを停止して奪う挙動と、奪われた側に何も通知されない挙動について、採用する設計方針を決定したうえで一貫した挙動にする。

`setVideoHardMute` は「別接続が使用中のカメラ」を `camera is owned by another connection` で拒否するのに対し、`Sora.connect` の接続時カメラ起動は同じ要求を強奪として通す。同じ意図の操作が API によって逆の結果になる状態について、どちらの挙動を採るかを明示する。

## 現状

`Sora/PeerChannel.swift` の `initializeCameraVideoCapture` は、`CameraVideoCapturer.current` が存在し、その `stream` が自分の送信ストリームと異なる場合、`stopForSDK()` で動作中のカメラを停止してから自分のカメラを起動する。停止後は `VideoSourceCoordinator.releaseCameraReservations(for:excluding:)` が前の接続のカメラ予約を解放し、新しい接続の `startForSDK` が `CameraVideoCapturer.stream` を新しい接続の送信ストリームへ付け替えるため、実効的な所有は新しい接続へ移る。`CameraCaptureOwnership` は接続ごとに生成されるインスタンスであり、この経路の `clear(ifOwnedBy:)` は奪う側の接続が保持する所有情報だけを対象にするため、奪われた側の所有情報は残る。

`Sora/VideoMute.swift` の `VideoHardMuteActor.setMute` は同じ状況を `camera is owned by another connection` で拒否する。つまり「別接続がカメラを使用中に、もう 1 つの接続がカメラを欲しがる」という同じ要求に対して、接続経路は強奪、ハードミュート経路は拒否という逆の結果になる。

奪われた側には接続レベルの通知が無い。`MediaStream.videoEnabled` は `true` のまま、`MediaStreamHandlers` のコールバックも発火しない。SDK が提供するカメラの通知はプロセス全体で共有される `CameraVideoCapturerHandlers` の `onStop` だけであり、接続単位の通知は無い。`onStop` の引数の `CameraVideoCapturer.stream` は停止時点で奪われた側の送信ストリームを指したままなので、利用者が自分で `capturer.stream` を自分の送信ストリームと照合すれば停止を識別できるが、SDK はその照合を代行しない。奪われた接続の `setVideoHardMute(true)` は `camera is owned by another connection` で失敗するため、ソフトミュートと切断以外に映像を止める手段が無くなる。

`initializeCameraVideoCapture` には doc コメントが無く、この譲渡仕様はコードを読まないと分からない。`0098` はこの経路を capturer 混線の迂回経路として `0103` へ先送りし、`0103` は owner 経由の読み取りに変更したが可否判定は変えていない。

## 再現手順

実機で同一プロセスに sender role の接続を 2 本作り、1 本目でカメラを起動した状態で 2 本目を `initialCameraEnabled = true` で接続する。

1. A を `initialCameraEnabled = true` で接続し、カメラが動作していることを確認する
2. B を `initialCameraEnabled = true` で接続する
3. A のカメラが停止し (`succeeded to stop`)、続けて B のカメラが起動する (`succeeded to start`)
4. A の `MediaStream.videoEnabled` は `true` のまま変化しない
5. B がカメラを解放しても A は自動的にカメラを取り戻さない

## 設計方針

次のいずれを採用するかは未決定であり、方針を確定するまでは実装しない。判断材料と未決定の理由は「pending にした理由」に記録する。

- 接続時カメラ起動も所有権 guard で拒否し、要求した側にも拒否を通知する
- 譲渡を仕様として維持する場合、譲渡時に前の接続へ通知し `videoEnabled` を `false` にする
- 譲渡を明示的なオプションにする

いずれの場合も `initializeCameraVideoCapture` の doc コメントと `skills/sora-ios-sdk/SKILL.md` に挙動を明記する。

## 優先度根拠

複数接続でカメラを同時に使う具体的なユースケースが現時点で確認できていないため Low とする。実機での再現は可能で、発生すると映像が無通知で止まるため、ユースケースが見つかった時点で優先度を見直す。

## 完了条件

- 設計方針を確定した後に、接続時カメラ起動の可否判定と通知が、選択した設計方針に一致していること
  - 譲渡を拒否する場合: 接続時カメラ起動も `setVideoHardMute` と同じく「別接続が使用中のカメラ」を拒否し、要求した側に拒否が通知されること
  - 譲渡を許す場合: 譲渡が仕様として文書化され、譲渡時に前の接続へ通知されること
- 譲渡を許す設計方針を選んだ場合、譲渡が起きたときに前の接続が検知できること (通知または `videoEnabled` の更新)
- 上記が `initializeCameraVideoCapture` の doc コメントと `skills/sora-ios-sdk/SKILL.md` に記載されていること
- 実機で再現手順を通し、選択した設計方針の期待どおりの結果になること
- 追加したテストと既存テストがすべて成功すること

## 解決方法
