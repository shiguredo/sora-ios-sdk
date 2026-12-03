import AVFoundation
import CoreMedia
import Foundation
import XCTest

@testable import Sora

/// `CameraVideoCapturer` の flip の解像度決定と切り替え先 position、接続時の capturer 解決、
/// devices の一意性、目標解像度の読み書きを検証します。
final class CameraVideoCapturerTests: XCTestCase {
  /// 目標解像度が設定されている場合はその寸法を返すことを確認する
  func testFlipTargetDimensionsUsesTargetResolution() {
    let dimensions = CameraVideoCapturer.flipTargetDimensions(
      targetResolution: .hd1080p,
      currentDimensions: CMVideoDimensions(width: 1280, height: 720))

    XCTAssertEqual(dimensions.width, 1920, "目標解像度の幅を返すこと")
    XCTAssertEqual(dimensions.height, 1080, "目標解像度の高さを返すこと")
  }

  /// 目標解像度が未設定の場合は現在のフォーマットの寸法を返すことを確認する
  func testFlipTargetDimensionsFallsBackToCurrentDimensions() {
    let current = CMVideoDimensions(width: 1280, height: 720)
    let dimensions = CameraVideoCapturer.flipTargetDimensions(
      targetResolution: nil,
      currentDimensions: current)

    XCTAssertEqual(dimensions.width, current.width, "現在のフォーマットの幅を返すこと")
    XCTAssertEqual(dimensions.height, current.height, "現在のフォーマットの高さを返すこと")
  }

  /// capturer の目標解像度が owner 経由で読み書きされることを確認する
  func testCapturerTargetResolutionUsesOwner() throws {
    try XCTSkipIf(
      CameraVideoCapturer.devices.isEmpty, "実カメラが無いため capturer を生成できません")
    let device = try XCTUnwrap(CameraVideoCapturer.devices.first)
    let capturer = CameraVideoCapturer(device: device)

    capturer.targetResolution = .hd1080p
    XCTAssertEqual(capturer.targetResolution, .hd1080p, "設定した目標解像度を読み出せること")
    XCTAssertEqual(
      CameraStateOwner.shared.targetResolution(id: capturer.id), .hd1080p,
      "owner に目標解像度が保持されること")

    capturer.targetResolution = nil
    XCTAssertNil(capturer.targetResolution, "nil を設定すると未設定に戻ること")
    XCTAssertNil(
      CameraStateOwner.shared.targetResolution(id: capturer.id),
      "owner の目標解像度が未設定に戻ること")
  }

  /// flip の切り替え先が front と back の反対になることを確認する
  func testFlipTargetPositionSwapsFrontAndBack() {
    XCTAssertEqual(
      CameraVideoCapturer.flipTargetPosition(for: .front), .back,
      "front からは back へ切り替えること")
    XCTAssertEqual(
      CameraVideoCapturer.flipTargetPosition(for: .back), .front,
      "back からは front へ切り替えること")
  }

  /// front / back 以外の position では flip の切り替え先がないことを確認する
  func testFlipTargetPositionRejectsUnspecifiedPosition() {
    XCTAssertNil(
      CameraVideoCapturer.flipTargetPosition(for: .unspecified),
      "外部カメラなど front / back 以外では切り替え先を返さないこと")
  }

  /// deviceID が一致するデバイスが無い場合に cameraError を返すことを確認する
  func testResolveCapturerFailsForUnknownDeviceID() {
    XCTAssertThrowsError(
      try CameraVideoCapturer.resolveCapturer(
        deviceID: UUID().uuidString, position: .front)
    ) { error in
      guard case SoraError.cameraError(let reason) = error else {
        XCTFail("SoraError.cameraError が返ること: \(error)")
        return
      }
      XCTAssertTrue(
        reason.contains("deviceID"),
        "deviceID が見つからないことを示す理由が含まれること: \(reason)")
    }
  }

  /// deviceID が position より優先され、指定したデバイスが選ばれることを確認する
  ///
  /// 実カメラが無い Simulator では実行できないため、その場合はスキップする。
  func testResolveCapturerPrefersDeviceIDOverPosition() throws {
    let devices = CameraVideoCapturer.devices
    try XCTSkipIf(
      devices.isEmpty, "実カメラが無いため deviceID 優先を検証できません")
    let device = try XCTUnwrap(devices.first)
    let otherPosition: AVCaptureDevice.Position = (device.position == .back) ? .front : .back

    let capturer = try CameraVideoCapturer.resolveCapturer(
      deviceID: device.uniqueID, position: otherPosition)

    XCTAssertEqual(
      capturer.device.uniqueID, device.uniqueID,
      "deviceID で指定したデバイスが position より優先されること")
  }

  /// deviceID が未指定で position が .unspecified の場合に cameraError を返すことを確認する
  func testResolveCapturerRejectsUnspecifiedPositionWithoutDeviceID() {
    XCTAssertThrowsError(
      try CameraVideoCapturer.resolveCapturer(deviceID: nil, position: .unspecified)
    ) { error in
      guard case SoraError.cameraError(let reason) = error else {
        XCTFail("SoraError.cameraError が返ること: \(error)")
        return
      }
      XCTAssertTrue(
        reason.contains(".unspecified"),
        "position が .unspecified であることを示す理由が含まれること: \(reason)")
    }
  }

  /// devices が uniqueID の重複したデバイスを含まないことを確認する
  func testDevicesHaveUniqueIDs() throws {
    let devices = CameraVideoCapturer.devices
    try XCTSkipIf(
      devices.isEmpty, "実カメラが無いため devices の一意性を検証できません")
    let uniqueIDs = devices.map(\.uniqueID)
    XCTAssertEqual(
      uniqueIDs.count, Set(uniqueIDs).count,
      "同じ uniqueID のデバイスが重複して含まれないこと")
  }

  /// 外部カメラが devices に含まれ、その uniqueID で解決できることを確認する
  ///
  /// iPadOS 17.0 以降の iPad に USB 外部カメラを接続した実機でのみ実行できる。
  func testDevicesContainExternalCameraOnIPad() throws {
    guard #available(iOS 17.0, *) else {
      throw XCTSkip("iOS 17.0 未満では外部カメラを検証できません")
    }
    let devices = CameraVideoCapturer.devices
    try XCTSkipUnless(
      devices.contains { $0.deviceType == .external },
      "外部カメラを接続した実機でないため外部カメラの列挙を検証できません")
    let external = try XCTUnwrap(devices.first { $0.deviceType == .external })

    let capturer = try CameraVideoCapturer.resolveCapturer(
      deviceID: external.uniqueID, position: .front)

    XCTAssertEqual(
      capturer.device.uniqueID, external.uniqueID,
      "外部カメラの uniqueID から同じデバイスが解決されること")
  }
}
