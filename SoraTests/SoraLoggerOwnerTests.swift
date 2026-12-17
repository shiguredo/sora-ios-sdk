// このファイルは `#if DEBUG` のテスト用アクセサに依存するため、Debug 構成でのみビルドできます。

import WebRTC
import XCTest

@testable import Sora

/// `SoraLoggerOwner` の severity による絞り込みと generation の契約を確認します。
///
/// テスト用の owner は process-wide のログ初期化とログ出力先の登録を行わないため、WebRTC の
/// ログ出力を変更しません。このテストでは `shouldEmit` の判定と、`setSeverity` / `stop` による
/// 状態遷移だけを確認します。`initializeLoggingIfNeeded()`、`warnInitializationFailureIfNeeded()`、
/// 実際のログ出力先の出力、`Sora.finish()` との連携は検証しません。
final class SoraLoggerOwnerTests: XCTestCase {
  /// severity を `verbose` / `info` / `warning` / `error` / `none` の順に並べたものです。
  private static let severities: [RTCLoggingSeverity] = [.verbose, .info, .warning, .error, .none]

  /// 行がしきい値、列がメッセージの severity に対応する出力判定の期待値です。
  private static let expectedEmissions: [[Bool]] = [
    [true, true, true, true, false],
    [false, true, true, true, false],
    [false, false, true, true, false],
    [false, false, false, true, false],
    [false, false, false, false, false],
  ]

  /// severity の更新と出力判定を並行に実行しても generation が進まないこと。
  ///
  /// データ競合の検出は TSan での実行を前提とし、通常実行では generation の不変だけを
  /// 確認します。
  func testConcurrentSetSeverityAndShouldEmitDoesNotAdvanceGeneration() {
    let owner = SoraLoggerOwner()
    let initialGeneration = owner.currentGenerationForTesting
    let iterations = 100
    owner.setSeverity(.verbose)

    DispatchQueue.concurrentPerform(iterations: iterations) { index in
      if index.isMultiple(of: 2) {
        owner.setSeverity(index.isMultiple(of: 4) ? .verbose : .error)
      } else {
        _ = owner.shouldEmit(generation: initialGeneration, severity: .info)
      }
    }

    XCTAssertEqual(
      owner.currentGenerationForTesting, initialGeneration,
      "severity の更新と出力判定を並行に実行しても generation が進まないこと")
  }

  /// 既定の severity は `.none` で、どの severity のメッセージも出力しないこと。
  func testDefaultSeverityDoesNotEmitMessages() {
    let owner = SoraLoggerOwner()
    let generation = owner.currentGenerationForTesting

    for severity in Self.severities {
      XCTAssertFalse(
        owner.shouldEmit(generation: generation, severity: severity),
        "既定の severity では \(severity) のメッセージを出力しないこと")
    }
  }

  /// 現在の generation と severity の全組み合わせで出力判定が正しいこと。
  func testShouldEmitUsesCurrentGenerationAndSeverity() {
    let owner = SoraLoggerOwner()
    let generation = owner.currentGenerationForTesting
    XCTAssertEqual(
      Self.expectedEmissions.count, Self.severities.count,
      "期待値表の行数が severity の数と一致すること")
    for expectedByMessage in Self.expectedEmissions {
      XCTAssertEqual(
        expectedByMessage.count, Self.severities.count,
        "期待値表の各行の列数が severity の数と一致すること")
    }

    for (threshold, expectedByMessage) in zip(Self.severities, Self.expectedEmissions) {
      owner.setSeverity(threshold)
      for (messageSeverity, expected) in zip(Self.severities, expectedByMessage) {
        XCTAssertEqual(
          owner.shouldEmit(generation: generation, severity: messageSeverity),
          expected,
          "severity \(threshold) のときの \(messageSeverity) の判定が期待と一致すること")
      }
    }
    owner.setSeverity(.verbose)
    XCTAssertFalse(
      owner.shouldEmit(generation: generation - 1, severity: .error),
      "古い generation は severity に関係なく出力しないこと")
    XCTAssertFalse(
      owner.shouldEmit(generation: generation + 1, severity: .error),
      "異なる generation は severity に関係なく出力しないこと")
  }

  /// severity を実行中に変更しても generation は変わらず、変更後の severity で絞り込まれること。
  func testSetSeverityChangesFilterWithoutAdvancingGeneration() {
    let owner = SoraLoggerOwner()
    let initialGeneration = owner.currentGenerationForTesting

    owner.setSeverity(.warning)
    XCTAssertEqual(
      owner.currentGenerationForTesting, initialGeneration,
      "severity の変更では generation が進まないこと")
    XCTAssertTrue(
      owner.shouldEmit(generation: initialGeneration, severity: .warning),
      "変更後の severity 以上のメッセージは出力すること")
    XCTAssertFalse(
      owner.shouldEmit(generation: initialGeneration, severity: .info),
      "変更後の severity より詳細なメッセージは出力しないこと")

    owner.setSeverity(.none)
    XCTAssertFalse(
      owner.shouldEmit(generation: initialGeneration, severity: .error),
      "severity が .none の場合はどのメッセージも出力しないこと")
  }

  /// stop すると generation が進み、停止前の generation のメッセージは出力されないこと。
  func testStopInvalidatesPreviousGeneration() {
    let owner = SoraLoggerOwner()
    owner.setSeverity(.verbose)
    let generation = owner.currentGenerationForTesting

    XCTAssertTrue(
      owner.shouldEmit(generation: generation, severity: .error),
      "停止前は現在の generation の error メッセージを出力すること")
    owner.stop()

    XCTAssertFalse(
      owner.shouldEmit(generation: generation, severity: .error),
      "停止前の generation は出力しないこと")
    XCTAssertEqual(owner.currentGenerationForTesting, generation + 1, "停止で generation が進むこと")
  }
}
