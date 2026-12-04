import CoreVideo
import WebRTC
import XCTest

@testable import Sora

/// 送信するカメラ映像の出力サイズと contain / cover の変換を検証します。
///
/// 切り取り矩形と出力バッファサイズの計算は実カメラや実フレームに依存しないため、
/// 既知の入力サイズと回転を与えて検証します。実際の画素変換は CoreVideo の pixel buffer を
/// 組み立てて検証します。変換設定の更新方法、`RTCVideoSource` の再適応、画素バッファの
/// 非再利用も検証します。モックやスタブは使用しません。
final class CameraVideoFitTests: XCTestCase {
  // MARK: - 設定

  /// 出力サイズが 2 以上の偶数の場合だけ設定が有効になることを確認する
  func testVideoFitSettingsRequiresEvenDimensionsAtLeastTwo() {
    XCTAssertNil(
      CameraVideoFitSettings.resolve(width: nil, height: 720, fitMode: .cover),
      "幅が未指定の場合は設定しないこと")
    XCTAssertNil(
      CameraVideoFitSettings.resolve(width: 720, height: nil, fitMode: .cover),
      "高さが未指定の場合は設定しないこと")
    XCTAssertNil(
      CameraVideoFitSettings.resolve(width: 0, height: 720, fitMode: .cover),
      "幅が 0 の場合は設定しないこと")
    XCTAssertNil(
      CameraVideoFitSettings.resolve(width: 1, height: 2, fitMode: .cover),
      "幅が 1 の場合は設定しないこと")
    XCTAssertNil(
      CameraVideoFitSettings.resolve(width: 720, height: -1, fitMode: .cover),
      "高さが負の場合は設定しないこと")
    XCTAssertNil(
      CameraVideoFitSettings.resolve(width: 33, height: 32, fitMode: .cover),
      "幅が奇数の場合は設定しないこと")
    XCTAssertNil(
      CameraVideoFitSettings.resolve(width: 32, height: 33, fitMode: .cover),
      "高さが奇数の場合は設定しないこと")
    XCTAssertNotNil(
      CameraVideoFitSettings.resolve(width: 2, height: 2, fitMode: .cover),
      "2 以上の偶数なら最小サイズでも設定すること")
    XCTAssertNotNil(
      CameraVideoFitSettings.resolve(width: 720, height: 1280, fitMode: .cover),
      "2 以上の偶数なら設定すること")
  }

  // MARK: - 切り取り矩形と出力サイズの計算

  /// 縦横比が一致する場合に cover が切り取らずに出力サイズへ拡大縮小することを確認する
  func testCoverKeepsFullFrameWhenAspectRatioMatches() throws {
    let plan = try XCTUnwrap(
      coverPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._0,
        targetWidth: 1280, targetHeight: 720),
      "cover の指定を計算できること")

    XCTAssertEqual(plan.offsetX, 0, "切り取りの x が 0 であること")
    XCTAssertEqual(plan.offsetY, 0, "切り取りの y が 0 であること")
    XCTAssertEqual(plan.cropWidth, 1920, "幅を切り取らないこと")
    XCTAssertEqual(plan.cropHeight, 1080, "高さを切り取らないこと")
    XCTAssertEqual(plan.scaleWidth, 1280, "出力幅が指定どおりであること")
    XCTAssertEqual(plan.scaleHeight, 720, "出力高が指定どおりであること")
  }

  /// 縦横比が一致しない場合に cover が中央基準で切り取ることを確認する
  func testCoverCropsWiderInputAtCenter() throws {
    // 1920x1080 (16:9) を 720x1280 (9:16) へ cover する場合、高さを全て使い、
    // 幅を 1080 * 720 / 1280 = 607.5 -> 608 に切り取る。
    let plan = try XCTUnwrap(
      coverPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._0,
        targetWidth: 720, targetHeight: 1280),
      "cover の指定を計算できること")

    XCTAssertEqual(plan.cropWidth, 608, "出力の縦横比に合わせて幅を切り取ること")
    XCTAssertEqual(plan.cropHeight, 1080, "高さは切り取らないこと")
    XCTAssertEqual(plan.offsetX, 656, "切り取りを中央に置くこと")
    XCTAssertEqual(plan.offsetY, 0, "切り取りの y が 0 であること")
    XCTAssertEqual(plan.scaleWidth, 720, "出力幅が指定どおりであること")
    XCTAssertEqual(plan.scaleHeight, 1280, "出力高が指定どおりであること")
  }

  /// 入力が縦長の場合に cover が高さを中央基準で切り取ることを確認する
  func testCoverCropsTallerInputAtCenter() throws {
    // 1080x1920 (9:16) を 1920x1080 (16:9) へ cover する場合、幅を全て使い、
    // 高さを 1080 * 1080 / 1920 = 607.5 -> 608 に切り取る。
    let plan = try XCTUnwrap(
      coverPlan(
        inputWidth: 1080, inputHeight: 1920, rotation: ._0,
        targetWidth: 1920, targetHeight: 1080),
      "cover の指定を計算できること")

    XCTAssertEqual(plan.cropWidth, 1080, "幅を切り取らないこと")
    XCTAssertEqual(plan.cropHeight, 608, "出力の縦横比に合わせて高さを切り取ること")
    XCTAssertEqual(plan.offsetX, 0, "切り取りの x が 0 であること")
    XCTAssertEqual(plan.offsetY, 656, "切り取りを中央に置くこと")
    XCTAssertEqual(plan.scaleWidth, 1920, "出力幅が指定どおりであること")
    XCTAssertEqual(plan.scaleHeight, 1080, "出力高が指定どおりであること")
  }

  /// cover が奇数幅の切り取りと奇数 offset を計算し、実変換できることを確認する
  func testCoverCropsOddWidthAtCenter() throws {
    // 1280x720 を表示向き 1080x1920 へ cover する場合、高さを全て使い、
    // 幅を 720 * 1080 / 1920 = 405 に切り取る。offsetX は (1280 - 405) / 2 = 437 になる。
    let plan = try XCTUnwrap(
      coverPlan(
        inputWidth: 1280, inputHeight: 720, rotation: ._0,
        targetWidth: 1080, targetHeight: 1920),
      "cover の指定を計算できること")

    XCTAssertEqual(plan.cropWidth, 405, "奇数幅を中央基準で切り取ること")
    XCTAssertEqual(plan.cropHeight, 720, "高さを切り取らないこと")
    XCTAssertEqual(plan.offsetX, 437, "切り取りの x が奇数になること")
    XCTAssertEqual(plan.offsetY, 0, "切り取りの y が 0 であること")
    XCTAssertEqual(plan.scaleWidth, 1080, "出力幅が指定どおりであること")
    XCTAssertEqual(plan.scaleHeight, 1920, "出力高が指定どおりであること")

    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 1280, height: 720, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 1080, height: 1920, fitMode: .cover))
    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertEqual(converted.width, 1080, "出力幅が指定どおりであること")
    XCTAssertEqual(converted.height, 1920, "出力高が指定どおりであること")
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      "変換後の pixel buffer のフォーマットが入力と同じであること")
    XCTAssertEqual(luma(output, x: 540, y: 960), 100, "映像部分の輝度を保持すること")
  }

  /// cover が奇数高さの切り取りと奇数 offset を計算し、実変換できることを確認する
  func testCoverCropsOddHeightAtCenter() throws {
    // 64x64 を 50x32 へ cover する場合、幅を全て使い、
    // 高さを 64 * 32 / 50 = 40.96 -> 41 に切り取る。offsetY は (64 - 41) / 2 = 11 になる。
    let plan = try XCTUnwrap(
      coverPlan(
        inputWidth: 64, inputHeight: 64, rotation: ._0,
        targetWidth: 50, targetHeight: 32),
      "cover の指定を計算できること")

    XCTAssertEqual(plan.cropWidth, 64, "幅を切り取らないこと")
    XCTAssertEqual(plan.cropHeight, 41, "奇数高を中央基準で切り取ること")
    XCTAssertEqual(plan.offsetX, 0, "切り取りの x が 0 であること")
    XCTAssertEqual(plan.offsetY, 11, "切り取りの y が奇数になること")
    XCTAssertEqual(plan.scaleWidth, 50, "出力幅が指定どおりであること")
    XCTAssertEqual(plan.scaleHeight, 32, "出力高が指定どおりであること")

    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 64, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 50, height: 32, fitMode: .cover))
    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertEqual(converted.width, 50, "出力幅が指定どおりであること")
    XCTAssertEqual(converted.height, 32, "出力高が指定どおりであること")
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      "変換後の pixel buffer のフォーマットが入力と同じであること")
    XCTAssertEqual(luma(output, x: 25, y: 16), 100, "映像部分の輝度を保持すること")
  }

  /// cover が 32ARGB / 32BGRA のフレームも変換できることを確認する
  func testCoverSupportsPackedPixelFormats() throws {
    let formats: [(OSType, UInt32)] = [
      (kCVPixelFormatType_32ARGB, 0x0000_FFFF),
      (kCVPixelFormatType_32BGRA, 0xFFFF_0000),
    ]
    for (pixelFormat, red) in formats {
      let source = try XCTUnwrap(
        makePackedPixelBuffer(
          width: 64, height: 48, pixelFormat: pixelFormat, color: red))
      let frame = RTCVideoFrame(
        buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1_234)
      let settings = try XCTUnwrap(
        CameraVideoFitSettings.resolve(width: 32, height: 32, fitMode: .cover))

      let converted = CameraVideoFit.convert(frame, settings: settings)

      XCTAssertEqual(converted.width, 32, "出力幅が指定どおりであること (format: \(pixelFormat))")
      XCTAssertEqual(converted.height, 32, "出力高が指定どおりであること (format: \(pixelFormat))")
      let output = try XCTUnwrap(
        (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
        "変換後の pixel buffer を取得できること")
      XCTAssertEqual(
        CVPixelBufferGetPixelFormatType(output), pixelFormat,
        "変換後の pixel buffer のフォーマットが入力と同じであること")
      let pixel = try XCTUnwrap(
        packedPixel(output, x: 16, y: 16), "映像部分の色を取得できること")
      let alpha: UInt32
      let redChannel: UInt32
      let greenChannel: UInt32
      let blueChannel: UInt32
      switch pixelFormat {
      case kCVPixelFormatType_32ARGB:
        alpha = pixel & 0xFF
        redChannel = (pixel >> 8) & 0xFF
        greenChannel = (pixel >> 16) & 0xFF
        blueChannel = (pixel >> 24) & 0xFF
      default:
        blueChannel = pixel & 0xFF
        greenChannel = (pixel >> 8) & 0xFF
        redChannel = (pixel >> 16) & 0xFF
        alpha = (pixel >> 24) & 0xFF
      }
      XCTAssertGreaterThanOrEqual(alpha, 250, "alpha を保持すること")
      XCTAssertGreaterThanOrEqual(redChannel, 250, "赤を保持すること")
      XCTAssertLessThanOrEqual(greenChannel, 5, "緑が混ざらないこと")
      XCTAssertLessThanOrEqual(blueChannel, 5, "青が混ざらないこと")
    }
  }

  /// contain が縦横比を保って映像を中央へ配置することを確認する
  func testContainLetterboxesWiderInput() throws {
    // 1920x1080 を 720x1280 へ contain する場合、幅を 720 に合わせ、
    // 高さを 720 * 1080 / 1920 = 405 にして上下を黒くする。
    let plan = try XCTUnwrap(
      containPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._0,
        targetWidth: 720, targetHeight: 1280),
      "contain の指定を計算できること")

    XCTAssertEqual(plan.bufferWidth, 720, "出力バッファの幅が指定どおりであること")
    XCTAssertEqual(plan.bufferHeight, 1280, "出力バッファの高さが指定どおりであること")
    XCTAssertEqual(plan.fitWidth, 720, "映像の幅を出力幅に合わせること")
    XCTAssertEqual(plan.fitHeight, 405, "映像の高さを縦横比から求めること")
    XCTAssertEqual(plan.offsetX, 0, "映像を横方向の中央に置くこと")
    XCTAssertEqual(plan.offsetY, 436, "映像を縦方向の中央に置くこと")
    XCTAssertEqual(plan.offsetY % 2, 0, "色差の 2 画素単位に合わせて開始位置を偶数にすること")
  }

  /// 縦横比が一致する場合に contain が余白を作らないことを確認する
  func testContainKeepsFullFrameWhenAspectRatioMatches() throws {
    let plan = try XCTUnwrap(
      containPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._0,
        targetWidth: 1280, targetHeight: 720),
      "contain の指定を計算できること")

    XCTAssertEqual(plan.fitWidth, 1280, "映像の幅が出力幅と同じであること")
    XCTAssertEqual(plan.fitHeight, 720, "映像の高さが出力高と同じであること")
    XCTAssertEqual(plan.offsetX, 0, "余白が無いこと")
    XCTAssertEqual(plan.offsetY, 0, "余白が無いこと")
  }

  /// contain が入力より大きい出力サイズへ拡大することを確認する
  func testContainEnlargesSmallInput() throws {
    // 320x240 (4:3) を 640x640 (1:1) へ contain する場合、幅を 640 に合わせ、
    // 高さを 640 * 240 / 320 = 480 にして上下を黒くする。
    let plan = try XCTUnwrap(
      containPlan(
        inputWidth: 320, inputHeight: 240, rotation: ._0,
        targetWidth: 640, targetHeight: 640),
      "contain の指定を計算できること")

    XCTAssertEqual(plan.bufferWidth, 640, "出力バッファの幅が指定どおりであること")
    XCTAssertEqual(plan.bufferHeight, 640, "出力バッファの高さが指定どおりであること")
    XCTAssertEqual(plan.fitWidth, 640, "映像の幅を出力幅に合わせること")
    XCTAssertEqual(plan.fitHeight, 480, "映像の高さを縦横比から求めること")
    XCTAssertEqual(plan.offsetX, 0, "映像を横方向の中央に置くこと")
    XCTAssertEqual(plan.offsetY, 80, "映像を縦方向の中央に置くこと")
  }

  // MARK: - 回転

  /// rotation が 90 / 270 の場合にバッファ座標系の出力サイズが入れ替わることを確認する
  func testCoverSwapsBufferDimensionsForQuarterTurns() throws {
    for rotation in [RTCVideoRotation._90, RTCVideoRotation._270] {
      // 表示向き 720x1280 の指定は、バッファ座標系では 1280x720 になる。
      let plan = try XCTUnwrap(
        coverPlan(
          inputWidth: 1920, inputHeight: 1080, rotation: rotation,
          targetWidth: 720, targetHeight: 1280),
        "cover の指定を計算できること (rotation: \(rotation))")

      XCTAssertEqual(plan.cropWidth, 1920, "バッファ座標系の幅を切り取らないこと (rotation: \(rotation))")
      XCTAssertEqual(plan.cropHeight, 1080, "バッファ座標系の高さを切り取らないこと (rotation: \(rotation))")
      XCTAssertEqual(plan.scaleWidth, 1280, "出力幅が入れ替わること (rotation: \(rotation))")
      XCTAssertEqual(plan.scaleHeight, 720, "出力高が入れ替わること (rotation: \(rotation))")
    }
  }

  /// rotation が 180 の場合に 0 と同じバッファ座標系の計算になることを確認する
  func testCoverUsesSameBufferDimensionsForHalfTurn() throws {
    let plan = try XCTUnwrap(
      coverPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._180,
        targetWidth: 720, targetHeight: 1280),
      "cover の指定を計算できること")

    XCTAssertEqual(plan.cropWidth, 608, "rotation 0 と同じ幅に切り取ること")
    XCTAssertEqual(plan.scaleWidth, 720, "出力幅が表示向きのままであること")
    XCTAssertEqual(plan.scaleHeight, 1280, "出力高が表示向きのままであること")
  }

  /// contain でも rotation に応じてバッファ座標系の配置が入れ替わることを確認する
  func testContainSwapsBufferDimensionsForQuarterTurns() throws {
    for rotation in [RTCVideoRotation._90, RTCVideoRotation._270] {
      // 表示向き 1280x720 (16:9) の指定は、バッファ座標系では 720x1280 になる。
      // 入力はバッファ座標系で 1920x1080 なので、バッファ座標系では幅を 720 に合わせ、
      // 高さを 405 にして上下を黒くする。回転後は左右が黒くなる。
      let plan = try XCTUnwrap(
        containPlan(
          inputWidth: 1920, inputHeight: 1080, rotation: rotation,
          targetWidth: 1280, targetHeight: 720),
        "contain の指定を計算できること (rotation: \(rotation))")

      XCTAssertEqual(plan.bufferWidth, 720, "出力バッファの幅が入れ替わること (rotation: \(rotation))")
      XCTAssertEqual(
        plan.bufferHeight, 1280, "出力バッファの高さが入れ替わること (rotation: \(rotation))")
      XCTAssertEqual(plan.fitWidth, 720, "映像の幅を出力幅に合わせること (rotation: \(rotation))")
      XCTAssertEqual(plan.fitHeight, 405, "映像の高さを縦横比から求めること (rotation: \(rotation))")
      XCTAssertEqual(plan.offsetX, 0, "映像を横方向の中央に置くこと (rotation: \(rotation))")
      XCTAssertEqual(plan.offsetY, 436, "映像を縦方向の中央に置くこと (rotation: \(rotation))")
    }
  }

  /// rotation が 180 の場合に contain が 0 と同じバッファ座標系の計算になることを確認する
  func testContainUsesSameBufferDimensionsForHalfTurn() throws {
    let plan = try XCTUnwrap(
      containPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._180,
        targetWidth: 720, targetHeight: 1280),
      "contain の指定を計算できること")

    XCTAssertEqual(plan.bufferWidth, 720, "出力バッファの幅が表示向きのままであること")
    XCTAssertEqual(plan.bufferHeight, 1280, "出力バッファの高さが表示向きのままであること")
    XCTAssertEqual(plan.fitWidth, 720, "映像の幅を出力幅に合わせること")
    XCTAssertEqual(plan.fitHeight, 405, "映像の高さを縦横比から求めること")
    XCTAssertEqual(plan.offsetX, 0, "映像を横方向の中央に置くこと")
    XCTAssertEqual(plan.offsetY, 436, "映像を縦方向の中央に置くこと")
  }

  /// 出力サイズが 0 以下の場合は変換の指定を計算しないことを確認する
  func testPlanRejectsNonPositiveTargetSize() {
    XCTAssertNil(
      CameraVideoFit.plan(
        input: CameraVideoFit.Size(width: 1920, height: 1080), rotation: ._0,
        target: CameraVideoFit.Size(width: 0, height: 1280), fitMode: .cover),
      "出力幅が 0 の場合は変換しないこと")
    XCTAssertNil(
      CameraVideoFit.plan(
        input: CameraVideoFit.Size(width: 1920, height: 1080), rotation: ._0,
        target: CameraVideoFit.Size(width: 720, height: -1), fitMode: .contain),
      "出力高が負の場合は変換しないこと")
  }

  /// 最小サイズ 2x2 でも cover / contain の plan と contain の実変換が成立することを確認する
  func testMinimumOutputSize() throws {
    let cover = try XCTUnwrap(
      coverPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._0,
        targetWidth: 2, targetHeight: 2),
      "cover の指定を計算できること")
    XCTAssertEqual(cover.cropWidth, 1080, "出力の縦横比に合わせて幅を切り取ること")
    XCTAssertEqual(cover.cropHeight, 1080, "高さを切り取らないこと")
    XCTAssertEqual(cover.offsetX, 420, "切り取りを中央に置くこと")
    XCTAssertEqual(cover.offsetY, 0, "切り取りの y が 0 であること")
    XCTAssertEqual(cover.scaleWidth, 2, "最小の出力幅に縮小すること")
    XCTAssertEqual(cover.scaleHeight, 2, "最小の出力高に縮小すること")

    let contain = try XCTUnwrap(
      containPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._0,
        targetWidth: 2, targetHeight: 2),
      "contain の指定を計算できること")
    XCTAssertEqual(contain.bufferWidth, 2, "出力バッファの幅が指定どおりであること")
    XCTAssertEqual(contain.bufferHeight, 2, "出力バッファの高さが指定どおりであること")
    XCTAssertEqual(contain.fitWidth, 2, "映像の幅を出力幅に合わせること")
    XCTAssertEqual(contain.fitHeight, 1, "映像の高さを 1 画素に丸めること")
    XCTAssertEqual(contain.offsetX, 0, "映像を横方向の中央に置くこと")
    XCTAssertEqual(contain.offsetY, 0, "映像を縦方向の中央に置くこと")

    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 64, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 2, height: 2, fitMode: .contain))
    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertEqual(converted.width, 2, "出力幅が指定どおりであること")
    XCTAssertEqual(converted.height, 2, "出力高が指定どおりであること")
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(luma(output, x: 1, y: 0), 100, "映像部分の輝度を保持すること")
    XCTAssertEqual(luma(output, x: 1, y: 1), 100, "最小サイズでも映像全体を保持すること")
  }

  // MARK: - 変換設定の更新方法

  /// keep が現在の設定を変更しないことを確認する
  func testKeepPreservesCurrentSettings() throws {
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 720, height: 1280, fitMode: .contain))

    XCTAssertEqual(
      CameraVideoFitSettingsUpdate.keep.applied(to: settings), settings,
      "直近の設定を維持すること")
    XCTAssertNil(
      CameraVideoFitSettingsUpdate.keep.applied(to: nil),
      "未設定の状態を維持すること")
  }

  /// set が設定を置き換え、nil で解除することを確認する
  func testSetReplacesAndClearsSettings() throws {
    let previous = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 1280, height: 720, fitMode: .cover))
    let next = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 720, height: 1280, fitMode: .contain))

    XCTAssertEqual(
      CameraVideoFitSettingsUpdate.set(next).applied(to: previous), next,
      "接続経路の指定で設定を置き換えること")
    XCTAssertNil(
      CameraVideoFitSettingsUpdate.set(nil).applied(to: previous),
      "出力サイズ未指定の接続で直前の設定を解除すること")
  }

  // MARK: - flip の引き継ぎ

  /// flip が切り替え元の変換設定を切り替え先へ引き継ぐことを確認する
  func testFlipCarriesSourceSettings() throws {
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 720, height: 1280, fitMode: .contain))

    XCTAssertEqual(
      CameraVideoCapturer.flipVideoFitSettingsUpdate(source: settings),
      .set(settings),
      "切り替え元の設定を切り替え先へ設定すること")
  }

  /// 切り替え元で出力サイズが未指定の場合に切り替え先の設定を解除することを確認する
  ///
  /// start より前に設定する理由: `RTCCameraVideoCapturer` は start の完了前から frame callback を
  /// 発生させることがあるため、start 成功後に設定すると開始直後のフレームが変換されない。
  func testFlipClearsTargetSettingsWhenSourceHasNoOutputSize() {
    XCTAssertEqual(
      CameraVideoCapturer.flipVideoFitSettingsUpdate(source: nil),
      .set(nil),
      "切り替え先に残っている前回の設定を引き継がないこと")
  }

  // MARK: - 画素変換

  /// cover が指定サイズへ変換し、輝度とタイムスタンプを保持することを確認する
  func testCoverConvertsFrameToTargetSize() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source),
      rotation: ._0,
      timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 32, height: 32, fitMode: .cover))

    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertEqual(converted.width, 32, "出力幅が指定どおりであること")
    XCTAssertEqual(converted.height, 32, "出力高が指定どおりであること")
    XCTAssertEqual(converted.rotation, ._0, "回転を引き継ぐこと")
    XCTAssertEqual(converted.timeStampNs, 1_234, "タイムスタンプを引き継ぐこと")
    let outputBuffer = try XCTUnwrap(
      converted.buffer as? RTCCVPixelBuffer, "変換後のバッファを取得できること")
    let output = outputBuffer.pixelBuffer
    XCTAssertEqual(CVPixelBufferGetWidth(output), 32, "変換後のバッファの幅が指定どおりであること")
    XCTAssertEqual(CVPixelBufferGetHeight(output), 32, "変換後のバッファの高さが指定どおりであること")
    XCTAssertEqual(outputBuffer.cropX, 0, "変換後のバッファが crop を持たないこと")
    XCTAssertEqual(outputBuffer.cropY, 0, "変換後のバッファが crop を持たないこと")
    XCTAssertEqual(outputBuffer.cropWidth, 32, "変換後のバッファの幅が crop 幅と一致すること")
    XCTAssertEqual(outputBuffer.cropHeight, 32, "変換後のバッファの高さが crop 高と一致すること")
    XCTAssertEqual(luma(output, x: 16, y: 16), 100, "拡大縮小後も輝度を保持すること")
  }

  /// cover が中央基準の切り取り位置を実画素へ反映することを確認する
  func testCoverCropsCenterWithNonUniformLuma() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 0, uv: 128))
    XCTAssertTrue(
      fillLumaHalves(source, left: 20, right: 220, leftWidth: 32),
      "テスト用の Y plane を左右で塗り分けられること")
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 32, height: 32, fitMode: .cover))

    let converted = CameraVideoFit.convert(frame, settings: settings)
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      "変換後の pixel buffer のフォーマットが入力と同じであること")

    // 64x48 の中央 48x48 を切り取るため、出力 x=8 は入力 x=20、出力 x=24 は入力 x=44 に対応する。
    XCTAssertEqual(luma(output, x: 8, y: 16), 20, "切り取り左側の輝度を保持すること")
    XCTAssertEqual(luma(output, x: 24, y: 16), 220, "切り取り右側の輝度を保持すること")
    // 切り取り境界 (入力 x=32) は出力 x=16 に対応する。offsetX が 0 なら境界は出力 x=21 に
    // なるため、この assertion で offsetX=8 の適用を検出できる。
    XCTAssertEqual(luma(output, x: 15, y: 16), 20, "切り取り境界の左側の輝度を保持すること")
    XCTAssertEqual(luma(output, x: 16, y: 16), 220, "切り取り境界の右側の輝度を保持すること")
  }

  /// cover が中央基準で上下を切り取ることを実画素で確認する
  func testCoverCropsCenterVerticallyWithNonUniformLuma() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 64, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 0, uv: 128))
    XCTAssertTrue(
      fillLumaRows(source, top: 30, bottom: 210, topHeight: 32),
      "テスト用の Y plane を上下で塗り分けられること")
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 32, fitMode: .cover))

    let converted = CameraVideoFit.convert(frame, settings: settings)
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      "変換後の pixel buffer のフォーマットが入力と同じであること")

    // 64x64 の中央 64x32 (offsetY=16) を切り取るため、出力 y=15 は入力 y=31、
    // 出力 y=16 は入力 y=32 に対応する。
    XCTAssertEqual(luma(output, x: 32, y: 15), 30, "切り取り境界の上側の輝度を保持すること")
    XCTAssertEqual(luma(output, x: 32, y: 16), 210, "切り取り境界の下側の輝度を保持すること")
  }

  /// contain が映像の外側を黒く塗ることを確認する
  func testContainFillsOutsideOfFrameWithBlack() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source),
      rotation: ._0,
      timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: .contain))

    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertEqual(converted.width, 64, "出力幅が指定どおりであること")
    XCTAssertEqual(converted.height, 64, "出力高が指定どおりであること")
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      "変換後の pixel buffer のフォーマットが入力と同じであること")
    // full range の黒は Y=0。映像は offsetY=8 から 48 行分だけ配置される。
    XCTAssertEqual(luma(output, x: 32, y: 2), 0, "余白が full range の黒であること")
    XCTAssertEqual(luma(output, x: 32, y: 32), 100, "映像部分の輝度を保持すること")
  }

  /// video range のフレームでは余白を Y=16 で塗ることを確認する
  func testContainFillsVideoRangeBlack() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source),
      rotation: ._0,
      timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: .contain))

    let converted = CameraVideoFit.convert(frame, settings: settings)

    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      "変換後の pixel buffer のフォーマットが入力と同じであること")
    XCTAssertEqual(luma(output, x: 32, y: 2), 16, "余白が video range の黒であること")
  }

  /// contain が横長入力の上下と縦長入力の左右に黒い余白を作ることを確認する
  func testContainFillsBlackForLetterboxBars() throws {
    // 横長の入力は上下に余白ができる。64x48 を 80x64 へ contain すると fit は 80x60、
    // offsetY は 2 になる。
    let wideSource = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let wideFrame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: wideSource), rotation: ._0, timeStampNs: 1_234)
    let wideSettings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 80, height: 64, fitMode: .contain))
    let wideConverted = CameraVideoFit.convert(wideFrame, settings: wideSettings)
    let wideOutput = try XCTUnwrap(
      (wideConverted.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
      "変換後の pixel buffer を取得できること")
    for y in [0, 1, 62, 63] {
      XCTAssertEqual(luma(wideOutput, x: 40, y: y), 0, "上下の余白の輝度が黒であること")
      let chroma = try XCTUnwrap(
        chroma(wideOutput, x: 20, y: y / 2), "上下の余白の色差を取得できること")
      XCTAssertEqual(chroma.0, 128, "上下の余白の U が黒であること")
      XCTAssertEqual(chroma.1, 128, "上下の余白の V が黒であること")
    }
    XCTAssertEqual(luma(wideOutput, x: 40, y: 32), 100, "映像部分の輝度を保持すること")

    // 縦長の入力は左右に余白ができる。48x64 を 64x64 へ contain すると fit は 48x64、
    // offsetX は 8 になる。
    let tallSource = try XCTUnwrap(
      makePixelBuffer(
        width: 48, height: 64, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let tallFrame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: tallSource), rotation: ._0, timeStampNs: 2_345)
    let tallSettings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: .contain))
    let tallConverted = CameraVideoFit.convert(tallFrame, settings: tallSettings)
    let tallOutput = try XCTUnwrap(
      (tallConverted.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
      "変換後の pixel buffer を取得できること")
    for x in [0, 1, 62, 63] {
      XCTAssertEqual(luma(tallOutput, x: x, y: 32), 0, "左右の余白の輝度が黒であること")
      let chroma = try XCTUnwrap(
        chroma(tallOutput, x: x / 2, y: 16), "左右の余白の色差を取得できること")
      XCTAssertEqual(chroma.0, 128, "左右の余白の U が黒であること")
      XCTAssertEqual(chroma.1, 128, "左右の余白の V が黒であること")
    }
    XCTAssertEqual(luma(tallOutput, x: 32, y: 32), 100, "映像部分の輝度を保持すること")
  }

  /// contain の開始位置が奇数でも、映像の最後の色差行 / 列が欠けないことを確認する
  ///
  /// 1920x1080 を 900x1600 へ contain すると fit は 900x506、中央寄せの offsetY は
  /// 547 になる (偶数丸め後は 546)。offsetY を偶数へ丸めない場合、UV コピーの行数 (253) が
  /// 最後の色差行 (526) を覆わず、最後の 1 行が黒いまま残る。横方向も同じ条件で
  /// 最後の色差列が欠ける。
  func testContainCopiesLastChromaSample() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 1920, height: 1080,
        pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, y: 100, uv: 200))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 900, height: 1600, fitMode: .contain))
    let plan = try XCTUnwrap(
      containPlan(
        inputWidth: 1920, inputHeight: 1080, rotation: ._0,
        targetWidth: 900, targetHeight: 1600),
      "contain の指定を計算できること")

    XCTAssertEqual(plan.fitHeight, 506, "映像の高さを縦横比から求めること")
    XCTAssertEqual(plan.offsetY, 546, "開始位置を色差の 2 画素単位へ丸めること")
    XCTAssertEqual(plan.offsetY % 2, 0, "開始位置が偶数であること")

    let converted = CameraVideoFit.convert(frame, settings: settings)
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      "変換後の pixel buffer のフォーマットが入力と同じであること")
    let lastChromaRow = (Int(plan.offsetY) + Int(plan.fitHeight) - 1) / 2
    let lastChroma = try XCTUnwrap(
      chroma(output, x: 449, y: lastChromaRow), "最後の色差行を取得できること")
    XCTAssertEqual(lastChroma.0, 200, "最後の色差行の U が映像の値であること")
    XCTAssertEqual(lastChroma.1, 200, "最後の色差行の V が映像の値であること")

    // 横方向も同様に、開始位置が奇数でも最後の色差列が欠けないことを確認する。
    let horizontalSource = try XCTUnwrap(
      makePixelBuffer(
        width: 1080, height: 1920,
        pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, y: 100, uv: 210))
    let horizontalFrame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: horizontalSource), rotation: ._0, timeStampNs: 2)
    let horizontalSettings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 1600, height: 900, fitMode: .contain))
    let horizontalPlan = try XCTUnwrap(
      containPlan(
        inputWidth: 1080, inputHeight: 1920, rotation: ._0,
        targetWidth: 1600, targetHeight: 900),
      "contain の指定を計算できること")

    XCTAssertEqual(horizontalPlan.fitWidth, 506, "映像の幅を縦横比から求めること")
    XCTAssertEqual(horizontalPlan.offsetX, 546, "開始位置を色差の 2 画素単位へ丸めること")
    XCTAssertEqual(horizontalPlan.offsetX % 2, 0, "開始位置が偶数であること")

    let horizontalConverted = CameraVideoFit.convert(
      horizontalFrame, settings: horizontalSettings)
    let horizontalOutput = try XCTUnwrap(
      (horizontalConverted.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
      "変換後の pixel buffer を取得できること")
    let lastChromaColumn = (Int(horizontalPlan.offsetX) + Int(horizontalPlan.fitWidth) - 1) / 2
    let horizontalChroma = try XCTUnwrap(
      chroma(horizontalOutput, x: lastChromaColumn, y: 449), "最後の色差列を取得できること")
    XCTAssertEqual(horizontalChroma.0, 210, "最後の色差列の U が映像の値であること")
    XCTAssertEqual(horizontalChroma.1, 210, "最後の色差列の V が映像の値であること")
  }

  /// 32ARGB のフレームでも contain が余白を黒く塗って映像を中央へ置くことを確認する
  func testContainSupportsARGB() throws {
    // ARGB のメモリ順は A, R, G, B。不透明な赤 (A=255, R=255, G=0, B=0) は
    // little-endian の UInt32 で 0x0000FFFF、不透明な黒は 0x000000FF になる。
    let red: UInt32 = 0x0000_FFFF
    let black: UInt32 = 0x0000_00FF
    let source = try XCTUnwrap(
      makePackedPixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_32ARGB, color: red))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: .contain))

    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertEqual(converted.width, 64, "出力幅が指定どおりであること")
    XCTAssertEqual(converted.height, 64, "出力高が指定どおりであること")
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_32ARGB,
      "変換後の pixel buffer のフォーマットが入力と同じであること")
    XCTAssertEqual(
      packedPixel(output, x: 32, y: 2), black, "余白が不透明な黒であること")
    XCTAssertEqual(
      packedPixel(output, x: 32, y: 32), red, "映像部分の色を保持すること")
  }

  /// 32BGRA のフレームでも contain が余白を黒く塗って映像を中央へ置くことを確認する
  func testContainSupportsBGRA() throws {
    // BGRA のメモリ順は B, G, R, A。不透明な赤 (B=0, G=0, R=255, A=255) は
    // little-endian の UInt32 で 0xFFFF0000、不透明な黒は 0xFF000000 になる。
    let red: UInt32 = 0xFFFF_0000
    let black: UInt32 = 0xFF00_0000
    let source = try XCTUnwrap(
      makePackedPixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_32BGRA, color: red))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0, timeStampNs: 1_234)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: .contain))

    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertEqual(converted.width, 64, "出力幅が指定どおりであること")
    XCTAssertEqual(converted.height, 64, "出力高が指定どおりであること")
    let output = try XCTUnwrap(
      (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer, "変換後の pixel buffer を取得できること")
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(output), kCVPixelFormatType_32BGRA,
      "変換後の pixel buffer のフォーマットが入力と同じであること")
    XCTAssertEqual(
      packedPixel(output, x: 32, y: 2), black, "余白が不透明な黒であること")
    XCTAssertEqual(
      packedPixel(output, x: 32, y: 32), red, "映像部分の色を保持すること")
  }

  /// 変換ごとに別の pixel buffer を返し、前のフレームの画素を上書きしないことを確認する
  ///
  /// StreamFrameOwner は最大 4 フレームを滞留させるため、6 フレームを保持して
  /// すべての出力バッファが異なることを確認する。
  func testConvertReturnsDistinctPixelBuffers() throws {
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: .contain))
    var sources: [CVPixelBuffer] = []
    var frames: [RTCVideoFrame] = []
    var convertedFrames: [RTCVideoFrame] = []
    var expectedLuma: [UInt8] = []
    for index in 0..<6 {
      let y = UInt8(10 + index * 20)
      let source = try XCTUnwrap(
        makePixelBuffer(
          width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
          y: y, uv: 128))
      sources.append(source)
      let frame = RTCVideoFrame(
        buffer: RTCCVPixelBuffer(pixelBuffer: source),
        rotation: ._0,
        timeStampNs: Int64(index))
      frames.append(frame)
      convertedFrames.append(CameraVideoFit.convert(frame, settings: settings))
      expectedLuma.append(y)
    }

    let buffers = try convertedFrames.map { converted in
      try XCTUnwrap(
        (converted.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
        "変換後の pixel buffer を取得できること")
    }
    for index in buffers.indices {
      XCTAssertEqual(
        luma(buffers[index], x: 32, y: 32), expectedLuma[index],
        "後続の変換で \(index) 番目の画素を上書きしないこと")
      for previous in 0..<index {
        XCTAssertFalse(
          buffers[index] === buffers[previous],
          "\(index) 番目と \(previous) 番目が別の pixel buffer であること")
      }
    }
  }

  /// 複数スレッドから同時に変換しても、出力バッファが共有されないことを確認する
  func testConvertConcurrentlyReturnsDistinctPixelBuffers() throws {
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: .contain))
    var inputs: [(frame: RTCVideoFrame, expectedLuma: UInt8)] = []
    for index in 0..<8 {
      let y = UInt8(10 + index * 20)
      let source = try XCTUnwrap(
        makePixelBuffer(
          width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
          y: y, uv: 128))
      let frame = RTCVideoFrame(
        buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: ._0,
        timeStampNs: Int64(index))
      inputs.append((frame, y))
    }

    let context = ConcurrentFitContext(inputs: inputs, settings: settings)
    DispatchQueue.concurrentPerform(iterations: inputs.count) { index in
      context.convert(index: index)
    }

    let outputs = context.snapshot()
    XCTAssertEqual(outputs.count, inputs.count, "すべての変換が完了すること")
    for output in outputs {
      let buffer = try XCTUnwrap(
        (output.frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
        "変換後の pixel buffer を取得できること")
      XCTAssertEqual(
        luma(buffer, x: 32, y: 32), output.expectedLuma,
        "並行変換でも \(output.index) 番目の画素を保持すること")
    }
    for current in outputs.indices {
      let currentBuffer = try XCTUnwrap(
        (outputs[current].frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
        "変換後の pixel buffer を取得できること")
      for previous in 0..<current {
        let previousBuffer = try XCTUnwrap(
          (outputs[previous].frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer,
          "変換後の pixel buffer を取得できること")
        XCTAssertFalse(
          currentBuffer === previousBuffer,
          "\(outputs[current].index) 番目と \(outputs[previous].index) 番目が別の pixel buffer であること")
      }
    }
  }

  /// 変換設定が無い場合はフレームをそのまま返すことを確認する
  func testConvertWithoutSettingsReturnsSameFrame() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: source),
      rotation: ._0,
      timeStampNs: 1_234)

    let converted = CameraVideoFit.convert(frame, settings: nil)

    XCTAssertTrue(converted === frame, "変換設定が無い場合は同じフレームを返すこと")
  }

  /// cover / contain とも変換後の rotation と timeStampNs を引き継ぐことを確認する
  func testConvertPreservesRotationAndTimeStamp() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    for rotation in [RTCVideoRotation._0, ._90, ._180, ._270] {
      for fitMode in [CameraSettings.FitMode.cover, .contain] {
        let frame = RTCVideoFrame(
          buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: rotation, timeStampNs: 1_234)
        let settings = try XCTUnwrap(
          CameraVideoFitSettings.resolve(width: 64, height: 64, fitMode: fitMode))

        let converted = CameraVideoFit.convert(frame, settings: settings)

        XCTAssertEqual(
          converted.rotation, rotation, "rotation を引き継ぐこと (\(rotation), \(fitMode))")
        XCTAssertEqual(
          converted.timeStampNs, 1_234, "timeStampNs を引き継ぐこと (\(rotation), \(fitMode))")
        XCTAssertEqual(
          converted.width, 64, "出力幅が指定どおりであること (\(rotation), \(fitMode))")
        XCTAssertEqual(
          converted.height, 64, "出力高が指定どおりであること (\(rotation), \(fitMode))")
      }
    }
  }

  /// rotation 90 の非正方形 target で出力バッファの幅と高さが入れ替わることを確認する
  func testConvertSwapsBufferDimensionsForQuarterTurn() throws {
    let source = try XCTUnwrap(
      makePixelBuffer(
        width: 64, height: 48, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    for rotation in [RTCVideoRotation._90, ._270] {
      for fitMode in [CameraSettings.FitMode.cover, .contain] {
        let frame = RTCVideoFrame(
          buffer: RTCCVPixelBuffer(pixelBuffer: source), rotation: rotation, timeStampNs: 1_234)
        let settings = try XCTUnwrap(
          CameraVideoFitSettings.resolve(width: 32, height: 64, fitMode: fitMode))

        let converted = CameraVideoFit.convert(frame, settings: settings)

        XCTAssertEqual(
          converted.width, 64,
          "バッファ座標系の幅が表示向きの高さになること (\(rotation), \(fitMode))")
        XCTAssertEqual(
          converted.height, 32,
          "バッファ座標系の高さが表示向きの幅になること (\(rotation), \(fitMode))")
        XCTAssertEqual(
          converted.rotation, rotation, "rotation を引き継ぐこと (\(rotation), \(fitMode))")
      }
    }
  }

  /// RTCCVPixelBuffer 以外のフレームは変換せずにそのまま返すことを確認する
  func testConvertWithoutRTCCVPixelBufferReturnsSameFrame() throws {
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 32, height: 32, fitMode: .cover))
    let frame = RTCVideoFrame(
      buffer: RTCI420Buffer(width: 64, height: 48), rotation: ._0, timeStampNs: 1)

    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertTrue(converted === frame, "RTCCVPixelBuffer 以外は変換しないこと")
  }

  /// 未対応ピクセルフォーマットのフレームは変換せずにそのまま返すことを確認する
  func testConvertWithUnsupportedPixelFormatReturnsSameFrame() throws {
    var source: CVPixelBuffer?
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault, 64, 48, kCVPixelFormatType_420YpCbCr8Planar, nil, &source)
    XCTAssertEqual(status, kCVReturnSuccess, "テスト用の pixel buffer を作れること")
    let pixelBuffer = try XCTUnwrap(source, "テスト用の pixel buffer を取得できること")
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: pixelBuffer), rotation: ._0, timeStampNs: 1)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 32, height: 32, fitMode: .contain))

    let converted = CameraVideoFit.convert(frame, settings: settings)

    XCTAssertTrue(converted === frame, "未対応ピクセルフォーマットは変換しないこと")
  }

  // MARK: - RTCVideoSource の再適応

  /// cover の変換結果が `RTCVideoSource` の再適応後もバッファ内に収まることを確認する
  ///
  /// `cropAndScaleWith` が返す adapted view をそのまま `RTCVideoSource` へ渡すと、
  /// `AdaptFrame` による縮小や偶数丸めの後に crop の座標系が元バッファと一致しなくなり、
  /// バッファ外の読み出しになる。cover の変換結果を実体化しておけば、再適応後も crop が
  /// 出力バッファ内に収まる。
  func testCoverFrameStaysWithinPixelBufferAfterSourceAdaptation() throws {
    let mediaChannel = try makeTestMediaChannel()
    let stream = makeSenderStreamWithVideoTrack(mediaChannel: mediaChannel)
    let renderer = RecordingVideoRenderer()
    let rendered = expectation(description: "再適応後のフレームが renderer へ届く")
    renderer.onRender = { _ in rendered.fulfill() }
    stream.videoRenderer = renderer

    let basicStream = try XCTUnwrap(stream as? BasicMediaStream, "BasicMediaStream を取得できること")
    let source = try XCTUnwrap(basicStream.nativeVideoSource, "video source を取得できること")
    // scaleResolutionDownTo などと同じ VideoAdapter の縮小経路を通す。
    source.adaptOutputFormat(toWidth: 360, height: 640, fps: 30)

    let input = try XCTUnwrap(
      makePixelBuffer(
        width: 1920, height: 1080, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        y: 100, uv: 128))
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: input),
      rotation: ._0,
      timeStampNs: 1)
    let settings = try XCTUnwrap(
      CameraVideoFitSettings.resolve(width: 720, height: 1280, fitMode: .cover))

    let converted = CameraVideoFit.convert(frame, settings: settings)
    stream.send(videoFrame: .native(capturer: nil, frame: converted))
    wait(for: [rendered], timeout: 5)

    let received = try XCTUnwrap(renderer.videoFrames.last, "再適応後のフレームが届くこと")
    XCTAssertEqual(received.width, 360, "再適応後の幅が指定どおりであること")
    XCTAssertEqual(received.height, 640, "再適応後の高さが指定どおりであること")

    let buffer = try XCTUnwrap(
      received.buffer as? RTCCVPixelBuffer, "再適応後のバッファが RTCCVPixelBuffer であること")
    let pixelBufferWidth = CVPixelBufferGetWidth(buffer.pixelBuffer)
    let pixelBufferHeight = CVPixelBufferGetHeight(buffer.pixelBuffer)
    XCTAssertEqual(pixelBufferWidth, 720, "cover の出力バッファの幅が target であること")
    XCTAssertEqual(pixelBufferHeight, 1280, "cover の出力バッファの高さが target であること")
    XCTAssertEqual(buffer.cropWidth, 720, "再適応後の crop 幅が実体化バッファの幅であること")
    XCTAssertEqual(buffer.cropHeight, 1280, "再適応後の crop 高が実体化バッファの高さであること")
    XCTAssertGreaterThanOrEqual(buffer.cropX, 0, "cropX が負でないこと")
    XCTAssertGreaterThanOrEqual(buffer.cropY, 0, "cropY が負でないこと")
    XCTAssertLessThanOrEqual(
      Int(buffer.cropX) + Int(buffer.cropWidth), pixelBufferWidth,
      "cropX + cropWidth が pixel buffer の幅内に収まること")
    XCTAssertLessThanOrEqual(
      Int(buffer.cropY) + Int(buffer.cropHeight), pixelBufferHeight,
      "cropY + cropHeight が pixel buffer の高さ内に収まること")
  }

  // MARK: - ヘルパー

  /// cover の指定を計算し、cover 以外が返った場合はテストを失敗させます。
  private func coverPlan(
    inputWidth: Int32,
    inputHeight: Int32,
    rotation: RTCVideoRotation,
    targetWidth: Int32,
    targetHeight: Int32
  ) -> CameraVideoFit.Cover? {
    guard
      let plan = CameraVideoFit.plan(
        input: CameraVideoFit.Size(width: inputWidth, height: inputHeight),
        rotation: rotation,
        target: CameraVideoFit.Size(width: targetWidth, height: targetHeight),
        fitMode: .cover)
    else {
      XCTFail("cover の指定を計算できること")
      return nil
    }
    guard case .cover(let cover) = plan else {
      XCTFail("cover の指定が返ること")
      return nil
    }
    return cover
  }

  /// contain の指定を計算し、contain 以外が返った場合はテストを失敗させます。
  private func containPlan(
    inputWidth: Int32,
    inputHeight: Int32,
    rotation: RTCVideoRotation,
    targetWidth: Int32,
    targetHeight: Int32
  ) -> CameraVideoFit.Contain? {
    guard
      let plan = CameraVideoFit.plan(
        input: CameraVideoFit.Size(width: inputWidth, height: inputHeight),
        rotation: rotation,
        target: CameraVideoFit.Size(width: targetWidth, height: targetHeight),
        fitMode: .contain)
    else {
      XCTFail("contain の指定を計算できること")
      return nil
    }
    guard case .contain(let contain) = plan else {
      XCTFail("contain の指定が返ること")
      return nil
    }
    return contain
  }

  /// 指定したピクセルフォーマットとサイズの pixel buffer を作り、Y / UV を塗ります。
  private func makePixelBuffer(
    width: Int,
    height: Int,
    pixelFormat: OSType,
    y: UInt8,
    uv: UInt8
  ) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let attributes: [String: Any] = [
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      pixelFormat,
      attributes as CFDictionary,
      &buffer)
    guard status == kCVReturnSuccess, let buffer else {
      return nil
    }
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
      return nil
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
      guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else {
        continue
      }
      let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
      let planeHeight = CVPixelBufferGetHeightOfPlane(buffer, plane)
      memset(base, plane == 0 ? Int32(y) : Int32(uv), stride * planeHeight)
    }
    return buffer
  }

  /// Y plane を左右で異なる輝度に塗ります。
  private func fillLumaHalves(
    _ buffer: CVPixelBuffer,
    left: UInt8,
    right: UInt8,
    leftWidth: Int
  ) -> Bool {
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
      return false
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
      return false
    }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
    let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    for row in 0..<height {
      for column in 0..<width {
        bytes[row * stride + column] = column < leftWidth ? left : right
      }
    }
    return true
  }

  /// Y plane を上下で異なる輝度に塗ります。
  private func fillLumaRows(
    _ buffer: CVPixelBuffer,
    top: UInt8,
    bottom: UInt8,
    topHeight: Int
  ) -> Bool {
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
      return false
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
      return false
    }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
    let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    for row in 0..<height {
      memset(bytes + row * stride, Int32(row < topHeight ? top : bottom), width)
    }
    return true
  }

  /// 指定した色で埋めた 32 ビットの pixel buffer を作ります。
  private func makePackedPixelBuffer(
    width: Int,
    height: Int,
    pixelFormat: OSType,
    color: UInt32
  ) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let attributes: [String: Any] = [
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      pixelFormat,
      attributes as CFDictionary,
      &buffer)
    guard status == kCVReturnSuccess, let buffer else {
      return nil
    }
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
      return nil
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else {
      return nil
    }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let pixels = base.assumingMemoryBound(to: UInt32.self)
    let pixelsPerRow = stride / MemoryLayout<UInt32>.size
    for row in 0..<height {
      for column in 0..<pixelsPerRow {
        pixels[row * pixelsPerRow + column] = color
      }
    }
    return buffer
  }

  /// 32 ビットの pixel buffer の指定した位置の little-endian UInt32 を返します。
  private func packedPixel(_ buffer: CVPixelBuffer, x: Int, y: Int) -> UInt32? {
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
      return nil
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else {
      return nil
    }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let pixelsPerRow = stride / MemoryLayout<UInt32>.size
    return base.assumingMemoryBound(to: UInt32.self)[y * pixelsPerRow + x]
  }

  /// UV plane の指定した位置の (U, V) を返します。
  private func chroma(_ buffer: CVPixelBuffer, x: Int, y: Int) -> (UInt8, UInt8)? {
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
      return nil
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else {
      return nil
    }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    return (bytes[y * stride + x * 2], bytes[y * stride + x * 2 + 1])
  }

  /// Y plane の指定した位置の輝度を返します。
  private func luma(_ buffer: CVPixelBuffer, x: Int, y: Int) -> UInt8? {
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
      return nil
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
      return nil
    }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    return base.assumingMemoryBound(to: UInt8.self)[y * stride + x]
  }
}

/// 並行変換テスト用の入力と結果を保持します。
///
/// `RTCVideoFrame` は Sendable ではないため、テスト内だけで共有することを明示して
/// `@unchecked Sendable` を付けます。結果へのアクセスは lock で排他します。
private final class ConcurrentFitContext: @unchecked Sendable {
  struct Output {
    let index: Int
    let frame: RTCVideoFrame
    let expectedLuma: UInt8
  }

  private let inputs: [(frame: RTCVideoFrame, expectedLuma: UInt8)]
  private let settings: CameraVideoFitSettings
  private let lock = NSLock()
  private var outputs: [Int: Output] = [:]

  init(
    inputs: [(frame: RTCVideoFrame, expectedLuma: UInt8)],
    settings: CameraVideoFitSettings
  ) {
    self.inputs = inputs
    self.settings = settings
  }

  func convert(index: Int) {
    let input = inputs[index]
    let converted = CameraVideoFit.convert(input.frame, settings: settings)
    lock.lock()
    defer { lock.unlock() }
    outputs[index] = Output(
      index: index, frame: converted, expectedLuma: input.expectedLuma)
  }

  func snapshot() -> [Output] {
    lock.lock()
    defer { lock.unlock() }
    return outputs.keys.sorted().compactMap { outputs[$0] }
  }
}
