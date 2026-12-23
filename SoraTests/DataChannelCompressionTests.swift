import Foundation
import XCTest

@testable import Sora

/// ZLibUtil の圧縮・解凍の往復と unzip の境界値・異常系を検証するテストです。
///
/// モックやスタブは使用せず、ZLibUtil の zip / unzip と bufferSize だけを使います。
final class DataChannelCompressionTests: XCTestCase {
  // ZLibUtil.unzip が扱う展開結果の最大長です。
  private let bufferSize = ZLibUtil.bufferSize

  // 通常の長さのデータを圧縮して解凍すると元のデータに戻ることを確認します。
  func testZipAndUnzipRoundTrip() throws {
    let original = Data("compressed message".utf8)
    let compressed = try XCTUnwrap(ZLibUtil.zip(original), "通常のデータを圧縮できること")
    let unzipped = try XCTUnwrap(ZLibUtil.unzip(compressed), "通常のデータを解凍できること")
    XCTAssertEqual(unzipped, original, "解凍すると元のデータに戻ること")
  }

  // 展開結果が最大長ちょうどになる圧縮データを成功として扱うことを確認します。
  func testUnzipAcceptsOutputOfExactlyBufferSize() throws {
    let original = Data(repeating: 0x5A, count: bufferSize)
    let compressed = try XCTUnwrap(ZLibUtil.zip(original), "最大長のデータを圧縮できること")
    let unzipped = try XCTUnwrap(
      ZLibUtil.unzip(compressed), "展開結果が最大長ちょうどの場合は成功すること")
    XCTAssertEqual(unzipped.count, bufferSize, "展開結果の長さが最大長であること")
    XCTAssertEqual(unzipped, original, "展開結果の内容が元のデータと一致すること")
  }

  // 展開結果が最大長を超え、現在の decode 用バッファへ切り詰めたデータの Adler-32 が
  // 保存されたチェックサムと一致する圧縮データを失敗として扱うことを確認します。
  //
  // ゼロだけのデータでは、65521 バイトのゼロを追加しても Adler-32 は変わらない。
  // decode 用バッファと同じ bufferSize + 1 バイトのゼロに 65521 バイトのゼロを追加した
  // データを圧縮し、切り詰めたデータのチェックサムが保存値と一致する条件を作ります。
  func testUnzipRejectsOutputLargerThanBufferSizeWithMatchingTruncatedChecksum() throws {
    var original = Data(repeating: 0, count: bufferSize + 1)
    original.append(Data(repeating: 0, count: 65_521))
    let compressed = try XCTUnwrap(
      ZLibUtil.zip(original), "切り詰めたデータのチェックサムが一致するデータを圧縮できること")
    let truncatedChecksum = try XCTUnwrap(
      ZLibUtil.zip(Data(original.prefix(bufferSize + 1)))?.suffix(4),
      "切り詰めたデータのチェックサムを取得できること")
    XCTAssertEqual(
      truncatedChecksum, compressed.suffix(4),
      "切り詰めたデータのチェックサムが保存された値と一致すること")
    XCTAssertNil(
      ZLibUtil.unzip(compressed), "切り詰めたデータのチェックサムが一致しても失敗とすること")
  }

  // decode 用バッファを最大長ちょうどに戻すと切り詰めたデータの Adler-32 が保存された
  // チェックサムと一致する圧縮データを失敗として扱うことを確認します。
  //
  // 現在のバッファ長 bufferSize + 1 では切り詰めたデータのチェックサムが保存値と
  // 一致しないが、バッファ長を bufferSize に戻すと切り詰めたデータのチェックサムが
  // 一致し、切り詰めたデータを成功として返してしまう条件を固定します。
  func testUnzipRejectsOutputWhenTruncationToBufferSizeMatchesChecksum() throws {
    var original = Data(repeating: 0, count: bufferSize)
    original.append(Data(repeating: 0, count: 65_521))
    let compressed = try XCTUnwrap(
      ZLibUtil.zip(original), "最大長を超えるデータを圧縮できること")
    let truncatedChecksum = try XCTUnwrap(
      ZLibUtil.zip(Data(original.prefix(bufferSize)))?.suffix(4),
      "最大長へ切り詰めたデータのチェックサムを取得できること")
    XCTAssertEqual(
      truncatedChecksum, compressed.suffix(4),
      "最大長へ切り詰めたデータのチェックサムが保存された値と一致すること")
    XCTAssertNil(
      ZLibUtil.unzip(compressed), "展開結果が最大長を超える場合は切り詰めず失敗とすること")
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
}
