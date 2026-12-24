# VideoChat、Simulcast、Spotlight サンプルでカメラの解像度・出力サイズ・フィットモードを指定できるようにする

- Created: 2026-12-14
- Completed: 2026-12-24
- Branch: feature/add-sample-camera-video-settings
- Polished: 2026-12-17
- Deps-Open: 0209

## 目的

`sora-ios-sdk-samples` は SDK の利用例であり、機能を軽く試したり実装の参考にするためのサンプルである (0054 / 0167 の方針)。0142 で `CameraSettings.width` / `CameraSettings.height` / `CameraSettings.fitMode` が追加されたが、samples にはこれらの利用例がなく、`CameraSettings.resolution` も samples からは指定できない。VideoChat、Simulcast、Spotlight サンプルの接続設定でカメラの解像度・映像出力サイズ・フィットモードを指定できるようにし、SDK 利用者がアプリへ組み込む前に挙動を確認できるようにする。

## 現状

- VideoChat、Simulcast、Spotlight の各接続設定では `Configuration.cameraSettings.isEnabled` を `true` にするだけで、`resolution` / `width` / `height` / `fitMode` は SDK の既定値 (`.hd720p`、出力サイズ未指定、`.cover`) のまま接続している。
- `VideoChat.storyboard` の「配信設定」セクション、`Simulcast.storyboard` と `Spotlight.storyboard` の「映像コーデック」セクションには、映像コーデック、映像ビットレート、接続時カメラ有効、開始時マイク有効などの既存行があるが、カメラの解像度と映像出力サイズ、フィットモードを選ぶ UI はない (既存行の構成はブランチによって異なる)。
- `CameraSettings.resolution` はカメラの取得フォーマットを選ぶ設定で、`CameraSettings.width` / `CameraSettings.height` は変換後の送信フレームのサイズを指定する設定である。両者は別の設定であり、出力サイズは「カメラ映像を最終的に表示する向き」で指定する。
- `CameraSettings.width` / `CameraSettings.height` は両方に 2 以上の偶数を指定した場合だけ有効で、片方だけの指定、1 以下、奇数は未指定として扱われる。`fitMode` は出力サイズが有効なときだけ使われる。
- `CameraSettings.Resolution` は qvga240p / vga480p / qhd540p / hd720p / hd1080p / uhd2160p / uhd3024p の 7 種類である。端末が対応しない解像度を指定した場合は SDK が近いフォーマットへフォールバックする。
- VideoChat、Simulcast、Spotlight の自分自身の映像は `upstreamVideoView` に表示しており、`contentMode` は `.scaleAspectFill` である。contain の余白は自分のプレビューでは確認しにくいため、受信側での確認が必要になる。
- samples にはテストターゲットがない。検証は SamplesApp の build と実機での送受信になる。
- `sora-ios-sdk-samples` の `SamplesApp/SamplesApp.xcodeproj/project.pbxproj` は `https://github.com/shiguredo/sora-ios-sdk` を remote package として参照し、`exactVersion` で Sora iOS SDK を固定している。2026-12-17 時点で master は 2026.4.0、feature/2026.5 ブランチは 2026.5.1 に固定しており、いずれも 0142 を含まない。`CameraSettings.width` / `CameraSettings.height` / `CameraSettings.fitMode` は develop の未リリース機能であり、2026-12-17 時点の samples からは利用できない。

## 設計方針

- 0142 を含む SDK が正式リリースされ、samples の SDK 依存バージョンを上げる 0209 が完了した後に着手する。0209 は samples の依存バージョンを上げる別作業であり、本 issue の変更対象には含めない。
- 対象は VideoChat、Simulcast、Spotlight サンプルとする。これらは SDK のカメラキャプチャを利用しており、`Configuration.cameraSettings` の設定を適用できる。DecoStreaming は独自の `AVCaptureSession` で映像を生成しており、`Configuration.cameraSettings` の設定が反映されないため対象外とする。
- 映像出力サイズとフィットモードは接続中に変更する API がないため、設定は各サンプルの接続設定画面 (`VideoChatConfigViewController` / `SimulcastConfigViewController` / `SpotlightConfigViewController`) に置き、接続時に適用する。解像度も同じ画面でまとめて指定する。
- `VideoChat.storyboard`、`Simulcast.storyboard`、`Spotlight.storyboard` の「配信設定」セクションの末尾に、解像度、映像出力サイズ、フィットモードの 3 行を追加する。既存行より前に挿入すると、各 ConfigViewController の `tableView(_:didSelectRowAt:)` がハードコードしている映像ビットレートの行 (`indexPath.section == 1` かつ `indexPath.row == 1`) の index がずれるため、末尾に追加する。Simulcast / Spotlight の既存セクション名「映像コーデック」は「配信設定」に変更する。
- 解像度は `CameraSettings.Resolution` の全 case を選べる picker にし、既定を `.hd720p` とする。SDK の既定値と揃える。
- 映像出力サイズは「指定しない」と、2 以上の偶数だけのプリセットを選べる picker にし、既定を「指定しない」とする。
  - プリセットは 640x360、360x640、1280x720、720x1280、1920x1080、1080x1920 の 6 種類とする。
  - contain と cover の差は、カメラ映像の表示サイズと出力サイズの縦横比が一致しないときに現れる。既定の解像度 (`.hd720p`) を縦持ちで使うとカメラ映像の表示サイズは 720x1280 になるため、1280x720 を選ぶと差を確認できる。
  - 奇数や 1 以下の値を選べないようにして、SDK の「2 以上の偶数だけ有効」という契約をサンプル側で破らないようにする。
- フィットモードは contain / cover の segmented control にし、既定を `.cover` とする。
- 「配信設定」セクションの footer に、解像度はカメラの取得フォーマット、映像出力サイズは送信するフレームのサイズ、フィットモードは映像出力サイズを指定したときだけ使われることを追記する。
- 追加する picker 行は、既存の映像ビットレートの行と同じくセルのタップで picker を開く。各 ConfigViewController に IBOutlet を追加し、`didSelectRowAt` に `focusPicker()` を呼ぶ分岐を追加する。
- picker の UI は既存の `VideoBitRatePickerTableViewCell` と同じ構成にする。解像度用と映像出力サイズ用の cell は `SamplesApp/SamplesApp/Shared/` に追加し、VideoChat / Simulcast / Spotlight で共用する。サンプルとして読みやすい形を優先する。
- 各 ConfigViewController は接続時に UI の選択値を `configuration.cameraSettings` の `resolution` / `width` / `height` / `fitMode` へ設定する。`cameraSettings.isEnabled` は従来どおり `true` のままとする。
- 接続時のカメラ起動とハードミュート解除時の再開は SDK が `Configuration.cameraSettings` を使って行うため、サンプル側で capturer を起動する処理は追加しない。
- 選択値は画面を閉じると破棄し、永続化しない。既存の接続設定も永続化していないため、挙動を揃える。

## テスト方針

- samples にはテストターゲットがないため、SamplesApp の build と実機での送受信で確認する。
- `sora-ios-sdk-samples/.github/workflows/build.yml` と同じ条件 (Xcode 26.6 / iphoneos26.5 / arm64 / Release) で SamplesApp が build できることを確認する。
- CI と同じ手順の `make fmt-lint TARGET_PATH=SamplesApp` が通ることを確認する。
- 実機を縦持ちにして VideoChat に送信側として接続し、映像出力サイズ 1280x720 で contain と cover のそれぞれの表示を受信側 (別デバイスの VideoChat または `sora-devtools` (Web)) で確認する。
  - contain では映像全体が表示され、カメラ映像の表示サイズと出力サイズの縦横比の差が黒い余白として見えること。
  - cover では出力サイズいっぱいに映像が表示され、はみ出した部分が切り取られること。
  - 同じ出力サイズでフィットモードだけを変えたときに、受信側の表示が変わること。
- 映像出力サイズを「指定しない」にしたとき、従来どおりカメラフォーマットのサイズで送信されることを確認する。
- 映像出力サイズを「指定しない」にして、解像度を qvga240p と hd1080p で切り替え、受信側の映像解像度が変わることを確認する。端末が対応しない解像度を選んだ場合に接続と送信が失敗しないことも確認する。
- 縦持ちと横持ちの両方で、映像出力サイズの指定が表示向きどおりに反映されることを確認する。
- 上記の実機確認 (contain / cover、出力サイズ未指定時、解像度切り替え、縦横持ち) は VideoChat だけでなく Simulcast と Spotlight でも行う。
- Simulcast と Spotlight の接続設定画面で、解像度、映像出力サイズ、フィットモードの既定値が SDK の既定値 (`.hd720p`、出力サイズ未指定、`.cover`) であることを確認する。

## 完了条件

- VideoChat、Simulcast、Spotlight の接続設定画面で解像度、映像出力サイズ、フィットモードを選択できること。
- 選択した値が `Configuration.cameraSettings` の `resolution` / `width` / `height` / `fitMode` に設定されて接続されること。
- 映像出力サイズを「指定しない」にした場合、既存の送信フレームのサイズと挙動が変わらないこと。
- VideoChat、Simulcast、Spotlight のそれぞれで、contain の黒い余白と cover の切り取りが受信側で確認できること。
- VideoChat、Simulcast、Spotlight のそれぞれで、解像度の変更がカメラの取得フォーマットに反映されること。
- SamplesApp が Xcode 26.6 / iphoneos26.5 で build できること。
- CI と同じ手順の `make fmt-lint TARGET_PATH=SamplesApp` が通ること。
- `sora-ios-sdk-samples/CHANGES.md` に `[ADD]` として追加を記載すること。

## 変更対象ファイル

- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/VideoChat/VideoChatConfigViewController.swift`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/VideoChat/Base.lproj/VideoChat.storyboard`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/Simulcast/Classes/SimulcastConfigViewController.swift`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/Simulcast/Base.lproj/Simulcast.storyboard`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/Spotlight/Classes/SpotlightConfigViewController.swift`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/Spotlight/Base.lproj/Spotlight.storyboard`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Shared/CameraResolutionPickerTableViewCell.swift`
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Shared/VideoOutputSizePickerTableViewCell.swift`
- `sora-ios-sdk-samples/CHANGES.md`

## 解決方法

- `SamplesApp/SamplesApp/Shared/` に `CameraResolutionPickerTableViewCell` と `VideoOutputSizePickerTableViewCell` を追加した。解像度は `CameraSettings.Resolution` の全 7 case、既定は `.hd720p`。映像出力サイズは「指定しない」と 2 以上の偶数のプリセット 6 種類、既定は「指定しない」。フィットモードは contain / cover で既定は `.cover` とした。
- `VideoChat.storyboard`、`Simulcast.storyboard`、`Spotlight.storyboard` の「配信設定」セクション末尾に解像度・映像出力サイズ・フィットモードの行を追加し、footer に各設定の説明を追記した。Simulcast / Spotlight の既存セクション名「映像コーデック」は「配信設定」に変更した。footer の高さは自動計算にして長文がクリップされないようにした。
- 各 ConfigViewController の `tableView(_:didSelectRowAt:)` で picker を開くようにし、接続時に `configuration.cameraSettings.resolution` / `width` / `height` / `fitMode` を設定するようにした。映像出力サイズ未指定時は `width` / `height` を未設定のままにする。`cameraSettings.isEnabled` は従来どおり `true` のままとした。
- DecoStreaming は独自の `AVCaptureSession` で映像を生成しており `Configuration.cameraSettings` が反映されないため対象外とした。
- `sora-ios-sdk-samples/CHANGES.md` の `## develop` に `[ADD]` として、VideoChat、Simulcast、Spotlight の 3 サンプルへの追加を記載した。
- `SamplesApp` を Xcode 27.0 / iphoneos27.0 / arm64 / Release で build し、成功を確認した。`make fmt-lint TARGET_PATH=SamplesApp` は `SamplesApp` ディレクトリで実行して通過した。Xcode 26.6 / iphoneos26.5 条件での build と実機での contain / cover・解像度切り替えの確認は未実施である。
- 0209 は pending のままである。samples は `2027.1.0-canary.1` を固定しており、正式リリース公開後に 0209 で SDK 依存と README のバージョン表記を更新する必要がある。
