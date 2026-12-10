import WebRTC

// MARK: - 送信する映像の出力サイズとフィットモード

/// 送信するカメラ映像を出力サイズへ収める変換の設定です。
///
/// 出力サイズはカメラ映像を最終的に表示する向きで保持します。変換の計算では、バッファ座標系へ
/// 入れ替えた値を使います。
struct CameraVideoFitSettings: Equatable, Sendable {
  /// 出力サイズの幅 (カメラ映像を最終的に表示する向き)
  let width: Int32

  /// 出力サイズの高さ (カメラ映像を最終的に表示する向き)
  let height: Int32

  /// 映像を出力サイズへ収める方法
  let fitMode: CameraSettings.FitMode

  /// 出力サイズとフィットモードの指定から設定を作ります。
  ///
  /// `width` / `height` の両方が 2 以上の偶数の場合だけ有効とし、片方だけの指定、1 以下、
  /// 奇数は未指定として扱います。`RTCVideoSource` はフレームの寸法を 2 の倍数に丸めるため、
  /// 奇数や 1 は無効な値として扱い、変換しません。
  static func resolve(
    width: Int32?, height: Int32?, fitMode: CameraSettings.FitMode
  ) -> CameraVideoFitSettings? {
    guard let width, let height, width >= 2, height >= 2,
      width.isMultiple(of: 2), height.isMultiple(of: 2)
    else {
      return nil
    }
    return CameraVideoFitSettings(width: width, height: height, fitMode: fitMode)
  }
}

/// 内部の開始・再開 API へ渡す、変換設定の更新方法です。
///
/// 単純な optional の `nil` を「変更しない」と「解除」の両方の意味に使わないため、
/// 適用しない `.keep` と、設定する `.set` (解除は `nil`) を区別します。
enum CameraVideoFitSettingsUpdate: Equatable, Sendable {
  /// 直近の設定を変更しません。
  case keep

  /// 設定します。`nil` の場合は解除します。
  case set(CameraVideoFitSettings?)

  /// 現在の設定へ更新を適用した結果を返します。
  func applied(to current: CameraVideoFitSettings?) -> CameraVideoFitSettings? {
    switch self {
    case .keep:
      return current
    case .set(let settings):
      return settings
    }
  }
}

/// 送信するカメラ映像を出力サイズへ収める計算と変換です。
///
/// 計算 (`plan`) は実カメラや CoreVideo に依存しないため、`SoraTests` から既知の入力と
/// 出力サイズを与えて検証できます。変換 (`convert`) はカメラ由来の `RTCCVPixelBuffer` だけを
/// 対象とし、変換できない場合は引数のフレームをそのまま返します。cover / contain とも、
/// 変換結果はバッファ座標系の出力サイズの新しい pixel buffer へ実体化してから
/// `RTCVideoFrame` に載せます。
/// `RTCCVPixelBuffer` の crop / adapted 情報だけを持つ view を `RTCVideoSource` へ渡すと、
/// 再適応時に crop の座標系が崩れるためです。
enum CameraVideoFit {
  /// cover の切り取りと拡大縮小の指定です。
  struct Cover: Equatable, Sendable {
    /// 切り取り矩形の左上の x (バッファ座標系)
    let offsetX: Int32

    /// 切り取り矩形の左上の y (バッファ座標系)
    let offsetY: Int32

    /// 切り取り矩形の幅 (バッファ座標系)
    let cropWidth: Int32

    /// 切り取り矩形の高さ (バッファ座標系)
    let cropHeight: Int32

    /// 変換後のバッファの幅 (バッファ座標系)
    let scaleWidth: Int32

    /// 変換後のバッファの高さ (バッファ座標系)
    let scaleHeight: Int32
  }

  /// contain の拡大縮小と配置の指定です。
  struct Contain: Equatable, Sendable {
    /// 出力バッファの幅 (バッファ座標系)
    let bufferWidth: Int32

    /// 出力バッファの高さ (バッファ座標系)
    let bufferHeight: Int32

    /// 拡大縮小した映像を置く位置の x (バッファ座標系)
    ///
    /// NV12 の色差の 2 画素単位に合わせて偶数へ丸めた値です。
    let offsetX: Int32

    /// 拡大縮小した映像を置く位置の y (バッファ座標系)
    ///
    /// NV12 の色差の 2 画素単位に合わせて偶数へ丸めた値です。
    let offsetY: Int32

    /// 拡大縮小した映像の幅 (バッファ座標系)
    let fitWidth: Int32

    /// 拡大縮小した映像の高さ (バッファ座標系)
    let fitHeight: Int32
  }

  /// 変換の指定です。
  enum Plan: Equatable, Sendable {
    /// 切り取って拡大縮小します。
    case cover(Cover)

    /// 黒い出力バッファの中央へ収めます。
    case contain(Contain)
  }

  /// 幅と高さです。
  struct Size: Equatable, Sendable {
    /// 幅
    let width: Int32

    /// 高さ
    let height: Int32
  }

  /// 回転によって表示サイズの幅と高さが入れ替わるかを返します。
  private static func rotationSwapsDisplaySize(_ rotation: RTCVideoRotation) -> Bool {
    switch rotation {
    case ._90, ._270:
      return true
    case ._0, ._180:
      return false
    @unknown default:
      return false
    }
  }

  /// 入力フレームのサイズと出力サイズから変換の指定を計算します。
  ///
  /// `input` はバッファ座標系 (`RTCVideoFrame.width` / `height`)、`target` はカメラ映像を
  /// 最終的に表示する向きのサイズです。出力サイズは表示向きで指定されるため、バッファ座標系の
  /// 出力サイズは `rotation` が 90 / 270 の場合は幅と高さを入れ替えて求めます。
  ///
  /// 入力と出力のどちらかのサイズが正の値でない場合は `nil` を返します。
  static func plan(
    input: Size,
    rotation: RTCVideoRotation,
    target: Size,
    fitMode: CameraSettings.FitMode
  ) -> Plan? {
    guard input.width > 0, input.height > 0, target.width > 0, target.height > 0 else {
      return nil
    }
    let bufferWidth = rotationSwapsDisplaySize(rotation) ? target.height : target.width
    let bufferHeight = rotationSwapsDisplaySize(rotation) ? target.width : target.height

    // 入力と出力の縦横比を掛け算で比較する。割り算の丸めで大小が入れ替わらないようにする。
    let inputAspect = Int64(input.width) * Int64(bufferHeight)
    let outputAspect = Int64(input.height) * Int64(bufferWidth)

    switch fitMode {
    case .cover:
      let cropWidth: Int32
      let cropHeight: Int32
      if inputAspect > outputAspect {
        // 入力の方が横長: 高さを全て使い、幅を出力の縦横比に合わせて切り取る。
        cropHeight = input.height
        cropWidth = clamped(
          roundedRatio(Int64(input.height) * Int64(bufferWidth), Int64(bufferHeight)),
          lower: 1,
          upper: Int64(input.width))
      } else {
        // 入力の方が縦長 (または同じ): 幅を全て使い、高さを出力の縦横比に合わせて切り取る。
        cropWidth = input.width
        cropHeight = clamped(
          roundedRatio(Int64(input.width) * Int64(bufferHeight), Int64(bufferWidth)),
          lower: 1,
          upper: Int64(input.height))
      }
      return .cover(
        Cover(
          offsetX: (input.width - cropWidth) / 2,
          offsetY: (input.height - cropHeight) / 2,
          cropWidth: cropWidth,
          cropHeight: cropHeight,
          scaleWidth: bufferWidth,
          scaleHeight: bufferHeight))
    case .contain:
      let fitWidth: Int32
      let fitHeight: Int32
      if inputAspect >= outputAspect {
        // 入力の方が横長: 幅を出力の幅に合わせ、高さを縦横比から求める。
        fitWidth = bufferWidth
        fitHeight = clamped(
          roundedRatio(Int64(bufferWidth) * Int64(input.height), Int64(input.width)),
          lower: 1,
          upper: Int64(bufferHeight))
      } else {
        // 入力の方が縦長: 高さを出力の高さに合わせ、幅を縦横比から求める。
        fitHeight = bufferHeight
        fitWidth = clamped(
          roundedRatio(Int64(bufferHeight) * Int64(input.width), Int64(input.height)),
          lower: 1,
          upper: Int64(bufferWidth))
      }
      // NV12 の色差は 2x2 のルーマ単位で配置されるため、開始位置を偶数へ丸める。
      // 奇数 offset のままコピーすると、fit が偶数のときに最後の色差行 / 列が 1 つ欠ける。
      let offsetX = ((bufferWidth - fitWidth) / 2) & ~Int32(1)
      let offsetY = ((bufferHeight - fitHeight) / 2) & ~Int32(1)
      return .contain(
        Contain(
          bufferWidth: bufferWidth,
          bufferHeight: bufferHeight,
          offsetX: offsetX,
          offsetY: offsetY,
          fitWidth: fitWidth,
          fitHeight: fitHeight))
    }
  }

  /// 分子 / 分母を四捨五入した整数を返します。
  private static func roundedRatio(_ numerator: Int64, _ denominator: Int64) -> Int64 {
    (numerator + denominator / 2) / denominator
  }

  /// 値を指定した範囲に収めた `Int32` を返します。
  private static func clamped(_ value: Int64, lower: Int64, upper: Int64) -> Int32 {
    Int32(min(max(value, lower), upper))
  }
}

// MARK: - フレームの変換とバッファの解放

extension CameraVideoFit {
  /// 変換設定に従ってカメラフレームを変換します。
  ///
  /// 出力サイズが未指定の場合と、変換できないフレーム (カメラ由来の `RTCCVPixelBuffer`
  /// ではないフレームや未対応のピクセルフォーマット) の場合は、引数のフレームをそのまま
  /// 返します。変換に失敗した場合もフレームを破棄せず、そのまま返します。
  static func convert(
    _ frame: RTCVideoFrame,
    settings: CameraVideoFitSettings?
  ) -> RTCVideoFrame {
    guard let settings else {
      return frame
    }
    guard let buffer = frame.buffer as? RTCCVPixelBuffer else {
      Logger.debug(
        type: .cameraVideoCapturer,
        message: "skip video fit: frame buffer is not RTCCVPixelBuffer")
      return frame
    }
    guard
      let plan = plan(
        input: Size(width: frame.width, height: frame.height),
        rotation: frame.rotation,
        target: Size(width: settings.width, height: settings.height),
        fitMode: settings.fitMode)
    else {
      Logger.error(
        type: .cameraVideoCapturer,
        message: "failed to plan video fit for \(frame.width)x\(frame.height)")
      return frame
    }
    switch plan {
    case .cover(let cover):
      return coverFrame(frame, buffer: buffer, cover: cover)
    case .contain(let contain):
      return containFrame(frame, buffer: buffer, contain: contain)
    }
  }

  /// cover の指定でフレームを切り取って拡大縮小します。
  ///
  /// adapted view をそのまま返さず、バッファ座標系の出力サイズの新しい pixel buffer へ
  /// 実体化します。
  private static func coverFrame(
    _ frame: RTCVideoFrame,
    buffer: RTCCVPixelBuffer,
    cover: Cover
  ) -> RTCVideoFrame {
    // cropAndScale は `RTCVideoFrameBuffer` の任意実装のため、プロトコル経由で呼ぶ。
    let frameBuffer: any RTCVideoFrameBuffer = buffer
    guard
      let adapted = frameBuffer.cropAndScale?(
        with: cover.offsetX,
        offsetY: cover.offsetY,
        cropWidth: cover.cropWidth,
        cropHeight: cover.cropHeight,
        scaleWidth: cover.scaleWidth,
        scaleHeight: cover.scaleHeight),
      let adaptedBuffer = adapted as? RTCCVPixelBuffer
    else {
      Logger.error(
        type: .cameraVideoCapturer,
        message: "failed to crop and scale camera frame for cover")
      return frame
    }
    guard
      let output = CameraVideoPixelBuffer.makeCoverBuffer(
        source: adaptedBuffer,
        width: Int(cover.scaleWidth),
        height: Int(cover.scaleHeight))
    else {
      Logger.error(
        type: .cameraVideoCapturer,
        message: "failed to materialize camera frame for cover")
      return frame
    }
    return RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: output),
      rotation: frame.rotation,
      timeStampNs: frame.timeStampNs)
  }

  /// contain の指定で黒い出力バッファの中央へ映像を収めます。
  private static func containFrame(
    _ frame: RTCVideoFrame,
    buffer: RTCCVPixelBuffer,
    contain: Contain
  ) -> RTCVideoFrame {
    guard
      let output = CameraVideoPixelBuffer.makeContainBuffer(
        source: buffer.pixelBuffer,
        contain: contain)
    else {
      Logger.error(
        type: .cameraVideoCapturer,
        message: "failed to compose camera frame for contain")
      return frame
    }
    return RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: output),
      rotation: frame.rotation,
      timeStampNs: frame.timeStampNs)
  }

  /// 変換用の pixel buffer pool を破棄します。
  ///
  /// カメラの停止時と解放時に呼び出し、プールが保持する pixel buffer を長時間残さないようにします。
  static func releasePixelBufferPools() {
    CameraVideoPixelBuffer.releasePools()
  }
}
