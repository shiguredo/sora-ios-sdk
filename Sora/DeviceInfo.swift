import Foundation
import UIKit

/// :nodoc:
func currentMachineName() -> String {
  currentSysctlString(sysctlName: "hw.machine")
}

/// 指定した sysctl name の値を文字列として取得します。取得に失敗した場合は空文字を返します。
///
/// 値を NUL 終端された文字列として取得できる sysctl name だけを受け付けます。
/// name に NUL を含む場合と、取得した値を文字列として読めない場合は空文字を返します。
/// :nodoc:
func currentSysctlString(sysctlName: String) -> String {
  // sysctlbyname は name を C 文字列として読む。埋め込み NUL があると後続が黙って
  // 切り捨てられるため、そのような name は受け付けない。
  guard !sysctlName.utf8.contains(0) else {
    Logger.warn(type: .sora, message: "failed to read sysctl value: name contains NUL")
    return ""
  }

  let sysctlNamePtr = UnsafeMutableBufferPointer<Int8>
    .allocate(capacity: sysctlName.utf8CString.count)
  // sysctlName.utf8CString と同じ長さのバッファへ初期化する。allocate 直後の
  // baseAddress は非 nil で、sysctlNamePtr は defer で関数の終わりに解放する。
  _ = unsafe sysctlNamePtr.initialize(from: sysctlName.utf8CString)
  defer {
    // allocate と対になっており、エラーで早期 return する経路でも必ず解放する。
    unsafe sysctlNamePtr.deallocate()
  }
  // allocate 直後の UnsafeMutableBufferPointer は非 nil が保証される
  // swiftlint:disable:next force_unwrapping
  let sysctlNameBase = sysctlNamePtr.baseAddress!

  var valueLen = 0
  // 1 回目の sysctlbyname は値を書き込まず、必要なバッファ長を oldlenp へ書き込む。
  let lengthResult = unsafe sysctlbyname(sysctlNameBase, nil, &valueLen, nil, 0)
  // 戻り値が 0 以外なら取得に失敗している。valueLen が 0 以下の場合もバッファを
  // 確保して読む対象がない。
  guard isUsableSysctlLength(result: lengthResult, length: valueLen) else {
    Logger.warn(
      type: .sora,
      message:
        "failed to read sysctl value length: name=\(sysctlName), result=\(lengthResult), length=\(valueLen)"
    )
    return ""
  }

  let valuePtr = UnsafeMutableBufferPointer<Int8>.allocate(capacity: valueLen)
  defer {
    // allocate と対になっており、2 回目の sysctlbyname が失敗しても必ず解放する。
    unsafe valuePtr.deallocate()
  }
  // allocate 直後の UnsafeMutableBufferPointer は非 nil が保証される
  // swiftlint:disable:next force_unwrapping
  let valueBase = valuePtr.baseAddress!

  // 2 回目の sysctlbyname は、確保したバッファへ値を書き込み、成功時には valueLen を
  // 実際にコピーしたバイト数へ更新する。
  let valueResult = unsafe sysctlbyname(sysctlNameBase, valueBase, &valueLen, nil, 0)
  // 2 回目の戻り値と、更新後の長さが確保したバッファの範囲に収まるかを確認する。
  guard
    isUsableSysctlLength(
      result: valueResult, length: valueLen, capacity: valuePtr.count)
  else {
    Logger.warn(
      type: .sora,
      message:
        "failed to read sysctl value: name=\(sysctlName), result=\(valueResult), length=\(valueLen), capacity=\(valuePtr.count)"
    )
    return ""
  }
  // String(cString:) が読む範囲がバッファ内に収まり、NUL で終端されていることを
  // 確認してから文字列へ変換する。
  guard unsafe valuePtr[valueLen - 1] == 0 else {
    Logger.warn(
      type: .sora,
      message: "failed to read sysctl value: name=\(sysctlName), value is not NUL-terminated")
    return ""
  }
  // sysctlbyname が書き込んだ NUL 終端の文字列を読む。valuePtr はこの関数の終わりに
  // defer で解放されるまで有効で、String(cString:) は値をコピーする。
  return unsafe String.init(cString: valueBase)
}

/// 1 回目の `sysctlbyname` の戻り値と得られた長さが、値の読み出しに使えるかを返します。
///
/// NUL 終端は確認しません。
/// 境界値をテストから検証するため internal としています。公開 API ではありません。
func isUsableSysctlLength(result: Int32, length: Int) -> Bool {
  result == 0 && length > 0
}

/// 2 回目の `sysctlbyname` の戻り値と得られた長さが、確保したバッファの範囲に
/// 収まるかを返します。
///
/// NUL 終端は確認しません。
/// 境界値をテストから検証するため internal としています。公開 API ではありません。
func isUsableSysctlLength(result: Int32, length: Int, capacity: Int) -> Bool {
  isUsableSysctlLength(result: result, length: length) && length <= capacity
}

/// :nodoc:
func currentSystemInfo() -> (systemName: String, systemVersion: String) {
  // main thread で DispatchQueue.main.sync を呼ぶとデッドロックするため分岐します。
  // 逆に main thread 以外では MainActor.assumeIsolated を直接呼べないため、
  // main queue へ同期してから UIDevice.current を参照します。
  if Thread.isMainThread {
    return MainActor.assumeIsolated {
      (UIDevice.current.systemName, UIDevice.current.systemVersion)
    }
  }
  return DispatchQueue.main.sync {
    MainActor.assumeIsolated {
      (UIDevice.current.systemName, UIDevice.current.systemVersion)
    }
  }
}

/// `DeviceInfo.current` の初期 snapshot と、利用者が設定した値を保持する storage です。
///
/// `@unchecked Sendable` としている根拠は、保持する `DeviceInfo?` への全アクセスが
/// 単一の `NSLock` 区間であることです。この lock は葉として扱い、保持したまま
/// MainActor や main queue を同期 wait しません。
final class DeviceInfoStorage: @unchecked Sendable {
  private let lock = NSLock()
  private var storedValue: DeviceInfo?

  var value: DeviceInfo? {
    lock.lock()
    defer { lock.unlock() }
    return storedValue
  }

  /// storage が保持している値を返します。未設定の場合は `create` で生成します。
  ///
  /// `create` は lock を保持せずに呼び出し元の thread で実行します。次の契約に従うこと。
  /// - 設定済みの場合は `create` を呼びません。
  /// - 未設定の場合は `create` の結果を publish し、その値を返します。
  /// - 並行に複数回呼ばれ得ます。publish されるのは、生成後に publish 用の lock を最初に
  ///   取った 1 回の結果だけで、他の生成結果は破棄されます。
  /// - `create` の実行中に setter または別の呼び出しが値を publish した場合は、その値を
  ///   返します。
  /// - `create` から `current(create:)` を再帰呼び出ししないこと (publish 前に再入すると
  ///   `create` が再び呼ばれ、無限に再帰します)。
  /// - `create` から `set(_:)` を呼ぶことはできます。setter の値が優先されます。
  func current(create: () -> DeviceInfo) -> DeviceInfo {
    // 最初の lock 区間では値の確認だけを行い、publish は 2 回目の lock 区間で行います。
    // 生成はどちらの lock 区間でも行いません。
    if let value = self.value {
      return value
    }
    let created = create()
    lock.lock()
    defer { lock.unlock() }
    if let value = storedValue {
      return value
    }
    storedValue = created
    return created
  }

  /// 値を設定します。以後の取得はこの値を返します。
  func set(_ value: DeviceInfo) {
    lock.lock()
    defer { lock.unlock() }
    storedValue = value
  }
}

/// :nodoc:
public struct DeviceInfo: Sendable {
  /// 初期 snapshot と setter の値を保持する storage です。
  ///
  /// stored な `static var` は `nonisolated(unsafe)` を付けない限り Swift 6 で error に
  /// なるため、mutable な値は `static let` の storage に閉じ込めています。
  /// `static let` の初期化子では storage の生成だけを行います。ここで初期 snapshot を
  /// 生成すると、Swift の static 初期化ロックを保持したまま `currentSystemInfo()` が
  /// `DispatchQueue.main.sync` を呼び、main thread が同じ static 初期化を待つと deadlock する
  /// 経路があります。
  private static let storage = DeviceInfoStorage()

  /// 現在の端末情報です。
  ///
  /// getter / setter は SDK 内部の lock で保護され、任意の thread から読み書きできます。
  /// setter はプロセス全体の値に影響します。
  /// 初期 snapshot は未設定のまま最初の getter を呼んだときに生成します。setter が先に
  /// 呼ばれた場合は生成しません。
  /// 生成は storage の lock の外で行うため、storage の lock を保持したまま main queue を
  /// 待つことはありません。main thread 以外から呼んだ `currentSystemInfo()` は main queue へ同期するため、
  /// main thread を塞いだ状態から background thread が初回取得する呼び出し側の待ちは
  /// SDK では防げません。main thread が main queue を処理できる状態を保ってください。
  /// background thread で初回取得する場合は、その前に main thread で一度
  /// `DeviceInfo.current` を取得してください。初回取得後は保持している値を返すため、
  /// main queue へ同期しません。main thread では background thread の完了を
  /// `DispatchSemaphore.wait` や `DispatchGroup.wait`、`DispatchQueue.concurrentPerform`
  /// などで同期 wait しないでください。
  /// setter は source compatibility 維持のために残しています。
  public static var current: DeviceInfo {
    get {
      storage.current(create: DeviceInfo.makeSnapshot)
    }
    set {
      storage.set(newValue)
    }
  }

  /// 現在の端末情報から `DeviceInfo` を生成します。
  ///
  /// `current` の初期 snapshot の生成と、テストからの実生成経路の検証で共有します。
  /// main thread 以外から呼ぶと `currentSystemInfo()` が main queue へ同期するため、main queue を
  /// 停止させた状態から呼ばないこと。
  static func makeSnapshot() -> DeviceInfo {
    let system = currentSystemInfo()
    return DeviceInfo(
      machineName: currentMachineName(),
      systemName: system.systemName,
      systemVersion: system.systemVersion)
  }

  public let machineName: String
  public let systemName: String
  public let systemVersion: String

  public var description: String {
    "\(machineName); \(systemName) \(systemVersion)"
  }

  init(machineName: String, systemName: String, systemVersion: String) {
    self.machineName = machineName
    self.systemName = systemName
    self.systemVersion = systemVersion
  }
}
