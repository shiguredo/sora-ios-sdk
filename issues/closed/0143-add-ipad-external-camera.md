# iPad の外部 USB カメラに対応する

- Created: 2026-09-10
- Completed: 2026-12-02
- Branch: feature/add-ipad-external-camera
- Polished: 2026-12-02
- Reporter: @miosakuma

## 目的

iPadOS 17.0 以降の iPad では USB 接続の UVC 外部カメラが利用できる。 Sora iOS SDK でも外部カメラを映像入力ソースとして選択し、通常のカメラと同じように配信できるようにする。

現状はアプリ側で `CameraVideoCapturer` の生成、送信ストリームへの接続、開始と停止をすべて自前で管理しないと外部カメラを利用できない。

## 現状

- `Sora/CameraVideoCapturer.swift` の `CameraVideoCapturer.devices` は `RTCCameraVideoCapturer.captureDevices()` をそのまま返す。 現行の libwebrtc m156.8078.5.1 でも `RTCCameraVideoCapturer.captureDevices()` は `AVCaptureDeviceTypeBuiltInWideAngleCamera` のみを列挙するため、外部カメラが一覧に含まれない (`Package.swift` の `libwebrtcVersion` と libwebrtc の `RTCCameraVideoCapturer.m` の `captureDevices` を確認済み) 。
  - 一方で `RTCCameraVideoCapturer.startCapture(with:format:fps:)` は任意の `AVCaptureDevice` を扱えるため、外部カメラの起動自体は技術的には可能である。
- 接続時のカメラ選択は `CameraSettings.position` の `.front` / `.back` のみを有効値として扱う。 外部カメラの `AVCaptureDevice.position` は `.unspecified` になるため、 `Sora/PeerChannel.swift` の `initializeCameraVideoCapture` では外部カメラを選択できない (`.unspecified` はエラーとして扱われる) 。
- `MediaChannel.setVideoHardMute(_:)` の解除時は、保存済みの capturer があればそれを restart するが、無い場合は `CameraSettings.position` からカメラを選ぶ (`Sora/VideoMute.swift` の `startCameraVideoCapture`) 。 外部カメラを接続経路で起動できないため、保存済みの capturer が無い解除経路では外部カメラを開始できない。
- `CameraVideoCapturer.flip(_:completionHandler:)` は `device.position` が `.front` 以外なら `.front` を切り替え先にするため、手動で起動した外部カメラでは front カメラへ切り替わる (`Sora/CameraVideoCapturer.swift` の `flipUncoordinated`) 。
- アプリ側で `AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)` を使うと外部カメラの `AVCaptureDevice` を取得できることは実機で確認済みである。 ただし、そのデバイスを SDK の接続フローへ渡す公開 API がなく、 `CameraVideoCapturer(device:)` と `MediaChannel.senderStream` を組み合わせた手動運用では接続時の初期化、切断時の停止、ハードミュートをアプリが管理することになる。

## 設計方針

- `CameraVideoCapturer.devices` に外部カメラを含める。 `RTCCameraVideoCapturer.captureDevices()` の結果へ `AVCaptureDevice.DiscoverySession` で取得した `.external` のデバイスを `uniqueID` の重複を除いて追加する。
  - `AVCaptureDevice.DeviceType.external` は iOS 17.0 以降でのみ利用できるため `#available(iOS 17.0, *)` で分岐する。 SDK の最小対応バージョン (iOS 14) は変更しない。
- `CameraSettings` に `deviceID: String?` を追加する。 既定値は `nil` とし、既存の `CameraSettings(...)` 呼び出しは変更不要 (ソース互換) とする。 `AVCaptureDevice.uniqueID` を指定する API とし、指定時は `position` より優先する。 外部カメラは `position` で特定できないため、外部カメラを使う場合は `deviceID` を指定する。
  - `CameraSettingsSnapshot` にも `deviceID` を追加する。 `CameraSettings` は `0123` の完了により `Sendable` になった。 `CameraSettingsSnapshot` を廃止して `CameraSettings` をそのまま actor 境界へ渡す形への変更は、0142 の完了後に `0201` で扱い、本 issue では `deviceID` をスナップショットへ引き継ぐ現行方針を維持する。
  - `PeerChannel.initializeCameraVideoCapture` と `VideoMute.startCameraVideoCapture` の両方で `deviceID` から `CameraVideoCapturer.devices` を検索し、見つかった `AVCaptureDevice` から `CameraVideoCapturer(device:)` を生成する。 `deviceID` が未指定の場合は現状どおり `position` から front / back を選ぶ。
  - `deviceID` に一致するデバイスが見つからない場合は、 front / back が見つからない場合と同じ扱いにしてカメラを起動しない ( `PeerChannel` の経路ではエラーログを出力し、 `VideoMute` の経路ではエラーを返す) 。
- `CameraVideoCapturer.flip(_:completionHandler:)` は `device.position` が `.front` / `.back` 以外の場合はエラーを返す。 外部カメラには front / back の区別がないため。
- 外部カメラは物理的に回転させられるため、回転補正に `AVCaptureDevice.RotationCoordinator` などが必要になる可能性がある。 本 issue では外部カメラの選択と送信までを対応し、回転補正は実機確認の結果に応じて別 issue で扱う。
- カメラ以外の映像入力ソースの抽象化 (0053) とは別に、既存の `CameraVideoCapturer` の枠組みで外部カメラを扱う。
- 公開 API の doc コメントと `skills/sora-ios-sdk/SKILL.md` のカメラ設定の説明に、外部カメラは iOS / iPadOS 17.0 以降で利用できることと `deviceID` の指定方法を追記する。 対象は `CameraVideoCapturer.devices` (外部カメラを含む一覧であること) 、 `CameraVideoCapturer.device(for:)` (`.front` / `.back` のみを対象とし、外部カメラは `devices` から `uniqueID` で検索すること) 、 `CameraSettings.deviceID` (プロパティと `init` の引数。`AVCaptureDevice.uniqueID`、`position` より優先、iOS / iPadOS 17.0 以降の外部カメラ向け) 、 `CameraSettings.position` (`deviceID` が指定された場合は使われないこと) 、 `CameraVideoCapturer.flip` (`.front` / `.back` 以外はエラー) の doc コメントとする。 sora-ios-sdk-doc の `camera.rst` は別リポジトリのため、本 issue の PR では更新せず、別途追記する。
- `CHANGES.md` に ADD と CHANGE を記載する。

## テスト方針

- `CameraSettings.deviceID` の設定と取得、`CameraSettingsSnapshot` が `deviceID` を保持することを `SoraTests` で検証する。 モックやスタブは使用しない。
- 外部カメラの列挙、選択、送信、ハードミュート、`flip` のエラーは Simulator では確認できないため、 iPadOS 17.0 以降の実機 iPad と USB 外部カメラで確認する。
- `deviceID` を指定しない場合の front / back の接続、`flip`、ハードミュートが変わらないことを既存テストと実機で確認する。
- iOS 16 以前の実機または Simulator で外部カメラ向けの分岐が無効になり、既存の挙動が変わらないことを確認する。

## 完了条件

- iPadOS 17.0 以降の iPad に外部カメラを接続したとき、`CameraVideoCapturer.devices` に外部カメラが含まれること。
- `CameraSettings.deviceID` に外部カメラの `uniqueID` を指定して接続すると、外部カメラの映像が送信されること。
- `MediaChannel.setVideoHardMute(_:)` が外部カメラで動作すること。
- 外部カメラで `CameraVideoCapturer.flip(_:completionHandler:)` を実行するとエラーになり、クラッシュしないこと。
- `deviceID` を指定しない場合の front / back の挙動と、iOS 16 以前の挙動が変わらないこと。
- `CameraVideoCapturer.devices` / `CameraVideoCapturer.device(for:)` / `CameraSettings.deviceID` / `CameraSettings.position` / `CameraVideoCapturer.flip` の公開 API の doc コメントを更新すること。
- `skills/sora-ios-sdk/SKILL.md` のカメラ設定の説明に `deviceID` と iOS / iPadOS 17.0 以降の制約が記載されていること。
- 公開 API の追加 ( `CameraSettings.deviceID` ) に伴い、 `make api-baseline` で `TestConsumers/Swift6Consumer/ApiBaseline/` を再生成し、 `make api-check-fresh` が通ること (CODEBASE.md の運用に従う)。
- `CHANGES.md` に CHANGE と ADD を記載すること。

## 変更対象ファイル

- `Sora/CameraVideoCapturer.swift`
- `Sora/PeerChannel.swift`
- `Sora/VideoMute.swift`
- `TestConsumers/Swift6Consumer/ApiBaseline/`: `make api-baseline` による公開 API baseline の再生成
- `skills/sora-ios-sdk/SKILL.md`: カメラ設定の説明の更新
- `SoraTests/` (追加するテスト)
- `CHANGES.md`
- 別リポジトリ: `sora-ios-sdk-doc` の `camera.rst` に外部カメラと `deviceID` の説明を別途追記する (本 issue の PR には含めない)。

## 解決方法

- `CameraVideoCapturer.devices` に、 iPadOS 17.0 以降 (USB-C 搭載 iPad) の外部カメラを `AVCaptureDevice.DiscoverySession` で追加し、 `uniqueID` の重複を除いて返すようにした。
- `CameraSettings.deviceID` と `CameraSettingsSnapshot.deviceID` を追加した。 `deviceID` は `position` より優先し、外部カメラは `AVCaptureDevice.uniqueID` で選択する。指定した `deviceID` が見つからない場合は `position` にフォールバックせず、接続経路ではエラーログのみを出力し、ハードミュート解除の経路では `SoraError.cameraError` を返す。
- `CameraVideoCapturer.resolveCapturer(deviceID:position:)` を追加し、接続時、ハードミュート解除時、 `flip` の切り替え先解決で共通利用するようにした。
- `PeerChannel.initializeCameraVideoCapture` では、カメラ操作の直列化区間に入る前に `deviceID` を解決してカメラ開始予約を取得し、キュー待ちの間に `startScreenCapture` が画面共有の予約を取得できないようにした。解決とフォーマット決定に失敗した場合は、予約を取得する前に処理を終えるため、既存の current と予約を変更しない。
- `CameraVideoCapturer.flip(_:completionHandler:)` は `position` が `.front` / `.back` 以外 (外部カメラ) の場合に `SoraError.cameraError` を返すようにした。
- `CameraVideoCapturer.devices` / `device(for:)` / `CameraSettings.deviceID` / `CameraSettings.position` / `flip` の doc コメントと、 `skills/sora-ios-sdk/SKILL.md` のカメラ設定の説明を更新した。
- `SoraTests/CameraSettingsTests.swift` を追加し、 `deviceID` の既定値・設定・取得と `CameraSettingsSnapshot` の写し取りを検証した。 `SoraTests/CameraVideoCapturerTests.swift` に flip の切り替え先、 capturer 解決の失敗経路、実機用の deviceID 優先・外部カメラ列挙のテストを追加した。 `SoraTests/ConnectionConfigurationSnapshotTests.swift` に接続時設定の凍結確認を追加した。
- `TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` に `CameraSettings.deviceID` と `init` の引数追加を反映し、 `CHANGES.md` の `## develop` に [ADD] と [CHANGE] を追記した。

外部カメラの列挙・選択・送信・ハードミュート・`flip` のエラーは Simulator では確認できないため、 iPadOS 17.0 以降の iPad と USB 外部カメラでの実機確認が必要である。 本対応ではシミュレータでのビルドと全テスト、 Xcode 27.0 で生成した公開 API dump と baseline の `CameraSettings` ノードの一致、公式環境 (Xcode 26.6 / iphoneos26.5) での `make api-baseline` の差分なしと `make api-check-fresh` の成功までを確認した。

## 実機確認

- 端末: iPad Air (第 5 世代) / iPadOS 27.2.1
- 外部カメラ: ELECOM 2MP Webcam (UVC、 `AVCaptureDevice.DeviceType.external`)
- 確認日: 2026-12-02, 2026-12-03
- 確認内容:
  - `CameraVideoCapturer.devices` に外部カメラが含まれること
  - 外部カメラの `uniqueID` を `CameraSettings.deviceID` に指定し、 `position` より優先して同じデバイスが解決されること
  - 外部カメラで `start` / `stop` が成功し、 `isRunning` と `current` が正しく更新されること
  - 外部カメラでフレームが生成されること
  - 外部カメラで `flip` が `SoraError.cameraError` を返すこと
  - `MediaChannel.setVideoHardMute(true)` で外部カメラが停止し、 `setVideoHardMute(false)` で再開すること
  - `initialCameraEnabled = false` で接続し、カメラ未起動から `setVideoHardMute(true)` → `setVideoHardMute(false)` を呼ぶと、 `CameraSettings.deviceID` の外部カメラが開始され、 `CameraVideoCapturer.current` の uniqueID が一致して `isRunning` が true になること
  - `deviceID` 未指定の内蔵カメラで front から back への `flip` が成功すること
  - quickstart から Sora サーバーに接続し、外部カメラの映像がリモートで受信されること
- 注意:
  - Xcode 27 の Device Hub で実機画面を表示している間は、 Device Hub がカメラとマイクを占有するため、 アプリはカメラ映像を取得できない。 iPad の Camera アプリも黒くなる。 実機確認は Device Hub の画面表示を閉じ、 iPad 上でアプリを直接起動して行う。
  - 外部カメラと前面カメラの両方で maxY=16 の黒一色フレームが発生し、 luma テストが失敗した。 iPad の再起動後に外部カメラの映像がリモートで受信できることを確認した。
  - quickstart ではリモート映像が受信できてもローカルプレビューが表示されないことがあった。 送信ストリームのレンダラー設定タイミングによる quickstart 側の問題で、 外部カメラの送信経路とは別である。
  - 参考: [Interacting with your app in Device Hub](https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub#Handle-camera-and-microphone-access-conflicts-on-physical-devices)
- 未確認:
  - iOS 16 以前の実機または Simulator (iOS 16 ランタイムが無いため)
  - 外部カメラの抜線・再接続 (本 issue の範囲外)
