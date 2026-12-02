# 送信するカメラ映像の出力サイズ指定と contain / cover に対応する

- Created: 2026-09-10
- Completed: {YYYY-MM-DD}
- Branch: feature/add-camera-video-fit
- Polished: 2026-12-02

## 目的

送信するカメラ映像の出力サイズを指定し、カメラ映像をそのサイズへどのように収めるかを CSS の object-fit 相当の contain / cover で選べるようにする。利用者から、送信するカメラ映像のサイズと縦横比の扱いを指定したいという要望が挙がっている。カメラの取得フォーマットの縦横比と、アプリが送信したい映像の縦横比が一致しない場合に、切り取り (cover) と余白 (contain) の扱いを SDK 側で統一できるようにする。

## 現状

- `Configuration.cameraSettings` の `CameraSettings` (定義は `Sora/CameraVideoCapturer.swift`) で指定できるのは取得解像度 (`resolution`)、フレームレート、カメラ位置、カメラの有効無効のみで、送信する映像の出力サイズや縦横比を指定する API は無い。
- `CameraVideoCapturer` は `RTCCameraVideoCapturer.startCapture(with:format:fps:)` に `AVCaptureDevice.Format` を渡すため、カメラが出力するフォーマットのサイズがそのまま送信フレームのサイズになる。
- カメラのフレームは `CameraVideoCapturerDelegate.capturer(_:didCapture:)` から `MediaStream.send(videoFrame:)` へ渡される。`MediaStream.send(videoFrame:)` は `videoFilter` を適用した後に `RTCVideoSource.capturer(_:didCapture:)` へフレームを渡し、SDK 標準でサイズ指定や切り取りを行う仕組みは無い。
- `CameraVideoCapturer.handlers.onCapture` と `VideoFilter` を使えば利用者がフレームを差し替えられるが、contain / cover の計算とバッファ生成は利用者側の実装になる。
- `RTCVideoSource.adaptOutputFormatToWidth:height:fps:` は指定サイズへの縮小と縦横比に合わせた切り取り (cover 相当) を行うが、SDK からは呼ばれていない。contain の余白生成と拡大には対応していない。
- WebRTC の `RTCVideoFrameBuffer` プロトコルには任意実装の `cropAndScaleWith:offsetY:cropWidth:cropHeight:scaleWidth:scaleHeight:` があり、`RTCCVPixelBuffer` が実装している。ピクセルデータを再確保せずに切り取りと拡大縮小ができる。

## 設計方針

- `Sora/CameraVideoCapturer.swift` の `CameraSettings` に映像の出力サイズ (`width` / `height`、`Int32?`) とフィットモード (`CameraSettings.FitMode`、`contain` / `cover`) を追加する。フィットモードの既定は `cover` とし、`contain` を明示した場合だけ余白を生成する。出力サイズは `width` / `height` の両方が正の値で指定された場合だけ有効とし、それ以外は未指定として扱う。出力サイズ未指定時はカメラフォーマットのサイズをそのまま送信し、現状の挙動を変えない。
- 出力サイズは送信フレームの変換にだけ使い、カメラの取得フォーマットの選択 (`resolution`) には影響しない。
- 出力サイズは回転適用後の表示向きで指定する。`cropAndScaleWith:offsetY:cropWidth:cropHeight:scaleWidth:scaleHeight:` へ渡す値と、変換後のフレームバッファのサイズはバッファ座標系の値であるため、`rotation` が 90 / 270 の場合は表示サイズの `width` / `height` を入れ替えて求める。
- 変換設定は接続が指定する値である。`CameraVideoCapturer` の `front` / `back` は process-wide で共有され、公開 API の `start` / `restart` / `change` / `flip` は設定を受け取らない。そのため、接続側 (`PeerChannel` / `VideoHardMuteActor`) が開始・再開のたびに設定をキャプチャ開始へ渡し、capturer に保持する。保持先は `0051` の `targetResolution` と同じく `CameraStateOwner` の resource テーブル (capturer ID ごと) とし、`CameraVideoCapturer` の stored property は増やさない。`CameraVideoCapturerDelegate` は owner の同期 getter から設定を読む。接続側の経路では毎回設定し直し、公開 API 経由の `start` / `restart` / `change` は直近の設定を維持する。`flip` は切り替え元の設定を切り替え先へ引き継ぐ。
- 内部の開始・再開 API では、変換設定を「設定する (出力サイズ未指定なら解除する)」と「変更しない (直近の設定を維持する)」で区別する。接続側の `PeerChannel` / `VideoHardMuteActor` は毎回設定し、公開 API の `start` / `restart` / `change` は変更しない。単純な optional 引数の `nil` を「変更しない」と「解除」の両方の意味に使わない。
- 変換は `CameraVideoCapturerDelegate.capturer(_:didCapture:)` で行い、変換後のフレームを `MediaStream.send(videoFrame:)` へ渡す。`onCapture` ハンドラには変換後のフレームを渡し、ハンドラがフレームを返した場合は従来どおりそれを送信する。出力サイズ未指定時は変換を行わないため、既存のハンドラ利用者の挙動は変わらない。
- cover は、フレームの回転を考慮した表示サイズと出力サイズから中央基準の切り取り矩形を計算し、`cropAndScaleWith:offsetY:cropWidth:cropHeight:scaleWidth:scaleHeight:` で出力サイズへ拡大縮小する。
- contain は、フィットする矩形を計算した上で、入力と同じピクセルフォーマットの出力サイズの `CVPixelBuffer` を黒で塗り (NV12 の video range では Y=16 / UV=128)、フィット矩形へ変換したカメラ映像を中央へ合成する。`cropAndScaleTo:withTempBuffer:` は出力バッファ全体への拡大縮小にしか対応しておらず、中央へのオフセット配置はできないため、合成には Core Image を用いる (フィットサイズのバッファへ `cropAndScaleTo:withTempBuffer:` で書き出してから、出力バッファへ中央にコピーする方法でもよい)。
- contain の出力バッファは `CVPixelBufferPool` から取得する。単一の `CVPixelBuffer` を使い回すと、`MediaStream.send(videoFrame:)` が非同期 (`StreamFrameOwner` で最大 4 フレームが滞留し得る) のため、配送待ちまたはエンコード中の前フレームの画素データを上書きする競合が発生する。
- カメラフレームは `rotation` を持つため、切り取り矩形の計算は `RTCVideoFrame.width` / `height` (回転適用前) と `rotation` から表示サイズを求めて行う。変換後の `RTCVideoFrame` には元の `rotation` と `timeStampNs` を引き継ぐ。
- 変換の対象はカメラ由来の `RTCCVPixelBuffer` に限定する。画面共有などカメラ以外のフレームは対象外とする。
- カメラの `restart` / `change` / `flip` をまたいでも指定を維持する。`restart` / `change` は同じ capturer を使うため owner の設定をそのまま使う。`flip` は切り替え元の設定を切り替え先へ引き継ぎ、start より前に設定する (`RTCCameraVideoCapturer` は start の完了前から frame callback を発生させることがあるため、start 成功後に設定すると開始直後のフレームが変換されない)。start 失敗時は切り替え先の設定を元の値へ戻す。`VideoHardMuteActor` がカメラを再起動する経路があるため、`CameraSettingsSnapshot` にも新しい設定を引き継ぎ、`restartForSDK` へ渡して再起動時に使う。
- 接続中に出力サイズやフィットモードを変更する API は本 issue では追加しない。

## テスト方針

- contain / cover の切り取り矩形と出力サイズを計算するロジックを internal に切り出し、`SoraTests` から既知サイズのフレームを与えて検証する。モックやスタブは使用しない。
- 変換設定を `CameraStateOwner` の resource テーブルに保持し、capturer の解放時に破棄することを `CameraStateOwnerTests` で検証する。
- `CameraSettingsSnapshot` と `ConnectionConfigurationSnapshot` が `CameraSettings` の出力サイズとフィットモードを引き継ぐことを `SoraTests` で検証する。
- `flip` が切り替え元の変換設定を切り替え先へ引き継ぐロジックを internal に切り出し、実カメラを必要としない `SoraTests` で検証する。start より前に設定する理由はテストのコメントに明記する。
- 接続経路で出力サイズ未指定にした場合に直前の設定が解除されることと、公開 API の `start` / `restart` / `change` で設定が維持されることを、実カメラを必要としない範囲で検証する。
- 縦横比が一致する場合 (切り取り・余白が発生しない場合) と一致しない場合の両方で、切り取り矩形と出力サイズが期待どおりになることを検証する。
- `rotation` が 0 / 90 / 180 / 270 のフレームで切り取り矩形と出力バッファサイズが正しく計算されることを検証する。
- 出力サイズの片方だけが指定された場合や 0 以下の場合に変換しないことを検証する。
- 実機のカメラで縦持ち・横持ちの両方を確認し、送信側と受信側で指定サイズと余白・切り取りが意図どおりになることを確認する。
- Simulator ではカメラが利用できないため、Simulator で実行できない項目を未検証として区別する。

## 完了条件

- `CameraSettings` でカメラ映像の出力サイズと contain / cover を指定できること。
- cover でカメラ映像が指定サイズいっぱいに拡大縮小され、はみ出した部分が切り取られて送信されること。
- contain でカメラ映像の全体が指定サイズ内に収まり、残りの領域が黒くなって送信されること。
- 接続設定で出力サイズを指定しない場合、接続経路の送信フレームのサイズと既存 API の挙動が変わらないこと。公開 API の `start` は直近の設定を維持するため、直前の接続で出力サイズを指定した場合はその設定が適用される。
- 接続側の start / restart と `VideoHardMuteActor` の再起動、公開 API の start / restart / change / flip をまたいでも指定した出力サイズとフィットモードが維持されること。
- 公開 API の doc コメントを追加すること。
- 公開 API の追加に伴い、`make api-baseline` で `TestConsumers/Swift6Consumer/ApiBaseline/` を再生成し、`make api-check-fresh` が通ること (CODEBASE.md の運用に従う)。
- `skills/sora-ios-sdk/SKILL.md` のカメラ設定の説明に出力サイズとフィットモードを追記すること。
- `CHANGES.md` に `[ADD]` として追加を記載すること。

## 変更対象ファイル

- `Sora/CameraVideoCapturer.swift` (`CameraSettings` へ出力サイズとフィットモードを追加、変換の実装、変換設定の computed property)
- `Sora/CameraStateOwner.swift` (`CameraResourceTable` へ変換設定の保持と破棄を追加)
- `Sora/VideoMute.swift` (`CameraSettingsSnapshot` へ出力サイズとフィットモードを追加、再起動経路で設定を渡す)
- `Sora/PeerChannel.swift` (接続時カメラ起動経路で変換設定を受け渡す)
- `SoraTests/` (追加するテスト)
- `TestConsumers/Swift6Consumer/ApiBaseline/`: `make api-baseline` による公開 API baseline の再生成
- `skills/sora-ios-sdk/SKILL.md`: カメラ設定の説明の更新
- `CHANGES.md`: 追加の記載

## 解決方法
