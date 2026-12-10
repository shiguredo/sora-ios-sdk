import CoreVideo
import Foundation
import WebRTC

// MARK: - cover / contain の出力バッファ

/// cover / contain の出力バッファを作り、変換結果を実体化する CoreVideo の実装です。
///
/// 出力バッファは `CVPixelBufferPool` から都度取得します。`MediaStream.send(videoFrame:)` は
/// 非同期で配送し、`StreamFrameOwner` が最大 4 フレームを滞留させることがあるため、
/// 単一のバッファを使い回すと配送待ちやエンコード中の前フレームの画素データを上書きします。
///
/// `CameraVideoFit` から参照するため internal とします。モジュール外には公開しません。
enum CameraVideoPixelBuffer {
  /// 出力バッファの最小数。StreamFrameOwner の滞留上限 4、変換中の 1、余裕 1。
  private static let outputBufferMinimumCount = 6

  /// フィットバッファの最小数。出力 1 と拡大縮小中の 1。
  private static let fitBufferMinimumCount = 2

  /// cover / contain で変換できるピクセルフォーマットかを返します。
  ///
  /// 420v / 420f / BGRA / 32ARGB を対象にします。
  private static func supports(_ pixelFormat: OSType) -> Bool {
    switch pixelFormat {
    case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      kCVPixelFormatType_32BGRA,
      kCVPixelFormatType_32ARGB:
      return true
    default:
      return false
    }
  }

  /// cover の出力バッファを作り、切り取りと拡大縮小を実体化します。
  ///
  /// `source` は `cropAndScaleWith` が返す view で、元の pixel buffer と crop 情報を
  /// 保持しています。`cropAndScaleTo` はその crop 情報を使って元の pixel buffer から
  /// 読み出し、指定サイズの出力バッファへ書き込みます。
  ///
  /// 失敗した場合は `nil` を返します。呼び出し側はフレームを破棄せず、元のフレームを
  /// そのまま送信します。
  static func makeCoverBuffer(
    source: RTCCVPixelBuffer,
    width: Int,
    height: Int
  ) -> CVPixelBuffer? {
    let pixelFormat = CVPixelBufferGetPixelFormatType(source.pixelBuffer)
    guard supports(pixelFormat) else {
      return nil
    }
    guard
      let output = CameraPixelBufferPoolTable.shared.makeBuffer(
        width: width,
        height: height,
        pixelFormat: pixelFormat,
        minimumBufferCount: outputBufferMinimumCount)
    else {
      return nil
    }
    guard cropAndScale(source, to: output) else {
      return nil
    }
    return output
  }

  /// contain の出力バッファを作り、指定サイズへ拡大縮小した映像を中央へ合成します。
  ///
  /// 失敗した場合は `nil` を返します。呼び出し側はフレームを破棄せず、元のフレームを
  /// そのまま送信します。
  static func makeContainBuffer(
    source: CVPixelBuffer,
    contain: CameraVideoFit.Contain
  ) -> CVPixelBuffer? {
    let pixelFormat = CVPixelBufferGetPixelFormatType(source)
    guard supports(pixelFormat) else {
      return nil
    }
    let outputWidth = Int(contain.bufferWidth)
    let outputHeight = Int(contain.bufferHeight)
    let fitWidth = Int(contain.fitWidth)
    let fitHeight = Int(contain.fitHeight)
    guard
      let output = CameraPixelBufferPoolTable.shared.makeBuffer(
        width: outputWidth,
        height: outputHeight,
        pixelFormat: pixelFormat,
        minimumBufferCount: outputBufferMinimumCount),
      let fit = CameraPixelBufferPoolTable.shared.makeBuffer(
        width: fitWidth,
        height: fitHeight,
        pixelFormat: pixelFormat,
        minimumBufferCount: fitBufferMinimumCount)
    else {
      return nil
    }
    guard fillBlack(output, pixelFormat: pixelFormat) else {
      return nil
    }
    guard scale(source: source, to: fit) else {
      return nil
    }
    guard copy(from: fit, to: output, contain: contain) else {
      return nil
    }
    return output
  }

  /// 変換用の pixel buffer pool をすべて破棄します。
  static func releasePools() {
    CameraPixelBufferPoolTable.shared.removeAll()
  }

  /// 出力バッファ全体を黒で塗ります。
  ///
  /// NV12 の黒は video range では Y=16 / UV=128、full range では Y=0 / UV=128 です。
  /// ロックや plane の取得に失敗した場合は `false` を返します。
  private static func fillBlack(_ pixelBuffer: CVPixelBuffer, pixelFormat: OSType) -> Bool {
    guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else {
      return false
    }
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    switch pixelFormat {
    case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
      guard CVPixelBufferGetPlaneCount(pixelBuffer) == 2 else {
        return false
      }
      let yValue =
        pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ? Int32(16) : Int32(0)
      for plane in 0..<CVPixelBufferGetPlaneCount(pixelBuffer) {
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, plane) else {
          return false
        }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, plane)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, plane)
        memset(base, plane == 0 ? yValue : 128, stride * height)
      }
      return true
    case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32ARGB:
      guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
        return false
      }
      let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
      let height = CVPixelBufferGetHeight(pixelBuffer)
      // BGRA のメモリ順は B, G, R, A、ARGB は A, R, G, B。不透明な黒は little-endian の
      // UInt32 でそれぞれ 0xFF000000 / 0x000000FF になる。
      let value: UInt32 =
        pixelFormat == kCVPixelFormatType_32BGRA ? 0xFF00_0000 : 0x0000_00FF
      let pixels = base.assumingMemoryBound(to: UInt32.self)
      let pixelsPerRow = stride / MemoryLayout<UInt32>.size
      for row in 0..<height {
        for column in 0..<pixelsPerRow {
          pixels[row * pixelsPerRow + column] = value
        }
      }
      return true
    default:
      return false
    }
  }

  /// 入力全体を出力バッファのサイズへ拡大縮小して書き込みます。
  private static func scale(source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
    // crop 情報を持つ `RTCCVPixelBuffer` ではなく、入力の `CVPixelBuffer` 全体を対象にするため
    // 包み直す。
    let sourceBuffer = RTCCVPixelBuffer(pixelBuffer: source)
    return cropAndScale(sourceBuffer, to: destination)
  }

  /// 指定した view の crop 情報を使って出力バッファへ拡大縮小します。
  ///
  /// `cropAndScaleTo` は NV12 の場合に一時バッファを必要とするため、必要なサイズを
  /// 問い合わせて確保します。BGRA / ARGB は一時バッファが不要です。
  private static func cropAndScale(
    _ source: RTCCVPixelBuffer,
    to destination: CVPixelBuffer
  ) -> Bool {
    let width = Int32(CVPixelBufferGetWidth(destination))
    let height = Int32(CVPixelBufferGetHeight(destination))
    let tempBufferSize = source.bufferSizeForCroppingAndScaling(
      toWidth: width, height: height)
    if tempBufferSize > 0 {
      let tempBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Int(tempBufferSize))
      defer { tempBuffer.deallocate() }
      return source.cropAndScale(to: destination, withTempBuffer: tempBuffer)
    }
    return source.cropAndScale(to: destination, withTempBuffer: nil)
  }

  /// 拡大縮小した映像を出力バッファの指定位置へコピーします。
  ///
  /// ピクセルフォーマットごとに plane の構造が異なるため、Y / UV / BGRA / ARGB を個別に扱います。
  /// NV12 の UV plane は 2 バイトで 1 つの色差を表すため、幅を 2 の倍数に丸めてコピーします。
  /// contain の開始位置は plan で偶数へ丸めていますが、念のため色差だけ 2 バイト単位の
  /// 境界へ丸めてコピーします。
  private static func copy(
    from source: CVPixelBuffer,
    to destination: CVPixelBuffer,
    contain: CameraVideoFit.Contain
  ) -> Bool {
    let pixelFormat = CVPixelBufferGetPixelFormatType(source)
    guard pixelFormat == CVPixelBufferGetPixelFormatType(destination) else {
      return false
    }
    guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else {
      return false
    }
    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
    guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else {
      return false
    }
    defer { CVPixelBufferUnlockBaseAddress(destination, []) }

    let offsetX = Int(contain.offsetX)
    let offsetY = Int(contain.offsetY)
    let width = Int(contain.fitWidth)
    let height = Int(contain.fitHeight)
    switch pixelFormat {
    case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
      guard
        let sourceY = CVPixelBufferGetBaseAddressOfPlane(source, 0),
        let sourceUV = CVPixelBufferGetBaseAddressOfPlane(source, 1),
        let destinationY = CVPixelBufferGetBaseAddressOfPlane(destination, 0),
        let destinationUV = CVPixelBufferGetBaseAddressOfPlane(destination, 1)
      else {
        return false
      }
      copyRows(
        RowCopy(
          source: sourceY,
          sourceStride: CVPixelBufferGetBytesPerRowOfPlane(source, 0),
          destination: destinationY,
          destinationStride: CVPixelBufferGetBytesPerRowOfPlane(destination, 0),
          byteCount: width,
          rowCount: height,
          x: offsetX,
          y: offsetY))
      copyRows(
        RowCopy(
          source: sourceUV,
          sourceStride: CVPixelBufferGetBytesPerRowOfPlane(source, 1),
          destination: destinationUV,
          destinationStride: CVPixelBufferGetBytesPerRowOfPlane(destination, 1),
          byteCount: ((width + 1) / 2) * 2,
          rowCount: (height + 1) / 2,
          x: (offsetX / 2) * 2,
          y: offsetY / 2))
    case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32ARGB:
      // BGRA / ARGB は 4 バイト / ピクセルのままコピーする。
      guard
        let sourceBase = CVPixelBufferGetBaseAddress(source),
        let destinationBase = CVPixelBufferGetBaseAddress(destination)
      else {
        return false
      }
      copyRows(
        RowCopy(
          source: sourceBase,
          sourceStride: CVPixelBufferGetBytesPerRow(source),
          destination: destinationBase,
          destinationStride: CVPixelBufferGetBytesPerRow(destination),
          byteCount: width * 4,
          rowCount: height,
          x: offsetX * 4,
          y: offsetY))
    default:
      return false
    }
    return true
  }

  /// 行ごとにコピーする範囲です。
  private struct RowCopy {
    /// コピー元の先頭
    let source: UnsafeMutableRawPointer

    /// コピー元の行のバイト数
    let sourceStride: Int

    /// コピー先の先頭
    let destination: UnsafeMutableRawPointer

    /// コピー先の行のバイト数
    let destinationStride: Int

    /// 1 行にコピーするバイト数
    let byteCount: Int

    /// コピーする行数
    let rowCount: Int

    /// コピー先の x オフセット (バイト)
    let x: Int

    /// コピー先の y オフセット (行)
    let y: Int
  }

  /// 行ごとにバイト列をコピーします。
  ///
  /// 呼び出し側が lock したバッファのポインタを渡す前提です。`byteCount` または
  /// `rowCount` が 0 以下の場合は何もしません。
  private static func copyRows(_ copy: RowCopy) {
    guard copy.byteCount > 0, copy.rowCount > 0 else {
      return
    }
    for row in 0..<copy.rowCount {
      memcpy(
        copy.destination + (copy.y + row) * copy.destinationStride + copy.x,
        copy.source + row * copy.sourceStride,
        copy.byteCount)
    }
  }
}

// MARK: - ピクセルバッファプール

/// `CVPixelBufferPool` をサイズとピクセルフォーマットごとに保持します。
///
/// cover / contain の出力バッファと、拡大縮小の書き込み先をプールから取得し、
/// 参照がなくなったバッファを再利用します。同じサイズ・フォーマット・最小バッファ数の
/// プールを全フレームで共有します。
///
/// プールはカメラの停止時 (`CameraVideoCapturer.stop`) と解放時 (`CameraStateOwner.release`)
/// に破棄され、変換済みの pixel buffer を長時間保持しません。
///
/// `@unchecked Sendable` としているのは、可変状態が `pools` だけで、その読み書きをすべて
/// `lock` で排他しているためです。
private final class CameraPixelBufferPoolTable: @unchecked Sendable {
  static let shared = CameraPixelBufferPoolTable()

  private struct Key: Hashable {
    let width: Int
    let height: Int
    let pixelFormat: OSType
    let minimumBufferCount: Int
  }

  private let lock = NSLock()
  private var pools: [Key: CVPixelBufferPool] = [:]

  /// プールから pixel buffer を取得します。
  ///
  /// プールまたは pixel buffer の生成に失敗した場合は `nil` を返します。
  func makeBuffer(
    width: Int,
    height: Int,
    pixelFormat: OSType,
    minimumBufferCount: Int
  ) -> CVPixelBuffer? {
    let key = Key(
      width: width,
      height: height,
      pixelFormat: pixelFormat,
      minimumBufferCount: minimumBufferCount)
    lock.lock()
    defer { lock.unlock() }
    let pool: CVPixelBufferPool?
    if let cached = pools[key] {
      pool = cached
    } else {
      pool = Self.makePool(
        width: width,
        height: height,
        pixelFormat: pixelFormat,
        minimumBufferCount: minimumBufferCount)
      pools[key] = pool
    }
    guard let pool else {
      return nil
    }
    // CoreVideo の pool は可変オブジェクトのため、buffer の生成も lock 内で行う。
    var buffer: CVPixelBuffer?
    let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
    guard status == kCVReturnSuccess else {
      return nil
    }
    return buffer
  }

  /// 保持しているプールをすべて破棄します。
  ///
  /// プールを破棄しても、すでに frame が保持している pixel buffer は解放されません。
  func removeAll() {
    lock.lock()
    defer { lock.unlock() }
    pools.removeAll()
  }

  /// ピクセルバッファを再利用するプールを作ります。
  private static func makePool(
    width: Int,
    height: Int,
    pixelFormat: OSType,
    minimumBufferCount: Int
  ) -> CVPixelBufferPool? {
    let pixelBufferAttributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let poolAttributes: [String: Any] = [
      kCVPixelBufferPoolMinimumBufferCountKey as String: minimumBufferCount
    ]
    var pool: CVPixelBufferPool?
    let status = CVPixelBufferPoolCreate(
      kCFAllocatorDefault,
      poolAttributes as CFDictionary,
      pixelBufferAttributes as CFDictionary,
      &pool)
    guard status == kCVReturnSuccess else {
      return nil
    }
    return pool
  }
}
