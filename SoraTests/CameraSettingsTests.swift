import AVFoundation
import XCTest

@testable import Sora

/// `CameraSettings` の外部カメラ指定と、ハードミュート解除経路へ渡すスナップショットの
/// 写し取りを検証します。
///
/// 外部カメラの列挙・選択・送信は実機の iPad と USB カメラでしか確認できないため、
/// ここではデバイスに依存しない設定値の契約だけを検証します。
final class CameraSettingsTests: XCTestCase {
  /// deviceID を指定しない場合の既定値を確認する
  func testDeviceIDDefaultsToNil() {
    let settings = CameraSettings()

    XCTAssertNil(settings.deviceID, "deviceID の既定値が nil であること")
    XCTAssertEqual(settings.position, .front, "deviceID 未指定時は position の既定値が使われること")
  }

  /// deviceID とその他の設定を同時に指定できることを確認する
  func testDeviceIDCanBeSpecifiedWithOtherSettings() {
    let settings = CameraSettings(
      resolution: .hd1080p,
      frameRate: 15,
      position: .back,
      isEnabled: true,
      deviceID: "external-camera")

    XCTAssertEqual(settings.deviceID, "external-camera", "指定した deviceID を保持すること")
    XCTAssertEqual(settings.resolution.width, 1920, "解像度の幅を保持すること")
    XCTAssertEqual(settings.resolution.height, 1080, "解像度の高さを保持すること")
    XCTAssertEqual(settings.frameRate, 15, "フレームレートを保持すること")
    XCTAssertEqual(settings.position, .back, "deviceID と同時に position も保持すること")
    XCTAssertTrue(settings.isEnabled, "isEnabled を保持すること")
  }

  /// 外部カメラは position で特定できないため、position が .unspecified でも deviceID を保持できることを確認する
  func testDeviceIDIsKeptWithUnspecifiedPosition() {
    let settings = CameraSettings(position: .unspecified, deviceID: "external-camera")

    XCTAssertEqual(settings.position, .unspecified, "指定した position を保持すること")
    XCTAssertEqual(settings.deviceID, "external-camera", "deviceID を保持すること")
  }

  /// CameraSettingsSnapshot が deviceID を保持することを確認する
  func testSnapshotCopiesDeviceID() {
    let settings = CameraSettings(position: .unspecified, deviceID: "external-camera")
    let snapshot = CameraSettingsSnapshot(settings)

    XCTAssertEqual(snapshot.deviceID, "external-camera", "snapshot が deviceID を保持すること")
    XCTAssertEqual(snapshot.position, .unspecified, "snapshot が position を保持すること")
  }

  /// deviceID が未指定の場合に snapshot が nil を保持することを確認する
  func testSnapshotKeepsNilDeviceID() {
    let snapshot = CameraSettingsSnapshot(CameraSettings(position: .back))

    XCTAssertNil(snapshot.deviceID, "deviceID 未指定時は snapshot も nil であること")
    XCTAssertEqual(snapshot.position, .back, "snapshot が position を保持すること")
  }
}
