import AVFoundation
import XCTest

@testable import Sora

/// `CameraSettings` の外部カメラ指定、送信する映像の出力サイズとフィットモード、
/// ハードミュート解除経路へ渡すスナップショットの写し取りを検証します。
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

  /// 出力サイズとフィットモードの既定値を確認する
  func testVideoFitDefaultsToNoOutputSizeAndCover() {
    let settings = CameraSettings()

    XCTAssertNil(settings.width, "出力サイズの幅の既定値が nil であること")
    XCTAssertNil(settings.height, "出力サイズの高さの既定値が nil であること")
    XCTAssertEqual(settings.fitMode, .cover, "フィットモードの既定値が cover であること")
    XCTAssertNil(settings.videoFitSettings, "出力サイズ未指定時は変換設定を作らないこと")
  }

  /// 出力サイズとフィットモードを同時に指定できることを確認する
  func testVideoFitCanBeSpecified() {
    let settings = CameraSettings(
      resolution: .hd1080p,
      frameRate: 15,
      position: .back,
      width: 720,
      height: 1280,
      fitMode: .contain)

    XCTAssertEqual(settings.width, 720, "出力サイズの幅を保持すること")
    XCTAssertEqual(settings.height, 1280, "出力サイズの高さを保持すること")
    XCTAssertEqual(settings.fitMode, .contain, "フィットモードを保持すること")
    XCTAssertEqual(settings.videoFitSettings?.width, 720, "変換設定の幅を保持すること")
    XCTAssertEqual(settings.videoFitSettings?.height, 1280, "変換設定の高さを保持すること")
    XCTAssertEqual(settings.videoFitSettings?.fitMode, .contain, "変換設定のフィットモードを保持すること")
    XCTAssertEqual(settings.resolution, .hd1080p, "取得解像度は出力サイズの指定で変わらないこと")
  }

  /// CameraSettingsSnapshot が出力サイズとフィットモードを保持することを確認する
  func testSnapshotCopiesVideoFit() throws {
    let settings = CameraSettings(width: 720, height: 1280, fitMode: .contain)
    let snapshot = CameraSettingsSnapshot(settings)

    let videoFit = try XCTUnwrap(snapshot.videoFitSettings, "snapshot から変換設定を作れること")
    XCTAssertEqual(videoFit.width, 720, "snapshot の変換設定の幅が一致すること")
    XCTAssertEqual(videoFit.height, 1280, "snapshot の変換設定の高さが一致すること")
    XCTAssertEqual(videoFit.fitMode, .contain, "snapshot の変換設定のフィットモードが一致すること")
  }

  /// 出力サイズが無効な場合に snapshot が変換設定を作らないことを確認する
  func testSnapshotDoesNotResolveInvalidVideoFit() {
    let snapshot = CameraSettingsSnapshot(CameraSettings(width: 720, height: nil))

    XCTAssertNil(snapshot.videoFitSettings, "高さ未指定時は変換設定を作らないこと")
  }

  /// 出力サイズの高さが 1 以下の場合に変換設定を作らないことを確認する
  func testVideoFitRejectsInvalidOutputSize() {
    XCTAssertNil(
      CameraSettings(width: 32, height: 0).videoFitSettings,
      "高さが 0 の場合は変換設定を作らないこと")
    XCTAssertNil(
      CameraSettings(width: 32, height: 1).videoFitSettings,
      "高さが 1 の場合は変換設定を作らないこと")
  }
}
