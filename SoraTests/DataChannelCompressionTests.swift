import Foundation
import XCTest

@testable import Sora

/// ZLibUtil の圧縮・解凍の往復、zlib 形式との互換性、unzip の境界値・異常系を検証するテストです。
///
/// モックやスタブは使用せず、ZLibUtil の zip / unzip と bufferSize だけを使います。
final class DataChannelCompressionTests: XCTestCase {
  // ZLibUtil.unzip が扱う展開結果の最大長です。
  private let bufferSize = ZLibUtil.bufferSize

  // Adler-32 の法です。ゼロだけのデータでは、この長さのゼロを追加してもチェックサムが変わらない。
  private let adler32Modulus = 65_521

  // DataChannel の最大メッセージサイズに対応する ZLibUtil.bufferSize が 262,144 バイトで
  // あることを固定します。
  func testBufferSizeIs262144() {
    XCTAssertEqual(
      ZLibUtil.bufferSize, 262_144,
      "最大バッファ長が 262,144 バイトであること")
  }

  // 通常の長さのデータを圧縮して解凍すると元のデータに戻ることを確認します。
  func testZipAndUnzipRoundTrip() throws {
    let original = Data("compressed message".utf8)
    let compressed = try XCTUnwrap(ZLibUtil.zip(original), "通常のデータを圧縮できること")
    let unzipped = try XCTUnwrap(ZLibUtil.unzip(compressed), "通常のデータを解凍できること")
    XCTAssertEqual(unzipped, original, "解凍すると元のデータに戻ること")
  }

  // 1 バイトの短いデータを圧縮して解凍すると元のデータに戻ることを確認します。
  func testZipAndUnzipRoundTripWithSmallPayload() throws {
    let original = Data([0x01])
    let compressed = try XCTUnwrap(ZLibUtil.zip(original), "短いデータを圧縮できること")
    let unzipped = try XCTUnwrap(ZLibUtil.unzip(compressed), "短いデータを解凍できること")
    XCTAssertEqual(unzipped, original, "短いデータも解凍すると元のデータに戻ること")
  }

  // ZLibUtil.zip の出力が zlib のヘッダーと Adler-32 の形式に一致することを確認します。
  func testZipUsesZlibHeaderAndAdler32() throws {
    let original = Data("compressed message".utf8)
    let compressed = try XCTUnwrap(ZLibUtil.zip(original), "通常のデータを圧縮できること")
    XCTAssertEqual(
      Array(compressed.prefix(2)), [0x78, 0x5E], "zlib ヘッダーが付与されること")
    XCTAssertEqual(
      Array(compressed.suffix(4)), [0x45, 0xA9, 0x07, 0x3B],
      "Adler-32 が big-endian で付与されること")
  }

  // 標準の zlib 実装で生成した固定の圧縮データを解凍できることを確認します。
  //
  // zip と unzip の双方が同じ誤りを持つ往復テストだけでは検出できない、ヘッダーや
  // チェックサム形式の退行を検出するため、外部実装で生成したバイト列を固定します。
  func testUnzipAcceptsFixedZlibData() throws {
    // zlib.compress(b"compressed message") の出力
    let compressed = Data([
      0x78, 0x9C, 0x4B, 0xCE, 0xCF, 0x2D, 0x28, 0x4A, 0x2D, 0x2E, 0x4E, 0x4D, 0x51, 0xC8, 0x05,
      0x52,
      0x89, 0xE9, 0xA9, 0x00, 0x45, 0xA9, 0x07, 0x3B,
    ])
    let unzipped = try XCTUnwrap(ZLibUtil.unzip(compressed), "標準の zlib データを解凍できること")
    XCTAssertEqual(
      unzipped, Data("compressed message".utf8), "解凍結果が元のデータと一致すること")
  }

  // 展開結果が最大長ちょうどになる圧縮データを成功として扱うことを確認します。
  func testUnzipAcceptsOutputOfExactlyBufferSize() throws {
    let original = Data(repeating: 0x5A, count: bufferSize)
    let compressed = try XCTUnwrap(ZLibUtil.zip(original), "最大長のデータを圧縮できること")
    let unzipped = try XCTUnwrap(
      ZLibUtil.unzip(compressed), "展開結果が最大長ちょうどの場合は成功すること")
    XCTAssertEqual(unzipped, original, "展開結果の内容が元のデータと一致すること")
  }

  // 展開結果が最大長を超え、現在の decode 用バッファへ切り詰めたデータの Adler-32 が
  // 保存されたチェックサムと一致する圧縮データを失敗として扱うことを確認します。
  //
  // ゼロだけのデータでは、adler32Modulus バイトのゼロを追加しても Adler-32 は変わらない。
  // decode 用バッファと同じ bufferSize + 1 バイトのゼロに adler32Modulus バイトのゼロを追加した
  // データを圧縮し、切り詰めたデータのチェックサムが保存値と一致する条件を作ります。
  func testUnzipRejectsOutputLargerThanBufferSizeWithMatchingTruncatedChecksum() throws {
    var original = Data(repeating: 0, count: bufferSize + 1)
    original.append(Data(repeating: 0, count: adler32Modulus))
    let compressed = try XCTUnwrap(
      ZLibUtil.zip(original), "最大長を超えるデータを圧縮できること")
    let truncatedChecksum = try XCTUnwrap(
      ZLibUtil.zip(Data(original.prefix(bufferSize + 1)))?.suffix(4),
      "切り詰めたデータのチェックサムを取得できること")
    XCTAssertEqual(
      truncatedChecksum, compressed.suffix(4),
      "切り詰めたデータのチェックサムが保存された値と一致すること")
    XCTAssertNil(
      ZLibUtil.unzip(compressed), "切り詰めたデータのチェックサムが一致しても失敗とすること")
  }

  // バッファ長が bufferSize バイトだった旧実装で、切り詰めたデータの Adler-32 が
  // 保存されたチェックサムと一致する入力を、現行実装は失敗として扱うことを確認します。
  func testUnzipRejectsOutputWhenLegacyBufferSizeTruncationMatchesChecksum() throws {
    var original = Data(repeating: 0, count: bufferSize)
    original.append(Data(repeating: 0, count: adler32Modulus))
    let compressed = try XCTUnwrap(
      ZLibUtil.zip(original), "最大長を超えるデータを圧縮できること")
    let truncatedChecksum = try XCTUnwrap(
      ZLibUtil.zip(Data(original.prefix(bufferSize)))?.suffix(4),
      "最大長へ切り詰めたデータのチェックサムを取得できること")
    XCTAssertEqual(
      truncatedChecksum, compressed.suffix(4),
      "最大長へ切り詰めたデータのチェックサムが保存された値と一致すること")
    XCTAssertNil(
      ZLibUtil.unzip(compressed), "展開結果が最大長を超える場合は失敗とすること")
  }

  // 展開結果が最大長を 1 バイトだけ超える圧縮データを失敗として扱うことを確認します。
  //
  // 展開結果が decode 用バッファにちょうど収まる場合も、最大長を超えるため失敗として
  // 扱うことを固定します。`size <= bufferSize + 1` と判定する退行を検出します。
  func testUnzipRejectsOutputOfExactlyBufferSizePlusOne() throws {
    let original = Data(repeating: 0x5A, count: bufferSize + 1)
    let compressed = try XCTUnwrap(
      ZLibUtil.zip(original), "最大長を 1 バイト超えるデータを圧縮できること")
    XCTAssertNil(
      ZLibUtil.unzip(compressed), "展開結果が最大長を 1 バイト超える場合も失敗とすること")
  }

  // 保存されたチェックサムが展開結果と一致しない場合は失敗として扱うことを確認します。
  func testUnzipRejectsBrokenChecksum() throws {
    let original = Data("broken checksum".utf8)
    var compressed = try XCTUnwrap(ZLibUtil.zip(original), "チェックサム検証用のデータを圧縮できること")
    let lastIndex = compressed.index(before: compressed.endIndex)
    compressed[lastIndex] ^= 0xFF
    XCTAssertNil(
      ZLibUtil.unzip(compressed), "チェックサムが一致しない圧縮データを失敗とすること")
  }

  // 有効な zlib データでも展開結果が空になる場合は失敗として扱うことを確認します。
  func testUnzipRejectsValidZlibDataWithEmptyOutput() {
    // zlib.compress(b"") の出力
    let compressed = Data([0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01])
    XCTAssertNil(ZLibUtil.unzip(compressed), "展開結果が空になる場合は失敗とすること")
  }

  // 圧縮データとして解釈できない入力は失敗として扱うことを確認します。
  func testUnzipRejectsInvalidCompressedData() {
    let input = Data([0x78, 0x5E, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00])
    XCTAssertNil(ZLibUtil.unzip(input), "解釈できない圧縮データを失敗とすること")
  }

  // 最低長に満たない入力は失敗として扱うことを確認します。
  func testUnzipRejectsInputShorterThanMinimumLength() {
    for count in [0, 1, 5, 6] {
      let input = Data(repeating: 0, count: count)
      XCTAssertNil(
        ZLibUtil.unzip(input), "\(count) バイトの入力は最低長に満たないため失敗とすること")
    }
  }

  // 最低長ちょうどの入力でも、圧縮データとして解釈できない場合は失敗として扱うことを
  // 確認します。
  func testUnzipRejectsMinimumLengthInputWithInvalidPayload() {
    let input = Data(repeating: 0, count: 7)
    XCTAssertNil(
      ZLibUtil.unzip(input), "最低長ちょうどの入力でも不正な圧縮データは失敗とすること")
  }

  // 非ゼロの startIndex を持つ Data の slice でも解凍できることを確認します。
  func testUnzipAcceptsDataSliceInput() throws {
    let original = Data("slice input".utf8)
    let compressed = try XCTUnwrap(ZLibUtil.zip(original), "slice 検証用のデータを圧縮できること")
    let padded = Data([0xFF, 0xFF]) + compressed + Data([0xFF])
    let slice = padded[2..<(padded.count - 1)]
    XCTAssertNotEqual(slice.startIndex, 0, "slice の startIndex が 0 でないこと")
    let unzipped = try XCTUnwrap(ZLibUtil.unzip(slice), "Data の slice を解凍できること")
    XCTAssertEqual(unzipped, original, "slice からの解凍結果が元のデータと一致すること")
  }
}
