# 送信するカメラ映像の出力サイズ指定と contain / cover に対応する

- Created: 2026-09-10
- Completed: {YYYY-MM-DD}
- Branch: feature/add-camera-video-fit
- Polished: 2026-12-02

## 目的

送信するカメラ映像の出力サイズを指定し、カメラ映像をそのサイズへどのように収めるかを CSS の object-fit 相当の contain / cover で選べるようにする。利用者から、送信するカメラ映像のサイズと縦横比の扱いを指定したいという要望が挙がっている。カメラの取得フォーマットの縦横比と、アプリが送信したい映像の縦横比が一致しない場合に、切り取り (cover) と余白 (contain) の扱いを SDK 側で統一できるようにする。

## 現状

- `Configuration.cameraSettings` の `CameraSettings` (定義は `Sora/CameraVideoCapturer.swift`) で指定できるのは取得解像度 (`resolution`)、フレームレート、カメラ位置、カメラの有効無効、外部カメラの `deviceID` のみで、送信する映像の出力サイズや縦横比を指定する API は無い。
- `CameraVideoCapturer` は `RTCCameraVideoCapturer.startCapture(with:format:fps:)` に `AVCaptureDevice.Format` を渡すため、カメラが出力するフォーマットのサイズがそのまま送信フレームのサイズになる。
- カメラのフレームは `CameraVideoCapturerDelegate.capturer(_:didCapture:)` から `MediaStream.send(videoFrame:)` へ渡される。`MediaStream.send(videoFrame:)` は `videoFilter` を適用した後に `RTCVideoSource.capturer(_:didCapture:)` へフレームを渡し、SDK 標準でサイズ指定や切り取りを行う仕組みは無い。
- `CameraVideoCapturer.handlers.onCapture` と `VideoFilter` を使えば利用者がフレームを差し替えられるが、contain / cover の計算とバッファ生成は利用者側の実装になる。
- `RTCVideoSource.adaptOutputFormatToWidth:height:fps:` は指定サイズへの縮小と縦横比に合わせた切り取り (cover 相当) を行うが、SDK からは呼ばれていない。contain の余白生成と拡大には対応していない。
- WebRTC の `RTCVideoFrameBuffer` プロトコルには任意実装の `cropAndScaleWith:offsetY:cropWidth:cropHeight:scaleWidth:scaleHeight:` があり、`RTCCVPixelBuffer` が実装している。このメソッドは元の pixel buffer を共有したまま crop と adapted サイズだけを変えた view を返す。

## 設計方針

- `Sora/CameraVideoCapturer.swift` の `CameraSettings` に映像の出力サイズ (`width` / `height`、`Int32?`) とフィットモード (`CameraSettings.FitMode`、`contain` / `cover`) を追加する。フィットモードの既定は `cover` とし、`contain` を明示した場合だけ余白を生成する。出力サイズは `width` / `height` の両方が 2 以上の偶数で指定された場合だけ有効とし、片方だけの指定、1 以下、奇数は未指定として扱う。`RTCVideoSource` がフレームの寸法を 2 の倍数に丸めるため、奇数や 1 は指定できない。出力サイズ未指定時はカメラフォーマットのサイズをそのまま送信し、現状の挙動を変えない。
- 出力サイズは送信フレームの変換にだけ使い、カメラの取得フォーマットの選択 (`resolution`) には影響しない。
- 出力サイズは回転適用後の表示向きで指定する。変換後のフレームバッファのサイズはバッファ座標系の値であるため、`rotation` が 90 / 270 の場合は表示サイズの `width` / `height` を入れ替えて求める。
- 変換設定は接続が指定する値である。`CameraVideoCapturer` の `front` / `back` は process-wide で共有され、公開 API の `start` / `restart` / `change` / `flip` は設定を受け取らない。そのため、接続側 (`PeerChannel` / `VideoHardMuteActor`) が開始・再開のたびに設定をキャプチャ開始へ渡し、capturer に保持する。保持先は `0051` の `targetResolution` と同じく `CameraStateOwner` の resource テーブル (capturer ID ごと) とし、`CameraVideoCapturer` の stored property は増やさない。`CameraVideoCapturerDelegate` は owner の同期 getter から設定を読む。接続側の経路では毎回設定し直し、公開 API 経由の `start` / `restart` / `change` は直近の設定を維持する。`flip` は切り替え元の設定を切り替え先へ引き継ぐ。
- 内部の開始・再開 API では、変換設定を「設定する (出力サイズ未指定なら解除する)」と「変更しない (直近の設定を維持する)」で区別する。接続側の `PeerChannel` / `VideoHardMuteActor` は毎回設定し、公開 API の `start` / `restart` / `change` は変更しない。単純な optional 引数の `nil` を「変更しない」と「解除」の両方の意味に使わない。
- 変換設定の書き込みは `CameraVideoCaptureCoordinator` の直列化区間で行う。`start` / `restart` / `flip` の失敗時 rollback はこの直列化を前提とし、CAS は適用後に別の writer が値を変えた場合にその値を巻き戻さないための防御とする。
- 変換は `CameraVideoCapturerDelegate.capturer(_:didCapture:)` で行い、変換後のフレームを `MediaStream.send(videoFrame:)` へ渡す。`onCapture` ハンドラには変換後のフレームを渡し、ハンドラがフレームを返した場合は従来どおりそれを送信する。出力サイズ未指定時は変換を行わないため、既存のハンドラ利用者の挙動は変わらない。
- cover は、フレームの回転を考慮した表示サイズと出力サイズから中央基準の切り取り矩形を計算し、`cropAndScaleWith` の adapted view を `cropAndScaleTo:withTempBuffer:` で出力サイズの新しい `CVPixelBuffer` へ実体化してから送る。adapted view をそのまま `RTCVideoSource` へ渡すと、再適応時に crop の座標系が壊れるため。
- contain は、フィットする矩形を計算した上で、入力と同じピクセルフォーマットの出力サイズの `CVPixelBuffer` を黒で塗り (NV12 の video range では Y=16 / UV=128)、フィットサイズのバッファへ `cropAndScaleTo:withTempBuffer:` で拡大縮小した映像を中央へコピーする。中央寄せの開始位置は NV12 の色差の 2 画素単位に合わせて偶数へ丸める。cover も同じく出力サイズのバッファへ実体化する。
- cover / contain の出力バッファは `CVPixelBufferPool` から取得する。単一の `CVPixelBuffer` を使い回すと、`MediaStream.send(videoFrame:)` が非同期 (`StreamFrameOwner` で最大 4 フレームが滞留し得る) のため、配送待ちまたはエンコード中の前フレームの画素データを上書きする競合が発生する。
- カメラフレームは `rotation` を持つため、切り取り矩形の計算は `RTCVideoFrame.width` / `height` (回転適用前) と `rotation` から表示サイズを求めて行う。変換後の `RTCVideoFrame` には元の `rotation` と `timeStampNs` を引き継ぐ。
- 変換の対象はカメラ由来の `RTCCVPixelBuffer` に限定する。画面共有などカメラ以外のフレームは対象外とする。
- カメラの `restart` / `change` / `flip` をまたいでも指定を維持する。`restart` / `change` は同じ capturer を使うため owner の設定をそのまま使う。`flip` は切り替え元の設定を切り替え先へ引き継ぎ、start より前に設定する (`RTCCameraVideoCapturer` は start の完了前から frame callback を発生させることがあるため、start 成功後に設定すると開始直後のフレームが変換されない)。start 失敗時は切り替え先の設定を元の値へ戻す。`VideoHardMuteActor` がカメラを再起動する経路があるため、`CameraSettingsSnapshot` にも新しい設定を引き継ぎ、`restartForSDK` へ渡して再起動時に使う。
- 接続中に出力サイズやフィットモードを変更する API は本 issue では追加しない。

## テスト方針

- contain / cover の切り取り矩形と出力サイズを計算するロジックを internal に切り出し、`SoraTests` から既知の入力サイズと回転を与えて検証する。モックやスタブは使用しない。
- cover の変換結果を実 `RTCVideoSource` の `adaptOutputFormat` で再適応させ、`cropX + cropWidth` / `cropY + cropHeight` が出力バッファ内に収まることを検証する。モックやスタブは使用しない。
- 変換設定を `CameraStateOwner` の resource テーブルに保持し、capturer の解放時に破棄することを `CameraStateOwnerTests` で検証する。
- `CameraSettingsSnapshot` と `ConnectionConfigurationSnapshot` が `CameraSettings` の出力サイズとフィットモードを引き継ぐことを `SoraTests` で検証する。
- `flip` が切り替え元の変換設定を切り替え先へ引き継ぐロジックを internal に切り出し、実カメラを必要としない `SoraTests` で検証する。start より前に設定する理由はテストのコメントに明記する。
- `.keep` / `.set` / `.set(nil)` の更新型を実カメラ不要の単体テストで検証する。接続経路 (`PeerChannel` / `VideoMute`) と公開 API の `start` / `restart` / `change` の呼び出しはコードレビューで確認し、実カメラでの設定維持は未検証として扱う。
- 縦横比が一致する場合 (切り取り・余白が発生しない場合) と一致しない場合の両方で、切り取り矩形と出力サイズが期待どおりになることを検証する。入力が横長の場合と縦長の場合、contain の拡大ケースを含める。
- `rotation` が 0 / 90 / 180 / 270 のフレームで切り取り矩形と出力バッファサイズが正しく計算されることを検証する。cover と contain の両方で確認する。
- 出力サイズの片方だけが指定された場合、1 以下、奇数の場合に変換しないことと、2 以上の偶数では変換することを検証する。
- contain の開始位置が奇数になるケースで、映像の最後の色差行 / 列が欠けないことを実画素で検証する。
- 変換設定の compare-and-swap が一致時だけ書き換えることを `CameraStateOwnerTests` で検証する。
- `32ARGB` の contain で、余白が不透明な黒になり、映像部分の色が保持されることを実画素で検証する。
- 実機のカメラで縦持ち・横持ちの両方を確認し、送信側と受信側で指定サイズと余白・切り取りが意図どおりになることを確認する。
- Simulator ではカメラが利用できないため、Simulator で実行できない項目を未検証として区別する。

## 完了条件

- `CameraSettings` でカメラ映像の出力サイズと contain / cover を指定できること。
- 出力サイズは 2 以上の偶数だけが有効で、片方だけの指定、1 以下、奇数は未指定として変換されないこと。
- cover でカメラ映像が指定サイズいっぱいに拡大縮小され、はみ出した部分が切り取られたフレームが SDK から送信されること。最終的なエンコード解像度は送信設定でさらに小さくなり得る。
- contain でカメラ映像の全体が指定サイズ内に収まり、残りの領域が黒く塗られたフレームが SDK から送信されること。最終的なエンコード解像度は送信設定でさらに小さくなり得る。
- 接続設定で出力サイズを指定しない場合、接続経路の送信フレームのサイズと既存 API の挙動が変わらないこと。公開 API の `start` は直近の設定を維持するため、直前の接続で出力サイズを指定した場合はその設定が適用される。
- 接続側の start / restart と `VideoHardMuteActor` の再起動、公開 API の start / restart / change / flip をまたいでも指定した出力サイズとフィットモードが維持されること。
- 公開 API の doc コメントを追加すること。
- 公式環境 (Xcode 26.6 / iphoneos26.5) で `make api-baseline` を実行して `TestConsumers/Swift6Consumer/ApiBaseline/` の JSON と `iphoneos26.5.info.txt` を再生成し、`make api-check-fresh` が通ること (CODEBASE.md の運用に従う)。
- `skills/sora-ios-sdk/SKILL.md` のカメラ設定の説明に出力サイズとフィットモードを追記すること。
- `CHANGES.md` に `[ADD]` として追加を記載すること。

## 変更対象ファイル

- `Sora/CameraVideoCapturer.swift` (`CameraSettings` へ出力サイズとフィットモードを追加、変換の実装、変換設定の computed property)
- `Sora/CameraStateOwner.swift` (`CameraResourceTable` へ変換設定の保持と破棄を追加)
- `Sora/VideoMute.swift` (`CameraSettingsSnapshot` へ出力サイズとフィットモードを追加、再起動経路で設定を渡す)
- `Sora/PeerChannel.swift` (接続時カメラ起動経路で変換設定を受け渡す)
- `SoraTests/` (追加するテスト)
- `TestConsumers/Swift6Consumer/ApiBaseline/`: 公式環境での `make api-baseline` による公開 API baseline 全体の再生成
- `skills/sora-ios-sdk/SKILL.md`: カメラ設定の説明の更新
- `README.md`: 特徴に送信するカメラ映像の出力サイズと contain / cover を追記
- `CHANGES.md`: 追加の記載

## 解決方法

- `Sora/CameraVideoCapturer.swift` の `CameraSettings` に `width` / `height` (`Int32?`) と `FitMode` (`contain` / `cover`、既定 `cover`) を追加し、`init` の末尾に引数を追加した。出力サイズはカメラ映像を最終的に表示する向きで指定し、`width` / `height` の両方が 2 以上の偶数の場合だけ有効になる。既定値は出力サイズ未指定と `cover` のため、既存コードの変更は不要である。
- 変換の計算を internal の `CameraVideoFit` (`plan` / `Plan` / `Cover` / `Contain` / `Size`) に切り出し、回転と縦横比から cover の切り取り矩形と contain のフィット矩形を求めるようにした。cover は `cropAndScaleWith` の adapted view を `cropAndScaleTo:withTempBuffer:` で出力サイズの新しい `CVPixelBuffer` へ実体化し、contain は `CVPixelBufferPool` から取得した黒塗りの出力バッファへ拡大縮小した映像を中央に合成する。変換後のフレームには元の rotation と timeStampNs を引き継ぐ。
- cover の adapted view をそのまま `RTCVideoSource` へ渡すと、`AdaptFrame` の縮小・偶数丸めで crop の座標系が元バッファと一致しなくなり、バッファ外の読み出しや誤った切り取りになる。そのため cover も出力サイズのバッファへ実体化してから送るようにした。実 `RTCVideoSource` の `adaptOutputFormat` を使った再適応の回帰テストを追加した。
- `RTCVideoSource` がフレームの寸法を alignment 2 で丸めるため、出力サイズは 2 以上の偶数だけを有効とした。1 以下や奇数は未指定として扱い、変換しない。`CameraSettings` / `CameraVideoFitSettings` の doc、SKILL.md、CHANGES.md も同じ契約に揃えた。
- contain の開始位置を色差の 2 画素単位へ丸め、fit が偶数のときに最後の色差行 / 列が欠けないようにした。1920x1080 を 900x1600 へ contain したときの UV を実画素で検証するテストを追加した。
- contain は 420v / 420f / BGRA に加えて `32ARGB` にも対応した。`32ARGB` の不透明な黒は little-endian の `UInt32` で `0x000000FF` になるため、BGRA の `0xFF000000` と区別して塗る。`32ARGB` の余白と映像色を実画素で検証するテストを追加した。
- 変換用の process-wide pixel buffer pool はカメラ停止時 (`stopUncoordinated`) と capturer の解放時にすべて破棄し、static な front / back capturer が deinit されない場合も接続終了後に IOSurface を保持しないようにした。`CameraSettingsSnapshot` は生の `width` / `height` / `fitMode` と解決値の二重保持をやめ、`videoFitSettings` だけを保持する。
- 変換設定は `CameraStateOwner` の `CameraResourceTable` に capturer ID ごとに保持し、`CameraVideoCapturerDelegate` がフレーム変換のたびに同期 getter から読み出した。`CameraVideoCapturer` の stored property は増やしていない。開始・再開 API には `.keep` / `.set` の更新型を追加し、接続側は毎回 `.set`、公開 API は `.keep` を渡す。
- `PeerChannel` / `VideoHardMuteActor` / `CameraSettingsSnapshot` から接続設定の出力サイズとフィットモードを開始・再開へ渡すようにした。`flip` は切り替え元の設定を start より前に切り替え先へ設定する。start / restart / flip の失敗時は compare-and-swap で変換設定を元の値へ戻し、実行中に利用者が代入した値を破壊しない。 変換設定の書き込みは `CameraVideoCaptureCoordinator` の直列化区間で行い、rollback の CAS は適用後に別の writer が値を変えた場合の防御として使う。
- `SoraTests/CameraVideoFitTests.swift` を追加し、contain / cover の切り取り矩形・フィット矩形・出力サイズ、rotation 0 / 90 / 180 / 270、入力が横長 / 縦長の場合、contain の拡大、奇数幅 / 奇数高さの cover、最小サイズ 2x2、並行変換、設定の更新方法、flip の引き継ぎ、実際の CVPixelBuffer を使った cover / contain の画素変換 (420v / 420f / BGRA / 32ARGB)、余白の上下左右、cover の切り取り位置、変換失敗時のフォールバック、複数フレームの画素バッファを再利用しないこと、`RTCVideoSource` の再適応後も cover の crop がバッファ内に収まることを検証した。既存テストに `CameraSettings` / `CameraSettingsSnapshot` / `ConnectionConfigurationSnapshot` / `CameraStateOwner` の検証を追加した。
- `skills/sora-ios-sdk/SKILL.md` のカメラ設定に出力サイズとフィットモードを追記し、`README.md` の特徴に出力サイズと contain / cover を追記し、`CHANGES.md` の `## develop` に [ADD] を記載した。
- 公開 API baseline は、Xcode 27.0 で生成した dump から `CameraSettings` ノードだけを `TestConsumers/Swift6Consumer/ApiBaseline/iphoneos26.5.json` へ反映した暫定状態である。Xcode 27.0 の dump と baseline の `CameraSettings` ノードの一致、および `swift-api-digester -diagnose-sdk` で今回の変更に起因する breakage が無いことは確認したが、公式環境 (Xcode 26.6 / iphoneos26.5) で baseline 全体と `iphoneos26.5.info.txt` を再生成して `make api-check-fresh` を通すまで完了としない。
- `make fmt-lint` / `make lint` / device build (`-warnings-as-errors`、Xcode 27.0 / iphoneos27.0) / Simulator (iPhone 17 Pro, iOS 26.5) での全 `SoraTests` (706 tests, 43 skipped, 0 failures) / Swift6 consumer package の build が成功した。

## 既知の制約

- 出力サイズが極端に小さい contain では、NV12 の fit バッファが 1 行になり、映像が黒くなる。
  - 例: 1920x1080 の映像を `width: 2`, `height: 2`, `fitMode: .contain` で変換すると、`fitWidth = 2`、`fitHeight = 1` になる。
  - NV12 の fit バッファは 2 行 1 組の色差を前提とするため、1 行の fit バッファを正しく変換できず、出力が黒になる。
  - 2x2 などの極小サイズは実用性がないため、フォールバックや fit の丸めは行わず、現状の挙動を許容する。
  - 720x1280、1080x1920、360x640 などの通常サイズでは `fitHeight` が 2 以上になるため影響しない。
- テストでは plan の `fitHeight = 1` を検証し、実画素変換は正方形入力を 2x2 へ変換する形で確認している。

## 未検証

- 実機のカメラを使った縦持ち・横持ちの送受信確認は未実施である。Simulator ではカメラを利用できないため、実機で以下を確認する必要がある。
  - 縦持ち・横持ちの両方で、送信側と受信側の出力サイズ、contain の余白、cover の切り取りが意図どおりになること。
  - 接続時のカメラ起動、ハードミュート解除時の再開、`flip` をまたいで出力サイズとフィットモードが維持されること。
- 公式環境 (Xcode 26.6 / iphoneos26.5) での `make api-check-fresh` は未実施である。CI の `swift6-consumer` job で確認する必要がある。
- 公式環境 (Xcode 26.6 / iphoneos26.5) での device build / consumer build / 全 SoraTests は未実施である。この環境の検証は Xcode 27.0 / iphoneos27.0 で行った。
- 接続経路 (`PeerChannel` / `VideoMute`) と公開 API の `start` / `restart` / `change` を通した変換設定の適用・維持は、実カメラが必要なため未検証である。
- 変換用 pixel buffer pool の解放は private なテーブルのためテストで直接観測しておらず、長時間接続でのメモリ使用量は実機で確認する必要がある。
