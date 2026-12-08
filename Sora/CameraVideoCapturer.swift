import Foundation
import WebRTC

/// `AVCaptureDevice.Format` をカメラキューへ受け渡すための内部ラッパーです。
///
/// `AVCaptureDevice.Format` 自体は `Sendable` ではありませんが、このラッパーに格納した値は
/// カメラキュー上の `start` に渡す用途に限定します。`@unchecked Sendable` はこの前提に
/// 依存します。
struct CameraCaptureFormatBox: @unchecked Sendable {
  let format: AVCaptureDevice.Format
}

/// カメラ操作の完了通知を並行処理境界へ渡すための、用途限定の内部ラッパーです。
///
/// 公開カメラ API から受け取った完了ハンドラーを、次の 3 経路へ渡すために使います。
/// - カメラ操作用の直列 queue の block
/// - その queue 上で実行される `completionBeforeEvent:` の引数
/// - native の `startCapture` の完了 block
///
/// `@unchecked Sendable` を認める根拠は、次の 3 条件をすべて満たすことです。
/// - 可変状態を持たず、保持する完了 handler は `init` で確定した `let` であること
/// - 変更前から完了 handler を渡していたのと同じ系統の境界 (カメラ操作用の直列 queue の
///   block と、その queue 上で実行される native の完了 block) を包み直すだけで、
///   配送先・通知順序・呼び出し回数を変えず、別系統の境界へ新たに渡さないこと
/// - 保持するのは完了 handler の closure だけで、SDK 内部の参照型を新たに保持しないこと
///
/// 生成はカメラ操作の経路ごとに 1 つだけ行い、1 回だけ実行する使用契約です (型では強制されません)。
/// `Sendable` にするのはこの入れ物だけで、handler とその捕捉状態を `Sendable` にはしません。
/// 捕捉状態の所有と同期は、呼び出しスレッドを保証しない既存の挙動の下で利用者の責務です。
/// 実行スレッドの同一性・直列性も契約にしません。
final class CameraOperationCompletionBox: @unchecked Sendable {
  private let completionHandler: (Error?) -> Void

  init(_ completionHandler: @escaping (Error?) -> Void) {
    self.completionHandler = completionHandler
  }

  func callAsFunction(_ error: Error?) {
    completionHandler(error)
  }
}

/// 引数を取らないカメラ操作の完了通知を並行処理境界へ渡すための、用途限定の内部ラッパーです。
///
/// `CameraOperationCompletionBox` は `(Error?) -> Void` 専用で、`completionBeforeEvent:` の
/// 型として複数箇所から参照されているため汎用化しません。`() -> Void` 用はこの box に分けます。
///
/// `@unchecked Sendable` を認める根拠は、次の 3 条件をすべて満たすことです。
/// - 可変状態を持たず、保持する完了 handler は `init` で確定した `let` であること
/// - 変更前から完了 handler を渡していたのと同じ系統の境界 (native の `stopCapture` の
///   完了 block) を包み直すだけで、配送先・通知順序・呼び出し回数を変えず、
///   別系統の境界へ新たに渡さないこと
/// - 保持するのは完了 handler の closure だけで、SDK 内部の参照型を新たに保持しないこと
///
/// 生成は `stopNative` の先頭で 1 つだけ行い、1 回だけ実行する使用契約です (型では強制されません)。
/// `Sendable` にするのはこの入れ物だけで、handler とその捕捉状態を `Sendable` にはしません。
/// 捕捉状態の所有と同期は、呼び出しスレッドを保証しない既存の挙動の下で利用者の責務です。
/// 実行スレッドの同一性・直列性も契約にしません。
private final class CameraStopCompletionBox: @unchecked Sendable {
  private let completionHandler: () -> Void

  init(_ completionHandler: @escaping () -> Void) {
    self.completionHandler = completionHandler
  }

  func callAsFunction() {
    completionHandler()
  }
}

/// PeerChannel がカメラへ設定した送信ストリームを、`streams` の更新と独立して保持します。
///
/// redirect では一時的に `streams` が空になるため、カメラ停止が完了するまで所有情報を
/// 別途保持しないと、接続失敗時に停止対象を失います。
///
/// `@unchecked Sendable` としているのは、可変状態が `senderStream` だけで、
/// その読み書きをすべて `lock` で排他しているためです。
final class CameraCaptureOwnership: @unchecked Sendable {
  private let lock = NSLock()
  private var senderStream: MediaStream?

  func set(senderStream: MediaStream) {
    lock.lock()
    self.senderStream = senderStream
    lock.unlock()
  }

  func currentSenderStream() -> MediaStream? {
    lock.lock()
    defer { lock.unlock() }
    return senderStream
  }

  func clear(ifOwnedBy senderStream: MediaStream) {
    lock.lock()
    if self.senderStream === senderStream {
      self.senderStream = nil
    }
    lock.unlock()
  }
}

/// 映像送信元の開始予約を、接続と送信ストリームに紐付けて管理します。
///
/// 状態は process-wide のレジストリへ集約し、SDK 内部 API と公開カメラ API が
/// 同じ送信ストリームへカメラと画面共有を同時に開始する競合を防ぎます。
/// 非同期開始は世代付きの予約で検証し、停止または切断後に遅れて完了した開始を無効化します。
///
/// `@unchecked Sendable` としているのは、可変状態が process-wide な `Registry` だけで、
/// その読み書きを `Registry` の lock で排他しているためです。この型自身が持つのは
/// init で確定する `ownerID` だけです。
final class VideoSourceCoordinator: @unchecked Sendable {
  enum Source: Equatable, Sendable {
    case camera
    case screen
  }

  struct Reservation: Equatable, Sendable {
    fileprivate let ownerID: UUID
    fileprivate let generation: UInt64
    fileprivate let source: Source
  }

  /// 画面キャプチャ開始の予約が失敗した理由です。
  ///
  /// 呼び出し元が失敗理由ごとに利用者へ案内するエラーを変えられるようにします。
  /// カメラ側の `beginCamera` は失敗理由を区別しない既存の契約を維持します。
  enum ScreenStartFailure: Error, Equatable, Sendable {
    /// この接続がカメラ予約中もしくはカメラ動作中、または同じ送信ストリームで別の接続が
    /// カメラを予約中もしくは動作中です。
    case cameraInUse
    /// 画面キャプチャの停止に失敗し、後始末待ちの状態です。
    case screenCleanupPending
    /// 画面キャプチャの開始中・実行中・停止中のいずれかです。
    case screenOperationInProgress
    /// 接続が切断済みで、新しい予約を受け付けられません。
    case cancelled
  }

  private enum State: Equatable, Sendable {
    case cameraStarting
    case camera
    case screenStarting
    case screen
    case screenStopping
    case screenCleanupFailed

    var source: Source {
      switch self {
      case .cameraStarting, .camera:
        return .camera
      case .screenStarting, .screen, .screenStopping, .screenCleanupFailed:
        return .screen
      }
    }
  }

  /// `MediaStream` を弱参照で包む内部ラッパーです。
  ///
  /// `@unchecked Sendable` としているのは、`value` の読み書きが外側の `Registry` の
  /// lock 下でのみ行われるためです。
  private final class WeakStream: @unchecked Sendable {
    weak var value: MediaStream?

    init(_ value: MediaStream) {
      self.value = value
    }
  }

  private struct Entry {
    var generation: UInt64 = 0
    var state: State?
    var stream: WeakStream?
    var revoked = false
  }

  /// 送信元の予約状態を接続ごとに保持する process-wide なレジストリです。
  ///
  /// `@unchecked Sendable` としているのは、可変状態が `entries` だけで、
  /// その読み書きをすべて `lock` で排他しているためです。
  private final class Registry: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]

    func register(ownerID: UUID) {
      withLock {
        entries[ownerID] = Entry()
      }
    }

    func unregister(ownerID: UUID) {
      _ = withLock {
        entries.removeValue(forKey: ownerID)
      }
    }

    func beginCamera(ownerID: UUID, stream: MediaStream) -> Reservation? {
      withLock {
        guard var entry = entries[ownerID], !entry.revoked else {
          return nil
        }
        guard entry.state == nil || entry.state == .camera else {
          return nil
        }
        guard !hasScreenReservationLocked(for: stream) else {
          return nil
        }
        entry.generation &+= 1
        entry.state = .cameraStarting
        entry.stream = WeakStream(stream)
        entries[ownerID] = entry
        return Reservation(
          ownerID: ownerID,
          generation: entry.generation,
          source: .camera)
      }
    }

    func beginScreen(ownerID: UUID, stream: MediaStream) -> Result<
      Reservation, ScreenStartFailure
    > {
      withLock {
        guard var entry = entries[ownerID], !entry.revoked else {
          return .failure(.cancelled)
        }
        if let state = entry.state {
          // State に新しい case を追加したときに失敗理由の検討を強制するため、state を直接網羅する。
          switch state {
          case .cameraStarting, .camera:
            return .failure(.cameraInUse)
          case .screenCleanupFailed:
            // 停止に失敗した後始末待ちだけは、呼び出し元が停止の再試行を案内できるよう区別する。
            return .failure(.screenCleanupPending)
          case .screenStarting, .screen, .screenStopping:
            return .failure(.screenOperationInProgress)
          }
        }
        guard !hasCameraReservationLocked(for: stream) else {
          return .failure(.cameraInUse)
        }
        entry.generation &+= 1
        entry.state = .screenStarting
        entry.stream = WeakStream(stream)
        entries[ownerID] = entry
        return .success(
          Reservation(
            ownerID: ownerID,
            generation: entry.generation,
            source: .screen))
      }
    }

    func completeCamera(_ reservation: Reservation, active: Bool) -> Bool {
      withLock {
        guard reservation.source == .camera,
          var entry = validEntryLocked(for: reservation),
          entry.state == .cameraStarting
        else {
          return false
        }
        entry.state = active ? .camera : nil
        if !active {
          entry.stream = nil
        }
        entries[reservation.ownerID] = entry
        return active
      }
    }

    func cancelCamera(_ reservation: Reservation) {
      withLock {
        guard reservation.source == .camera,
          var entry = entries[reservation.ownerID],
          entry.generation == reservation.generation,
          entry.state?.source == .camera
        else {
          return
        }
        entry.generation &+= 1
        entry.state = nil
        entry.stream = nil
        entries[reservation.ownerID] = entry
      }
    }

    func completeScreenStart(_ reservation: Reservation) -> Bool {
      withLock {
        guard reservation.source == .screen,
          var entry = validEntryLocked(for: reservation),
          entry.state == .screenStarting
        else {
          return false
        }
        entry.state = .screen
        entries[reservation.ownerID] = entry
        return true
      }
    }

    func failScreenStart(_ reservation: Reservation) {
      withLock {
        guard reservation.source == .screen,
          var entry = validEntryLocked(for: reservation),
          entry.state == .screenStarting
        else {
          return
        }
        entry.state = nil
        entry.stream = nil
        entries[reservation.ownerID] = entry
      }
    }

    func isValid(_ reservation: Reservation) -> Bool {
      withLock {
        validEntryLocked(for: reservation)?.state?.source == reservation.source
      }
    }

    func beginScreenStop(
      ownerID: UUID,
      startReservation: Reservation? = nil
    ) -> Reservation? {
      withLock {
        guard var entry = entries[ownerID], entry.state?.source == .screen else {
          return nil
        }
        if let startReservation {
          guard startReservation.ownerID == ownerID,
            startReservation.source == .screen,
            startReservation.generation == entry.generation,
            entry.state == .screenStarting || entry.state == .screen
          else {
            return nil
          }
        }
        if entry.state == .screenStopping {
          return Reservation(
            ownerID: ownerID,
            generation: entry.generation,
            source: .screen)
        }
        entry.generation &+= 1
        entry.state = .screenStopping
        entries[ownerID] = entry
        return Reservation(
          ownerID: ownerID,
          generation: entry.generation,
          source: .screen)
      }
    }

    func finishScreenStop(_ reservation: Reservation, stopped: Bool) {
      withLock {
        guard reservation.source == .screen,
          var entry = entries[reservation.ownerID],
          entry.generation == reservation.generation,
          entry.state == .screenStopping
        else {
          return
        }
        entry.state = stopped ? nil : .screenCleanupFailed
        if stopped {
          entry.stream = nil
        }
        entries[reservation.ownerID] = entry
      }
    }

    func releaseCamera(ownerID: UUID) {
      withLock {
        guard var entry = entries[ownerID], entry.state?.source == .camera else {
          return
        }
        entry.generation &+= 1
        entry.state = nil
        entry.stream = nil
        entries[ownerID] = entry
      }
    }

    func revoke(ownerID: UUID) {
      withLock {
        guard var entry = entries[ownerID] else {
          return
        }
        entry.revoked = true
        entry.generation &+= 1
        if entry.state?.source == .camera {
          entry.state = nil
          entry.stream = nil
        } else if entry.state?.source == .screen {
          entry.state = .screenStopping
        }
        entries[ownerID] = entry
      }
    }

    func hasScreenReservation(for stream: MediaStream?) -> Bool {
      guard let stream else {
        return false
      }
      return withLock {
        hasScreenReservationLocked(for: stream)
      }
    }

    func releaseCameraReservations(for stream: MediaStream, excluding ownerID: UUID? = nil) {
      withLock {
        for (candidateOwnerID, var entry) in entries
        where candidateOwnerID != ownerID
          && entry.state == .camera
          && entry.stream?.value === stream
        {
          entry.generation &+= 1
          entry.state = nil
          entry.stream = nil
          entries[candidateOwnerID] = entry
        }
      }
    }

    private func validEntryLocked(for reservation: Reservation) -> Entry? {
      guard let entry = entries[reservation.ownerID],
        !entry.revoked,
        entry.generation == reservation.generation
      else {
        return nil
      }
      return entry
    }

    private func hasScreenReservationLocked(for stream: MediaStream) -> Bool {
      entries.values.contains {
        $0.state?.source == .screen && $0.stream?.value === stream
      }
    }

    private func hasCameraReservationLocked(for stream: MediaStream) -> Bool {
      entries.values.contains {
        !$0.revoked && $0.state?.source == .camera && $0.stream?.value === stream
      }
    }

    private func withLock<T>(_ operation: () -> T) -> T {
      lock.lock()
      defer { lock.unlock() }
      return operation()
    }
  }

  private static let registry = Registry()
  private let ownerID = UUID()

  init() {
    Self.registry.register(ownerID: ownerID)
  }

  deinit {
    Self.registry.unregister(ownerID: ownerID)
  }

  func beginCamera(stream: MediaStream) -> Reservation? {
    Self.registry.beginCamera(ownerID: ownerID, stream: stream)
  }

  func beginScreen(stream: MediaStream) -> Result<Reservation, ScreenStartFailure> {
    Self.registry.beginScreen(ownerID: ownerID, stream: stream)
  }

  @discardableResult
  func completeCamera(_ reservation: Reservation, active: Bool) -> Bool {
    Self.registry.completeCamera(reservation, active: active)
  }

  func cancelCamera(_ reservation: Reservation) {
    Self.registry.cancelCamera(reservation)
  }

  @discardableResult
  func completeScreenStart(_ reservation: Reservation) -> Bool {
    Self.registry.completeScreenStart(reservation)
  }

  func failScreenStart(_ reservation: Reservation) {
    Self.registry.failScreenStart(reservation)
  }

  func isValid(_ reservation: Reservation) -> Bool {
    Self.registry.isValid(reservation)
  }

  func beginScreenStop() -> Reservation? {
    Self.registry.beginScreenStop(ownerID: ownerID)
  }

  func beginScreenStop(for startReservation: Reservation) -> Reservation? {
    Self.registry.beginScreenStop(
      ownerID: ownerID,
      startReservation: startReservation)
  }

  func finishScreenStop(_ reservation: Reservation, stopped: Bool) {
    Self.registry.finishScreenStop(reservation, stopped: stopped)
  }

  func releaseCamera() {
    Self.registry.releaseCamera(ownerID: ownerID)
  }

  func revoke() {
    Self.registry.revoke(ownerID: ownerID)
  }

  static func hasScreenReservation(for stream: MediaStream?) -> Bool {
    registry.hasScreenReservation(for: stream)
  }

  static func releaseCameraReservations(
    for stream: MediaStream,
    excluding reservation: Reservation? = nil
  ) {
    registry.releaseCameraReservations(
      for: stream,
      excluding: reservation?.ownerID)
  }
}

/// SDK と公開 API が行うプロセス全体のカメラ操作を、完了コールバックまで含めて直列化します。
///
/// クリーンアップが失敗した場合はカメラを隔離状態にし、動作状態が不明なまま別接続が
/// start / restart を実行することを防ぎます。停止成功を確認した場合だけ隔離を解除します。
///
/// `@unchecked Sendable` としているのは、可変状態が `quarantinedCapturerID` だけで、
/// その読み書きをすべて `lock` で排他しているためです。`owner` と `operationQueue` は
/// `let` で、queue 側が操作を直列化します。
final class CameraVideoCaptureCoordinator: @unchecked Sendable {
  static let shared = CameraVideoCaptureCoordinator()

  /// 隔離状態の唯一の保持先であるカメラ状態 owner です。
  ///
  /// 注入した owner を使うのは `isAvailable` / `cameraOperationRejectionError` の判定と、
  /// `quarantine` / `clearQuarantineAfterSuccessfulStop` が送る `.quarantined` /
  /// `.quarantineCleared` の適用先です。reducer の他の state、instance テーブル、pin は
  /// `CameraVideoCapturer` が常に `CameraStateOwner.shared` を参照するため
  /// process-wide な owner に作られます。
  private let owner: CameraStateOwner

  private let operationQueue = SerializedAsyncOperationQueue()
  private let lock = NSLock()
  private var quarantinedCapturerID: CameraCapturerID?

  /// owner を指定して coordinator を初期化します。
  ///
  /// 既定は process-wide な `CameraStateOwner.shared` です。テストでは shared を
  /// 汚染しないよう、テストローカルの owner を渡します。
  init(owner: CameraStateOwner = .shared) {
    self.owner = owner
  }

  /// カメラ操作を process-wide のキューへ投入します。
  @discardableResult
  func enqueue(_ operation: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
    operationQueue.enqueue(operation)
  }

  /// カメラ操作を process-wide のキューで実行し、結果を返します。
  func perform<T: Sendable>(_ operation: @escaping @Sendable () async -> T) async -> T {
    await operationQueue.perform(operation)
  }

  /// カメラ操作を process-wide のキューで実行し、結果を返します。
  func perform<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T
  {
    try await operationQueue.perform(operation)
  }

  /// 新しい start / restart を実行できる状態かを返します。
  ///
  /// 隔離状態は owner の `phase` が保持します。coordinator はキャッシュを持たず、
  /// owner の snapshot を参照します。lock を取らないため、`quarantine` /
  /// `clearQuarantineAfterSuccessfulStop` の更新より前に true を観測し得ますが、
  /// 隔離の判定と操作はすべて coordinator の直列 queue 上で行う前提のため問題に
  /// なりません。また停止要求は phase を `.quarantined` から外すため、隔離中の
  /// 回復停止が実行されている間は true を返します (この間も操作は直列化される)。
  var isAvailable: Bool {
    owner.snapshot.phase != .quarantined
  }

  /// クリーンアップ失敗を記録し、以後の start / restart を拒否します。
  ///
  /// 実際の停止を再試行できるよう、停止に失敗した capturer の ID を保持します。
  /// 停止対象が特定できない場合は ID を保持しません。
  /// ID の更新と owner への通知を同じ lock 区間で行い、別のスレッドの解除に
  /// 割り込まれて新しい隔離が解除されないようにします。
  func quarantine(capturerID: CameraCapturerID? = nil) {
    lock.lock()
    defer { lock.unlock() }
    if let capturerID {
      quarantinedCapturerID = capturerID
    }
    owner.handle(.quarantined)
  }

  /// 実際の停止成功を確認した後に隔離状態を解除します。
  ///
  /// 隔離した capturer が指定と異なる場合は解除しません (別接続の停止完了で
  /// 隔離を解除しないため)。照合・解除・ owner への通知を同じ lock 区間で行います。
  func clearQuarantineAfterSuccessfulStop(capturerID: CameraCapturerID? = nil) {
    lock.lock()
    defer { lock.unlock() }
    if let trackedID = quarantinedCapturerID, trackedID != capturerID {
      return
    }
    quarantinedCapturerID = nil
    owner.handle(.quarantineCleared)
  }

  /// 隔離状態をテストから確認します。
  var isQuarantined: Bool {
    !isAvailable
  }

  /// current capturer の送信先が、切断対象の送信ストリームと一致するかを返します。
  static func isOwned(currentStream: MediaStream?, by senderStream: MediaStream) -> Bool {
    currentStream === senderStream
  }
}

/// `CameraVideoCapturer.handlers` が参照する `CameraVideoCapturerHandlers` を保持する storage です。
///
/// 参照の get / set を `HandlerStorage` に委譲します。利用者の
/// `CameraVideoCapturer.handlers.onCapture = ...` という in-place 変更は、差し替えない限り同じ
/// instance を返すことで維持します。イベントハンドラのプロパティ自体の読み書きは、
/// `CameraVideoCapturerHandlers` が property ごとに持つ `HandlerStorage` が排他します。
///
/// `@unchecked Sendable` としているのは、`CameraVideoCapturer` (`Sendable`) の `static let` として
/// 保持するためです。可変状態 (`handlers` の参照) の読み書きは `HandlerStorage` の lock が
/// 排他しており、この型自身は可変の stored property を持ちません。
private final class CameraHandlersStorage: @unchecked Sendable {
  private let storage = HandlerStorage<CameraVideoCapturerHandlers>(CameraVideoCapturerHandlers())

  /// 現在の handlers を返します。
  func current() -> CameraVideoCapturerHandlers {
    storage.current
  }

  /// handlers を差し替えます。
  func publish(_ handlers: CameraVideoCapturerHandlers) {
    storage.current = handlers
  }
}

/// non-Sendable な `AVCaptureDevice` を lock 付きで保持する storage です。
///
/// `device` の getter / setter と `position` はこの storage の lock 下で読み書きし、
/// owner の queue を同期 wait しません。owner の command は command 開始時に
/// libwebrtc の capture session queue 上でこの storage から読み取ります。
///
/// `@unchecked Sendable` としているのは、可変状態が `device` だけで、その読み書きを
/// すべて `lock` で排他しているためです。
private final class CameraDeviceStorage: @unchecked Sendable {
  private let lock = NSLock()
  private var device: AVCaptureDevice

  init(device: AVCaptureDevice) {
    self.device = device
  }

  /// 現在のデバイスを返します。
  func current() -> AVCaptureDevice {
    lock.lock()
    defer { lock.unlock() }
    return device
  }

  /// デバイスを差し替えます。
  func setDevice(_ device: AVCaptureDevice) {
    lock.lock()
    defer { lock.unlock() }
    self.device = device
  }
}

/// non-Sendable な `RTCCameraVideoCapturer` とその delegate を保持する storage です。
///
/// どちらも init で確定し以後差し替えないため、保持するだけで安全に共有できます。
/// native の呼び出しは libwebrtc の capture session queue 上で行います。
///
/// `@unchecked Sendable` としているのは、保持する値が init で確定した `let` だけで、
/// 可変状態を持たないためです。
private final class CameraNativeStorage: @unchecked Sendable {
  private let native: RTCCameraVideoCapturer
  private let delegate: CameraVideoCapturerDelegate

  init(native: RTCCameraVideoCapturer, delegate: CameraVideoCapturerDelegate) {
    self.native = native
    self.delegate = delegate
  }

  /// `RTCCameraVideoCapturer` を返します。
  func nativeCapturer() -> RTCCameraVideoCapturer {
    native
  }

  /// `AVCaptureSession` を返します。
  func captureSession() -> AVCaptureSession {
    native.captureSession
  }
}

/// libwebrtc の capture session queue への hop を 1 箇所に閉じ込める adapter です。
///
/// `RTCCameraVideoCapturer` の native 操作と delegate callback は libwebrtc の
/// capture session queue 上でのみ行う必要があります。カメラ操作はこの adapter を
/// 経由してのみ queue へ hop し、公開 dispatcher API には依存しません。
enum CameraQueueExecutor {
  /// capture session queue 上で block を非同期で実行します。
  static func async(_ block: @escaping () -> Void) {
    RTCDispatcher.dispatchAsync(on: .typeCaptureSession, block: block)
  }
}

/// カメラをキャプチャするクラスです。
///
/// 解像度やフレームレートなどの設定は `start` 実行時に指定します。
/// カメラはパブリッシャーまたはグループの接続時に自動的に起動 (起動済みなら再起動) されます。
///
/// カメラの設定を変更したい場合は、 `change` を実行します。
///
/// 共有状態は `CameraStateOwner` が、`device` は instance ごとの lock 付き storage が、
/// `handlers` は型全体で共有する lock 付き storage (`private static let handlersStorage`) が
/// 保持します。この型が持つ instance の stored property は次の 3 つだけです。
///
/// - `id`: instance を識別する ID
/// - `deviceStorage`: `AVCaptureDevice` を保持する lock 付き storage
/// - `nativeStorage`: `RTCCameraVideoCapturer` とその delegate を保持する storage
///
/// 不変条件は次のとおりです。`RTCCameraVideoCapturer` の start / stop と
/// `AVCaptureDevice` の使用は libwebrtc の capture session queue 上でのみ行います。
/// camera queue への hop は `CameraQueueExecutor` に閉じ込めており、`start` / `stop` /
/// `restart` / `change` / `flip` はすべてこの queue を経由します。
/// frame callback (`CameraVideoCapturerDelegate.capturer(_:didCapture:)`) も
/// libwebrtc の capture session queue 上で発火する前提とします (upstream の実装を
/// 確認できないため、現行の挙動を前提とします)。
///
/// 一方で `current` / `isRunning` / `format` / `frameRate` は owner の snapshot と
/// resource テーブルから、`stream` / `targetResolution` / `videoFitSettings` は owner の
/// resource テーブルから (stream は弱参照のため capturer は `MediaStream` を保持しません)、
/// `device` / `position` は instance の lock 付き storage から、`handlers` は型全体で共有する
/// lock 付き storage から、`captureSession` は init で確定して以後差し替えない storage から
/// 読むため、任意のスレッドから呼べます。
/// `device` の setter も任意のスレッドから呼べるため、command の実行中に device を差し替えると、
/// その command が読む device は差し替え前後で変わり得ます。
/// `handlers` の get / set が排他するのは参照だけであり、返した `CameraVideoCapturerHandlers` が
/// 持つイベントハンドラのプロパティは、その instance がプロパティごとに持つ `HandlerStorage` が
/// 排他します。
/// どちらも任意のスレッドから読み書きできます。
///
/// `Sendable` に準拠するのは、共有状態を owner が、non-Sendable な実資源を
/// lock 付き storage が保持しているためです。
public final class CameraVideoCapturer: Sendable {
  /// この instance を識別する ID です。
  ///
  /// owner の instance テーブルへの登録と、状態機械の command 引数に使います。
  /// `init` の全 stored property を初期化した後に owner へ登録します。
  let id = CameraCapturerID()

  // MARK: インスタンスの取得

  /// 利用可能なデバイスのリスト
  ///
  /// `RTCCameraVideoCapturer.captureDevices()` が返す内蔵カメラに加えて、iPadOS 17.0 以降
  /// (USB-C 搭載 iPad) では USB 接続の外部カメラ (UVC) も含みます。同じ `uniqueID` のデバイスは
  /// 1 つだけ返します。
  ///
  /// 外部カメラは `AVCaptureDevice.position` が `.unspecified` になるため、 `device(for:)` では
  /// 取得できません。 `uniqueID` を `CameraSettings.deviceID` に指定してください。
  public static var devices: [AVCaptureDevice] {
    var result: [AVCaptureDevice] = []
    var knownIDs = Set<String>()
    // 内蔵カメラと外部カメラで uniqueID が重複した場合は、先に見つかった方を残す。
    func appendUnique(_ devices: [AVCaptureDevice]) {
      for device in devices {
        if knownIDs.insert(device.uniqueID).inserted {
          result.append(device)
        }
      }
    }
    appendUnique(RTCCameraVideoCapturer.captureDevices())
    guard #available(iOS 17.0, *) else {
      return result
    }
    let session = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.external],
      mediaType: .video,
      position: .unspecified)
    appendUnique(session.devices)
    return result
  }

  /// 前面のカメラに対応するデバイス
  ///
  /// owner が instance を 1 つだけ遅延生成して強参照で保持し、2 回目以降は同じ instance を
  /// 返します。`public static let` のままだと `@unchecked Sendable` の除去後に
  /// non-Sendable 型の static let になり Swift 6 でエラーになるため computed property と
  /// しています。
  public static var front: CameraVideoCapturer? {
    CameraStateOwner.shared.frontCapturer()
  }

  /// 背面のカメラに対応するデバイス
  public static var back: CameraVideoCapturer? {
    CameraStateOwner.shared.backCapturer()
  }

  /// 起動中のデバイス
  ///
  /// owner の snapshot を読みます。書き込みは owner の publish へ一本化するため
  /// setter は設けません (外部からは従来どおり読み取り専用)。
  public static var current: CameraVideoCapturer? {
    CameraStateOwner.shared.currentCapturer
  }

  /// RTCCameraVideoCapturer が保持している AVCaptureSession
  public var captureSession: AVCaptureSession { nativeStorage.captureSession() }

  /// 指定したカメラ位置にマッチした最初のデバイスを返します。
  /// device(for: .back) とすれば背面カメラを取得できます。
  ///
  /// 対象は `.front` / `.back` の内蔵カメラだけです。外部カメラは `position` が `.unspecified` に
  /// なるため、このメソッドでは取得できません。外部カメラは `devices` から `uniqueID` で検索し、
  /// `CameraSettings.deviceID` に指定してください。
  public static func device(for position: AVCaptureDevice.Position) -> AVCaptureDevice? {
    for device in CameraVideoCapturer.devices {
      switch (device.position, position) {
      case (.front, .front), (.back, .back):
        return device
      default:
        break
      }
    }
    return nil
  }

  /// 指定した `deviceID` または `position` から使用する `CameraVideoCapturer` を解決します。
  ///
  /// 接続時のカメラ起動、ハードミュート解除時のカメラ開始、 `flip` の切り替え先 capturer の
  /// 解決の 3 経路で使います。
  /// `deviceID` が指定されている場合は `position` より優先し、 `devices`
  /// から `uniqueID` が一致するデバイスを検索して新しい capturer を生成します。外部カメラは
  /// `position` で特定できないため、この経路で選択します。 `deviceID` が未指定の場合は従来どおり
  /// `position` から front / back の capturer を選びます。
  ///
  /// `deviceID` が見つからない場合、指定した `position` のカメラが見つからない場合、
  /// `deviceID` の指定が無い状態で `position` が `.front` / `.back` 以外の場合は
  /// `SoraError.cameraError` を投げます。
  static func resolveCapturer(
    deviceID: String?, position: AVCaptureDevice.Position
  ) throws -> CameraVideoCapturer {
    if let deviceID {
      guard let device = devices.first(where: { $0.uniqueID == deviceID }) else {
        throw SoraError.cameraError(
          reason: "camera device is not found for the specified deviceID: \(deviceID)")
      }
      return CameraVideoCapturer(device: device)
    }

    // front / back は静的プロパティ経由で参照し、他の接続と共有する状態と齟齬が出ないようにする。
    switch position {
    case .front:
      guard let front = CameraVideoCapturer.front else {
        throw SoraError.cameraError(reason: "front camera is not found")
      }
      return front
    case .back:
      guard let back = CameraVideoCapturer.back else {
        throw SoraError.cameraError(reason: "back camera is not found")
      }
      return back
    case .unspecified:
      throw SoraError.cameraError(
        reason: "CameraSettings.deviceID is not specified and position is .unspecified")
    @unknown default:
      guard let device = CameraVideoCapturer.device(for: position) else {
        throw SoraError.cameraError(reason: "camera device is not found for position")
      }
      return CameraVideoCapturer(device: device)
    }
  }

  /// 指定された設定に最も近い  AVCaptureDevice.Format? を返します。
  public static func format(
    width: Int32, height: Int32, for device: AVCaptureDevice, frameRate: Int? = nil
  ) -> AVCaptureDevice.Format? {
    func calcDiff(_ targetWidth: Int32, _ targetHeight: Int32, _ format: AVCaptureDevice.Format)
      -> Int32
    {
      let dimension = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
      return abs(targetWidth - dimension.width) + abs(targetHeight - dimension.height)
    }

    let supportedFormats = RTCCameraVideoCapturer.supportedFormats(for: device)

    // 指定された解像度に近いフォーマットを絞り込む
    guard let diff = supportedFormats.map({ calcDiff(width, height, $0) }).min() else {
      return nil
    }
    let formats = supportedFormats.filter { calcDiff(width, height, $0) == diff }
    guard !formats.isEmpty else {
      return nil
    }

    // この関数の引数に frameRate が指定された場合、フレームレートも考慮する
    guard let frameRate else {
      return formats.first
    }
    return formats.filter {
      $0.videoSupportedFrameRateRanges.contains(where: {
        Int($0.minFrameRate) <= frameRate && frameRate <= Int($0.maxFrameRate)
      })
    }.first ?? formats.first
  }

  /// 指定された FPS 値をサポートしているレンジが存在すれば、その値を返します。
  /// 存在しない場合はサポートされているレンジの中で最大の値を返します。
  public static func maxFrameRate(_ frameRate: Int, for format: AVCaptureDevice.Format) -> Int? {
    if format.videoSupportedFrameRateRanges.contains(where: {
      Int($0.minFrameRate) <= frameRate && frameRate <= Int($0.maxFrameRate)
    }) {
      return frameRate
    }
    return format.videoSupportedFrameRateRanges
      .max { $0.maxFrameRate < $1.maxFrameRate }
      .map { Int($0.maxFrameRate) }
  }

  /// `flip()` の切り替え先フォーマット選択に使う寸法を返します。
  ///
  /// 接続時に設定された目標解像度があればそれを優先し、未設定の場合は現在のフォーマットの
  /// 実寸を使います。`CameraSettings.Resolution` と現在の寸法だけで決まるため、
  /// 実カメラなしで検証できます。
  internal static func flipTargetDimensions(
    targetResolution: CameraSettings.Resolution?,
    currentDimensions: CMVideoDimensions
  ) -> CMVideoDimensions {
    if let targetResolution {
      return CMVideoDimensions(width: targetResolution.width, height: targetResolution.height)
    }
    return currentDimensions
  }

  /// `flip()` の切り替え先になる `AVCaptureDevice.Position` を返します。
  ///
  /// `.front` と `.back` は互いを切り替え先にします。外部カメラなどの `.unspecified` には
  /// front / back の区別がないため、切り替え先がなく `nil` を返します。
  internal static func flipTargetPosition(
    for position: AVCaptureDevice.Position
  ) -> AVCaptureDevice.Position? {
    switch position {
    case .front:
      return .back
    case .back:
      return .front
    default:
      return nil
    }
  }

  /// 引数に指定された capturer を停止し、反対の position を持つ CameraVideoCapturer を起動します。
  /// 切り替え対象は `.front` / `.back` の内蔵カメラだけです。外部カメラは front / back の区別が
  /// ないため、エラーを返して切り替えを行いません。
  /// 起動には、接続時に `CameraSettings.resolution` で設定した解像度に近いフォーマットを利用します。
  /// 接続時の解像度が設定されていない場合 (公開 `start` で起動した場合など) は、
  /// 現在のフォーマットの実寸に近いフォーマットを利用します。
  /// フレームレートは、いずれの場合も capturer の現在の値に近いものを利用します。
  /// `change()` で解像度を変更しても、接続時の解像度が設定されている場合はそちらを基準にします。
  /// また、起動された CameraVideoCapturer には capturer の保持する MediaStream が設定されます。
  ///
  /// 切り替え先の stream は start より前に設定します。RTCCameraVideoCapturer は start の
  /// completion より前から frame callback を発生させることがあり、静的に再利用される
  /// front / back capturer に前回利用時の stream が残っていると、旧 stream へ frame が
  /// 送信されるためです。stream を先行設定し、start 失敗時は元の stream へ rollback します。
  /// 切り替え元の `CameraSettings.width` / `height` / `fitMode` は切り替え先へ引き継ぎ、
  /// start 失敗時は切り替え先の元の値へ戻します。連続実行時の競合は owner の state が持つ
  /// flip 実行中フラグで防ぎます。引数には CameraVideoCapturer.current を渡してください。
  public static func flip(
    _ capturer: CameraVideoCapturer, completionHandler: @escaping ((Error?) -> Void)
  ) {
    let coordinator = CameraVideoCaptureCoordinator.shared
    let completionBox = CameraOperationCompletionBox(completionHandler)
    coordinator.enqueue {
      if let error = CameraVideoCapturer.cameraOperationRejectionError(
        coordinator: coordinator, stream: capturer.stream)
      {
        completionBox(error)
        return
      }
      _ = await flipForSDK(capturer, completionBeforeEvent: completionBox)
    }
  }

  /// 共有 coordinator から呼び出す、直列化されていないカメラ切り替え処理です。
  private static func flipUncoordinated(
    _ capturer: CameraVideoCapturer, completionHandler: @escaping ((Error?) -> Void)
  ) {
    // camera queue (libwebrtc の capture session queue) で直列化する。
    // 連続した flip (フリップボタンの連続タップ等) が同時に実行され、
    // stop / start の callback が入れ替わる競合を防ぐ。
    CameraQueueExecutor.async {
      // 引数が現在の capturer と一致することを確認する。
      // (別の capturer を渡すと、停止していない capturer への stop / stream 代入が起こるため)
      guard capturer === CameraVideoCapturer.current else {
        completionHandler(
          SoraError.cameraError(reason: "capturer is not the current camera"))
        return
      }

      // 既に flip が実行中の場合はエラーを返す (re-entrance 防止)。
      // owner の state が持つ flip 実行中フラグで判定する。
      if CameraStateOwner.shared.snapshot.isFlipping {
        completionHandler(
          SoraError.cameraError(reason: "camera flip is already in progress"))
        return
      }

      // 外部カメラ (position が .unspecified) には front / back の区別がないため、
      // format などを参照する前に切り替え不可としてエラーを返す。
      guard
        let targetPosition = CameraVideoCapturer.flipTargetPosition(
          for: capturer.device.position)
      else {
        completionHandler(
          SoraError.cameraError(
            reason: "camera flip is not supported for the current camera position"))
        return
      }

      guard let format = capturer.format else {
        completionHandler(SoraError.cameraError(reason: "format should not be nil"))
        return
      }

      guard let capturerFrameRate = capturer.frameRate else {
        completionHandler(SoraError.cameraError(reason: "frameRate should not be nil"))
        return
      }

      // 反対の position を持つ CameraVideoCapturer を取得します。
      let flip: CameraVideoCapturer
      do {
        flip = try CameraVideoCapturer.resolveCapturer(
          deviceID: nil, position: targetPosition)
      } catch {
        completionHandler(error)
        return
      }

      // 接続時に設定された目標解像度があれば、その解像度を基準に切り替え先のフォーマットを
      // 選ぶ。これにより、切り替え先が目標解像度をサポートしない場合でも、2 回目の flip で
      // 元の目標解像度に戻せる。
      let targetResolution = capturer.targetResolution
      let dimension = CameraVideoCapturer.flipTargetDimensions(
        targetResolution: targetResolution,
        currentDimensions: CMVideoFormatDescriptionGetDimensions(format.formatDescription))
      guard
        let format = CameraVideoCapturer.format(
          width: dimension.width,
          height: dimension.height,
          for: flip.device,
          frameRate: capturerFrameRate)
      else {
        completionHandler(
          SoraError.cameraError(
            reason: "CameraVideoCapturer.format failed: suitable format is not found"))
        return
      }

      guard let frameRate = CameraVideoCapturer.maxFrameRate(capturerFrameRate, for: format)
      else {
        completionHandler(
          SoraError.cameraError(
            reason:
              "CameraVideoCapturer.maxFrameRate failed: suitable frameRate is not found"))
        return
      }

      let owner = CameraStateOwner.shared
      let generation = owner.nextGeneration()

      // 切り替え先の stream を start より前に設定する。
      // (元の capturer が保持する stream を引き継ぐ)
      // start 失敗時は compare-and-swap で rollback する。
      // (command 実行中に利用者が代入していた値は破壊しない)
      let originalStream = flip.stream
      let newStream = capturer.stream
      flip.stream = newStream

      // 切り替え元の変換設定を切り替え先へ引き継ぐ。RTCCameraVideoCapturer は start の
      // 完了前から frame callback を発生させることがあるため、start より前に設定する。
      // 失敗時は切り替え先の元の値へ戻す。この apply と rollback は
      // CameraVideoCaptureCoordinator の直列化区間で行い、CAS は適用後に別の writer が
      // 値を変えた場合にその値を巻き戻さないための防御とする。
      let originalVideoFit = flip.videoFitSettings
      let flipVideoFitUpdate = CameraVideoCapturer.flipVideoFitSettingsUpdate(
        source: capturer.videoFitSettings)
      let appliedVideoFit = flipVideoFitUpdate.applied(to: originalVideoFit)
      flip.applyVideoFitSettings(flipVideoFitUpdate)

      Logger.debug(
        type: .cameraVideoCapturer,
        message: "starting flip to \(flip.device)")

      owner.handle(
        .flipRequested(
          sourceID: capturer.id, targetID: flip.id, generation: generation))

      // 内部の stop は .stopCompleted として owner へ反映し、 start の完了だけを
      // 複合コマンドの完了として返す。
      let finish: (Error?) -> Void = { error in
        if error != nil {
          // command が最後に書いた値が残っている場合だけ rollback する。
          owner.compareAndSetStream(newStream, to: originalStream, id: flip.id)
          // start より前に設定した変換設定も、command が最後に書いた値の場合だけ戻す。
          owner.compareAndSetVideoFitSettings(
            appliedVideoFit, to: originalVideoFit, id: flip.id)
          Logger.error(
            type: .cameraVideoCapturer,
            message: "failed to flip capturer: \(String(describing: error))")
        } else {
          // 使用した format と frameRate は start 成功時にだけ記録する。
          owner.setFormat(format, id: flip.id)
          flip.targetResolution = targetResolution
          owner.handle(
            .formatResolved(id: flip.id, frameRate: frameRate, generation: generation))
          Logger.debug(
            type: .cameraVideoCapturer,
            message: "succeeded to flip to \(flip.device)")
        }
        owner.handle(
          .flipCompleted(
            sourceID: capturer.id, targetID: flip.id, generation: generation,
            success: error == nil))
        completionHandler(error)
        // 利用者 handler は owner の critical section の外で呼ぶ。
        // start に成功した場合のみ onStart を呼ぶ。
        if error == nil {
          CameraVideoCapturer.handlers.onStart?(flip)
        }
      }

      capturer.stopNative {
        // 切り替え元の内部 stop の完了を owner へ反映する。
        // (この時点で切り替え元の current / isRunning が解除される)
        owner.handle(.stopCompleted(id: capturer.id, generation: generation))
        // 切り替え先の start を要求した後に、切り替え元の onStop を呼ぶ。
        // (単体の stop の完了通知と同じ位置で呼ぶ)
        flip.startNative(format: format, frameRate: frameRate) { error in
          if error != nil {
            // 現行と同じエラー表現を維持する。
            finish(SoraError.cameraError(reason: "CameraVideoCapturer.start failed"))
          } else {
            finish(nil)
          }
        }
        CameraVideoCapturer.handlers.onStop?(capturer)
      }
    }
  }

  // MARK: プロパティ

  /// 出力先のストリーム
  ///
  /// owner の resource テーブルへ同期で読み書きします。owner の queue を
  /// 同期 wait しないため、libwebrtc の capture session queue 上からの代入でも
  /// deadlock しません。
  public var stream: MediaStream? {
    get { CameraStateOwner.shared.stream(id: id) }
    set { CameraStateOwner.shared.setStream(newValue, id: id) }
  }

  /// カメラが起動中であれば ``true``
  ///
  /// owner の snapshot から読みます。更新は owner の reducer 経由で行います。
  public var isRunning: Bool {
    CameraStateOwner.shared.isRunning(id: id)
  }

  /// イベントハンドラ
  ///
  /// lock 付き storage から同一インスタンスを返します。利用者の
  /// `CameraVideoCapturer.handlers.onCapture = ...` という in-place 変更を維持します。
  public static var handlers: CameraVideoCapturerHandlers {
    get { handlersStorage.current() }
    set { handlersStorage.publish(newValue) }
  }

  /// handlers を保持する lock 付き storage
  private static let handlersStorage = CameraHandlersStorage()

  /// カメラの位置
  public var position: AVCaptureDevice.Position {
    device.position
  }

  /// 使用中のデバイス
  ///
  /// lock 付き storage から同期で読み書きします。owner の queue を同期 wait しません。
  public var device: AVCaptureDevice {
    get { deviceStorage.current() }
    set { deviceStorage.setDevice(newValue) }
  }

  /// `device` を保持する lock 付き storage
  private let deviceStorage: CameraDeviceStorage

  /// フレームレート
  ///
  /// owner の snapshot から読みます。更新は owner の reducer 経由で行います。
  public var frameRate: Int? {
    CameraStateOwner.shared.frameRate(id: id)
  }

  /// フォーマット
  ///
  /// `AVCaptureDevice.Format` は non-Sendable のため owner の resource テーブルが
  /// 保持し、ここから lock 付きで読み出します。更新はカメラ操作が resource テーブルへ
  /// 同期で行います (`frameRate` は reducer の state が保持します)。
  public var format: AVCaptureDevice.Format? {
    CameraStateOwner.shared.format(id: id)
  }

  /// `flip()` が解像度を維持するための目標解像度
  ///
  /// 接続時設定の解像度から `start` 成功時に設定し、`flip()` 成功時に切り替え先へ引き継ぎます。
  /// 公開 `start` の成功時は `nil` に戻り、`stop` / `restart` / `change` では変化しません。
  /// `nil` の場合は現在のフォーマットの実寸を使って解像度を選択します。
  /// 値は `CameraStateOwner` が capturer ID ごとに保持し、lock 付きの resource テーブルから
  /// 読み書きするため、任意のスレッドから呼べます。capturer の解放時に破棄されます。
  internal var targetResolution: CameraSettings.Resolution? {
    get { CameraStateOwner.shared.targetResolution(id: id) }
    set { CameraStateOwner.shared.setTargetResolution(newValue, id: id) }
  }

  /// 送信する映像の出力サイズとフィットモード
  ///
  /// 接続側の開始・再開経路 (`PeerChannel` / `VideoHardMuteActor`) が毎回設定し、公開 API の
  /// `start` / `restart` / `change` は直近の値を維持します。`flip()` は切り替え元の値を
  /// 切り替え先へ引き継ぎ、start 失敗時は切り替え先の元の値へ戻します。
  /// 値は `CameraStateOwner` が capturer ID ごとに保持し、lock 付きの resource テーブルから
  /// 読み書きするため、任意のスレッドから呼べます。capturer の解放時に破棄されます。
  /// 書き込みは `CameraVideoCaptureCoordinator` の直列化区間で行います。
  internal var videoFitSettings: CameraVideoFitSettings? {
    get { CameraStateOwner.shared.videoFitSettings(id: id) }
    set { CameraStateOwner.shared.setVideoFitSettings(newValue, id: id) }
  }

  /// 変換設定の更新をこの capturer へ適用します。
  ///
  /// `.keep` は直近の設定を変更せず、`.set(nil)` は解除します。開始・再開 API の引数に
  /// 単純な optional を使うと、`nil` が「変更しない」と「解除」の両方の意味になり得るため、
  /// 更新方法を型で区別します。
  ///
  /// このメソッドは `CameraVideoCaptureCoordinator` の直列化区間で呼びます。start / restart /
  /// flip の失敗時 rollback はこの直列化を前提にし、CAS は適用後に別の writer が値を変えた
  /// 場合にその値を巻き戻さないための防御です。
  internal func applyVideoFitSettings(_ update: CameraVideoFitSettingsUpdate) {
    let current = videoFitSettings
    let updated = update.applied(to: current)
    if updated != current {
      videoFitSettings = updated
    }
  }

  /// `flip()` の切り替え先へ引き継ぐ変換設定の更新を返します。
  ///
  /// 切り替え元で出力サイズが未指定の場合も `nil` を明示的に設定します。`.keep` にすると
  /// 切り替え先に残っている前回の設定がそのまま使われ、切り替え元と表示が変わります。
  internal static func flipVideoFitSettingsUpdate(
    source: CameraVideoFitSettings?
  ) -> CameraVideoFitSettingsUpdate {
    .set(source)
  }

  /// native と delegate を保持する lock 付き storage
  private let nativeStorage: CameraNativeStorage

  /// 引数に指定した device を利用して CameraVideoCapturer を初期化します。
  /// 自動的に初期化される静的プロパティ、 front/back を定義しています。
  /// 上記以外のデバイスを利用したい場合のみ CameraVideoCapturer を生成してください。
  /// 接続時の外部カメラは `CameraSettings.deviceID` で指定できるため、通常はこの init を
  /// 直接使う必要はありません。
  public init(device: AVCaptureDevice) {
    self.deviceStorage = CameraDeviceStorage(device: device)
    let delegate = CameraVideoCapturerDelegate()
    let native = RTCCameraVideoCapturer(delegate: delegate)
    self.nativeStorage = CameraNativeStorage(native: native, delegate: delegate)

    // 全 stored property の初期化後に delegate と owner へ self を渡す。
    // (初期化前に self を渡せないため、ID は自身で採番している)
    delegate.cameraVideoCapturer = self
    CameraStateOwner.shared.register(id: id, instance: self)
  }

  deinit {
    // instance が解放されたら owner の資源と state を破棄する。
    // (owner が process-wide のため、放置すると format と frameRate が残り続ける)
    CameraStateOwner.shared.release(id: id)
  }

  // MARK: カメラの操作

  /// カメラ操作を開始してよいかを確認し、拒否する場合はエラーを返します。
  ///
  /// 隔離中 (クリーンアップ失敗後) と、対象の stream に画面共有が予約されている場合は
  /// 操作を拒否します。`flip` / `start` / `restart` / `change` が共通で使います。
  /// 判定順は隔離 → 画面共有で、隔離中は画面共有の予約を確認しません。
  /// 隔離の判定は引数の coordinator が保持する owner を参照するため、
  /// テストからも同じ経路を検証できます。
  static func cameraOperationRejectionError(
    coordinator: CameraVideoCaptureCoordinator,
    stream: MediaStream?
  ) -> Error? {
    guard coordinator.isAvailable else {
      return SoraError.cameraError(
        reason: "camera capture is quarantined after a cleanup failure")
    }
    guard !VideoSourceCoordinator.hasScreenReservation(for: stream) else {
      return SoraError.cameraError(reason: "screen capture is active on the camera stream")
    }
    return nil
  }

  /// カメラを起動します。
  ///
  /// 起動に成功した場合、接続時の目標解像度はクリアされ、`flip()` は現在のフォーマットの
  /// 実寸を基準に解像度を選択します。直近の `CameraSettings.width` / `height` / `fitMode`
  /// は維持され、起動後のフレーム変換に使われます。この設定は Sora の接続設定
  /// `CameraSettings` で指定するもので、`CameraVideoCapturer` を直接利用する場合は指定できません。
  ///
  /// このメソッドを実行すると、 `UIDevice` の
  /// `beginGeneratingDeviceOrientationNotifications()` が実行されます。
  /// `beginGeneratingDeviceOrientationNotifications()` または
  /// `endGeneratingDeviceOrientationNotifications()` を使う際は
  /// 必ず対に実行するように注意してください。
  public func start(
    format: AVCaptureDevice.Format,
    frameRate: Int,
    completionHandler: @escaping ((Error?) -> Void)
  ) {
    let coordinator = CameraVideoCaptureCoordinator.shared
    let completionBox = CameraOperationCompletionBox(completionHandler)
    let formatBox = CameraCaptureFormatBox(format: format)
    coordinator.enqueue {
      if let error = CameraVideoCapturer.cameraOperationRejectionError(
        coordinator: coordinator, stream: self.stream)
      {
        completionBox(error)
        return
      }
      guard CameraVideoCapturer.current == nil else {
        completionBox(SoraError.cameraError(reason: "another camera is already running"))
        return
      }
      // 公開 API は呼び出し側が format を明示するため、接続時の目標解像度は引き継がない。
      _ = await self.startForSDK(
        format: formatBox.format,
        frameRate: frameRate,
        senderStream: nil,
        targetResolution: nil,
        completionBeforeEvent: completionBox)
    }
  }

  /// 共有 coordinator から呼び出す、直列化されていないカメラ開始処理です。
  ///
  /// owner の command として `.startRequested` → `.startCompleted` を適用し、
  /// native start が成功した場合だけ `.formatResolved` で format と frameRate を記録します。
  /// 目標解像度も成功時にだけ記録します。
  /// generation はここで採番し、古い callback は owner が破棄します。
  private func startUncoordinated(
    format: AVCaptureDevice.Format,
    frameRate: Int,
    targetResolution: CameraSettings.Resolution?,
    completionHandler: @escaping ((Error?) -> Void)
  ) {
    guard isRunning == false else {
      completionHandler(SoraError.cameraError(reason: "isRunning should be false"))
      return
    }

    let owner = CameraStateOwner.shared
    let generation = owner.nextGeneration()
    owner.handle(.startRequested(id: id, generation: generation))

    startNative(format: format, frameRate: frameRate) { [self] error in
      // 使用した format / frameRate と目標解像度は start 成功時にだけ記録する。
      // (失敗時に要求値を残すと、失敗した設定値が観測される)
      if error == nil {
        owner.setFormat(format, id: id)
        self.targetResolution = targetResolution
        owner.handle(.formatResolved(id: id, frameRate: frameRate, generation: generation))
      }
      // owner の state を reducer 経由で更新する。
      // (isRunning / current / phase はここで確定する)
      owner.handle(.startCompleted(id: id, generation: generation, success: error == nil))
      completionHandler(error)
      if error == nil {
        CameraVideoCapturer.handlers.onStart?(self)
      }
    }
  }

  /// native のカメラ開始のみを行います (owner の state は更新しません)。
  ///
  /// restart / change / flip のような複合コマンドが、内部の start として使います。
  /// 「動作中でない」ことは、単体の start では `startUncoordinated` が確認し、
  /// 複合コマンドでは内部 stop の完了で動作中から外れていることを前提にします。
  private func startNative(
    format: AVCaptureDevice.Format,
    frameRate: Int,
    completionHandler: @escaping ((Error?) -> Void)
  ) {
    let completionBox = CameraOperationCompletionBox(completionHandler)
    // `AVCaptureDevice.Format` は非 `Sendable` のため、ログに使う文字列表現だけを closure の
    // 外で作って capture する。`device` は closure の内側で参照し続け、メッセージ全体は外で
    // 組み立てない (組み立てると closure の `[self]` が未使用になる)。
    let formatDescription = String(describing: format)
    nativeStorage.nativeCapturer().startCapture(
      with: device,
      format: format,
      fps: frameRate
    ) { [self] (error: Error?) in
      if error == nil {
        Logger.debug(
          type: .cameraVideoCapturer,
          message: "succeeded to start \(device) with \(formatDescription), \(frameRate)fps")
      }
      completionBox(error)
    }
  }

  /// カメラを停止します。
  ///
  /// このメソッドを実行すると、 `UIDevice` の
  /// `endGeneratingDeviceOrientationNotifications()` が実行されます。
  /// `beginGeneratingDeviceOrientationNotifications()` または
  /// `endGeneratingDeviceOrientationNotifications()` を使う際は
  /// 必ず対に実行するように注意してください。
  public func stop(completionHandler: @escaping ((Error?) -> Void)) {
    let coordinator = CameraVideoCaptureCoordinator.shared
    let completionBox = CameraOperationCompletionBox(completionHandler)
    let stopCompletionBox = CameraOperationCompletionBox { [self] error in
      // libwebrtc の stopCapture の完了ハンドラーは成否を受け取らず、AVCaptureSession の
      // 停止にもエラー通知が無い。停止できなかったという結果を知る手段が無いため、
      // 停止完了の通知が届いたことを根拠に、停止できたものとして隔離を解除し予約を解放する。
      coordinator.clearQuarantineAfterSuccessfulStop(capturerID: self.id)
      if let stream {
        VideoSourceCoordinator.releaseCameraReservations(for: stream)
      }
      completionBox(error)
    }
    coordinator.enqueue {
      guard CameraVideoCapturer.current === self else {
        if self.isRunning {
          coordinator.quarantine(capturerID: self.id)
        }
        completionBox(SoraError.cameraError(reason: "capturer is not the current camera"))
        return
      }

      _ = await self.stopForSDK(completionBeforeEvent: stopCompletionBox)
    }
  }

  /// 共有 coordinator から呼び出す、直列化されていないカメラ停止処理です。
  ///
  /// owner の command として `.stopRequested` → `.stopCompleted` を適用します。
  private func stopUncoordinated(completionHandler: @escaping ((Error?) -> Void)) {
    guard isRunning else {
      completionHandler(SoraError.cameraError(reason: "isRunning should be true"))
      return
    }

    let owner = CameraStateOwner.shared
    let generation = owner.nextGeneration()
    owner.handle(.stopRequested(id: id, generation: generation))

    stopNative { [self] in
      // owner の state を reducer 経由で更新する。
      // (native の停止は成否を返さないため、`.stopCompleted` は success を持たず、
      // 停止完了の通知を停止成功として扱う)
      owner.handle(.stopCompleted(id: id, generation: generation))
      completionHandler(nil)
      // 停止後は process-wide の変換用 pool を破棄する。static な front / back capturer は
      // deinit されないため、capturer の解放時だけでなく停止時にも破棄する。
      CameraVideoFit.releasePixelBufferPools()
      CameraVideoCapturer.handlers.onStop?(self)
    }
  }

  /// native のカメラ停止のみを行います (owner の state は更新しません)。
  ///
  /// restart / change / flip のような複合コマンドが、内部の stop として使います。
  private func stopNative(completionHandler: @escaping (() -> Void)) {
    let completionBox = CameraStopCompletionBox(completionHandler)
    nativeStorage.nativeCapturer().stopCapture { [self] in
      Logger.debug(
        type: .cameraVideoCapturer,
        message: "succeeded to stop \(String(describing: device))")
      completionBox()
    }
  }

  /// 停止前と同じ設定でカメラを再起動します。
  ///
  /// 直近の `CameraSettings.width` / `height` / `fitMode` は変更しません。
  public func restart(completionHandler: @escaping ((Error?) -> Void)) {
    let coordinator = CameraVideoCaptureCoordinator.shared
    let completionBox = CameraOperationCompletionBox(completionHandler)
    coordinator.enqueue {
      if let error = CameraVideoCapturer.cameraOperationRejectionError(
        coordinator: coordinator, stream: self.stream)
      {
        completionBox(error)
        return
      }
      let current = CameraVideoCapturer.current
      guard current == nil || current === self else {
        completionBox(SoraError.cameraError(reason: "another camera is already running"))
        return
      }
      guard !self.isRunning || current === self else {
        coordinator.quarantine(capturerID: self.id)
        completionBox(SoraError.cameraError(reason: "capturer is not the current camera"))
        return
      }
      _ = await self.restartForSDK(
        senderStream: nil,
        completionBeforeEvent: completionBox)
    }
  }

  /// 共有 coordinator から呼び出す、直列化されていないカメラ再開処理です。
  private func restartUncoordinated(completionHandler: @escaping ((Error?) -> Void)) {
    guard let format else {
      completionHandler(SoraError.cameraError(reason: "failed to access format"))
      return
    }

    guard let frameRate else {
      completionHandler(SoraError.cameraError(reason: "failed to access frame rate"))
      return
    }

    let owner = CameraStateOwner.shared
    let generation = owner.nextGeneration()
    // 内部 stop の要否はイベント適用より先に確定する。
    // (.restartRequested は実行中の状態を変えないが、将来の変更に依存しない)
    let wasRunning = isRunning
    owner.handle(.restartRequested(id: id, generation: generation))

    // 内部 stop は .stopCompleted として owner へ反映し、 start の完了だけを
    // 複合コマンドの完了として返す。
    let finish: (Error?) -> Void = { [self] error in
      // 使用した format と frameRate は start 成功時にだけ記録する。
      if error == nil {
        owner.setFormat(format, id: id)
        owner.handle(.formatResolved(id: id, frameRate: frameRate, generation: generation))
        Logger.debug(type: .cameraVideoCapturer, message: "succeeded to restart")
      }
      owner.handle(.restartCompleted(id: id, generation: generation, success: error == nil))
      completionHandler(error)
      // 利用者 handler は owner の critical section の外で呼ぶ。
      // start に成功した場合のみ onStart を呼ぶ。
      if error == nil {
        CameraVideoCapturer.handlers.onStart?(self)
      }
    }

    if wasRunning {
      stopNative { [self] in
        // 内部 stop の完了により current / isRunning が解除される。
        owner.handle(.stopCompleted(id: id, generation: generation))
        // native start を要求した後に onStop を呼ぶ。
        // (単体の stop の完了通知と同じ位置で呼ぶ)
        startNative(format: format, frameRate: frameRate) { error in
          finish(error)
        }
        CameraVideoCapturer.handlers.onStop?(self)
      }
    } else {
      startNative(format: format, frameRate: frameRate) { error in
        finish(error)
      }
    }
  }

  /// カメラを停止後、指定されたパラメーターで起動します。
  ///
  /// 解像度を変更しても、`flip()` が使う接続時の目標解像度は変化しません。
  /// 直近の `CameraSettings.width` / `height` / `fitMode` も変更しません。
  public func change(
    format: AVCaptureDevice.Format? = nil, frameRate: Int? = nil,
    completionHandler: @escaping ((Error?) -> Void)
  ) {
    let coordinator = CameraVideoCaptureCoordinator.shared
    let completionBox = CameraOperationCompletionBox(completionHandler)
    let formatBox = format.map(CameraCaptureFormatBox.init)
    coordinator.enqueue {
      if let error = CameraVideoCapturer.cameraOperationRejectionError(
        coordinator: coordinator, stream: self.stream)
      {
        completionBox(error)
        return
      }
      guard CameraVideoCapturer.current === self else {
        completionBox(SoraError.cameraError(reason: "capturer is not the current camera"))
        return
      }
      _ = await self.changeForSDK(
        format: formatBox?.format,
        frameRate: frameRate,
        completionBeforeEvent: completionBox)
    }
  }

  /// 共有 coordinator から呼び出す、直列化されていないカメラ設定変更処理です。
  private func changeUncoordinated(
    format: AVCaptureDevice.Format? = nil,
    frameRate: Int? = nil,
    completionHandler: @escaping ((Error?) -> Void)
  ) {
    guard isRunning else {
      completionHandler(SoraError.cameraError(reason: "isRunning should be true"))
      return
    }

    guard let format = (format ?? self.format) else {
      completionHandler(SoraError.cameraError(reason: "failed to access format"))
      return
    }

    guard let frameRate = (frameRate ?? self.frameRate) else {
      completionHandler(SoraError.cameraError(reason: "failed to access frame rate"))
      return
    }

    let owner = CameraStateOwner.shared
    let generation = owner.nextGeneration()
    owner.handle(.changeRequested(id: id, generation: generation))

    let finish: (Error?) -> Void = { [self] error in
      // 使用した format と frameRate は start 成功時にだけ記録する。
      if error == nil {
        owner.setFormat(format, id: id)
        owner.handle(.formatResolved(id: id, frameRate: frameRate, generation: generation))
        Logger.debug(type: .cameraVideoCapturer, message: "succeeded to change")
      }
      owner.handle(.changeCompleted(id: id, generation: generation, success: error == nil))
      completionHandler(error)
      // 利用者 handler は owner の critical section の外で呼ぶ。
      // start に成功した場合のみ onStart を呼ぶ。
      if error == nil {
        CameraVideoCapturer.handlers.onStart?(self)
      }
    }

    stopNative { [self] in
      // 内部 stop の完了により current / isRunning が解除される。
      owner.handle(.stopCompleted(id: id, generation: generation))
      // native start を要求した後に onStop を呼ぶ。
      // (単体の stop の完了通知と同じ位置で呼ぶ)
      startNative(format: format, frameRate: frameRate) { error in
        finish(error)
      }
      CameraVideoCapturer.handlers.onStop?(self)
    }
  }

}

extension CameraVideoCapturer {
  /// SDK のカメラキュー上で起動し、完了時のエラーを返します。
  ///
  /// `targetResolution` は start 成功時にだけ記録し、失敗時は変更しません。
  /// `videoFit` は開始より前に適用します。`RTCCameraVideoCapturer` は start の完了前から
  /// frame callback を発生させることがあるため、start 成功後に設定すると開始直後の
  /// フレームが変換されません。接続側の経路は毎回 `.set` を渡し、公開 API は `.keep` を
  /// 使って直近の設定を維持します。
  ///
  /// このメソッドは `CameraVideoCaptureCoordinator` の直列化区間で呼びます。失敗時の
  /// 変換設定の rollback は、その直列化を前提にしています。
  func startForSDK(
    format: AVCaptureDevice.Format,
    frameRate: Int,
    senderStream: SenderStreamBox?,
    targetResolution: CameraSettings.Resolution?,
    videoFit: CameraVideoFitSettingsUpdate = .keep,
    completionBeforeEvent: CameraOperationCompletionBox? = nil
  ) async -> Error? {
    await withCheckedContinuation { continuation in
      CameraQueueExecutor.async {
        // start の完了前からフレームが届く場合があるため、変換設定と送信先を先に設定する。
        let originalVideoFit = self.videoFitSettings
        let appliedVideoFit = videoFit.applied(to: originalVideoFit)
        self.applyVideoFitSettings(videoFit)
        let originalStream = self.stream
        if let senderStream {
          self.stream = senderStream.stream
        }
        self.startUncoordinated(
          format: format,
          frameRate: frameRate,
          targetResolution: targetResolution
        ) { error in
          if error != nil {
            // command が最後に書いた値が残っている場合だけ rollback する。
            CameraStateOwner.shared.compareAndSetVideoFitSettings(
              appliedVideoFit, to: originalVideoFit, id: self.id)
            if let senderStream {
              CameraStateOwner.shared.compareAndSetStream(
                senderStream.stream, to: originalStream, id: self.id)
            }
          }
          completionBeforeEvent?(error)
          continuation.resume(returning: error)
        }
      }
    }
  }

  /// SDK のカメラキュー上で停止し、完了時のエラーを返します。
  func stopForSDK(
    completionBeforeEvent: CameraOperationCompletionBox? = nil
  ) async -> Error? {
    await withCheckedContinuation { continuation in
      CameraQueueExecutor.async {
        self.stopUncoordinated { error in
          completionBeforeEvent?(error)
          continuation.resume(returning: error)
        }
      }
    }
  }

  /// SDK のカメラキュー上で再起動し、完了時のエラーを返します。
  ///
  /// `videoFit` は再開より前に適用します。接続側の `VideoHardMuteActor` は毎回 `.set` を
  /// 渡し、公開 API は `.keep` を使って直近の設定を維持します。
  ///
  /// このメソッドは `CameraVideoCaptureCoordinator` の直列化区間で呼びます。失敗時の
  /// 変換設定の rollback は、その直列化を前提にしています。
  func restartForSDK(
    senderStream: SenderStreamBox?,
    videoFit: CameraVideoFitSettingsUpdate = .keep,
    completionBeforeEvent: CameraOperationCompletionBox? = nil
  ) async -> Error? {
    await withCheckedContinuation { continuation in
      CameraQueueExecutor.async {
        // 再開の完了前からフレームが届く場合があるため、変換設定と送信先を先に設定する。
        let originalVideoFit = self.videoFitSettings
        let appliedVideoFit = videoFit.applied(to: originalVideoFit)
        self.applyVideoFitSettings(videoFit)
        let originalStream = self.stream
        if let senderStream {
          self.stream = senderStream.stream
        }
        self.restartUncoordinated { error in
          if error != nil {
            // command が最後に書いた値が残っている場合だけ rollback する。
            CameraStateOwner.shared.compareAndSetVideoFitSettings(
              appliedVideoFit, to: originalVideoFit, id: self.id)
            if let senderStream {
              CameraStateOwner.shared.compareAndSetStream(
                senderStream.stream, to: originalStream, id: self.id)
            }
          }
          completionBeforeEvent?(error)
          continuation.resume(returning: error)
        }
      }
    }
  }

  /// SDK のカメラキュー上で設定を変更し、完了時のエラーを返します。
  func changeForSDK(
    format: AVCaptureDevice.Format?,
    frameRate: Int?,
    completionBeforeEvent: CameraOperationCompletionBox? = nil
  ) async -> Error? {
    await withCheckedContinuation { continuation in
      CameraQueueExecutor.async {
        self.changeUncoordinated(format: format, frameRate: frameRate) { error in
          completionBeforeEvent?(error)
          continuation.resume(returning: error)
        }
      }
    }
  }

  /// SDK のカメラキュー上でカメラを切り替え、完了時のエラーを返します。
  static func flipForSDK(
    _ capturer: CameraVideoCapturer,
    completionBeforeEvent: CameraOperationCompletionBox? = nil
  ) async -> Error? {
    await withCheckedContinuation { continuation in
      CameraVideoCapturer.flipUncoordinated(capturer) { error in
        completionBeforeEvent?(error)
        continuation.resume(returning: error)
      }
    }
  }
}

/// `CameraVideoCapturer` の設定を表すオブジェクトです。
public struct CameraSettings: CustomStringConvertible, Sendable {
  /// デフォルトの設定。
  public static var `default`: CameraSettings { CameraSettings() }

  /// `CameraVideoCapturer` で使用する映像解像度を表す enum です。
  public enum Resolution: Sendable {
    /// QVGA, 320x240
    case qvga240p

    /// VGA, 640x480
    case vga480p

    /// qHD540p, 960x540
    case qhd540p

    /// HD 720p, 1280x720
    case hd720p

    /// HD 1080p, 1920x1080
    case hd1080p

    /// UHD 2160p, 3840x2160
    case uhd2160p

    /// UHD 3024p, 4032x3024
    case uhd3024p

    /// 横方向のピクセル数を返します。
    public var width: Int32 {
      switch self {
      case .qvga240p: return 320
      case .vga480p: return 640
      case .qhd540p: return 960
      case .hd720p: return 1280
      case .hd1080p: return 1920
      case .uhd2160p: return 3840
      case .uhd3024p: return 4032
      }
    }

    /// 縦方向のピクセル数を返します。
    public var height: Int32 {
      switch self {
      case .qvga240p: return 240
      case .vga480p: return 480
      case .qhd540p: return 540
      case .hd720p: return 720
      case .hd1080p: return 1080
      case .uhd2160p: return 2160
      case .uhd3024p: return 3024
      }
    }
  }

  /// 送信するカメラ映像を出力サイズへ収める方法です。
  ///
  /// CSS の object-fit の `contain` / `cover` に相当します。
  public enum FitMode: Sendable, Equatable {
    /// 映像全体が出力サイズに収まるように拡大縮小し、余った領域を黒で埋めます。
    ///
    /// カメラの取得フォーマットと出力サイズの縦横比が一致しない場合、映像の上下または
    /// 左右に黒い余白が入ります。
    case contain

    /// 出力サイズいっぱいになるように拡大縮小し、はみ出した部分を切り取ります。
    ///
    /// カメラの取得フォーマットと出力サイズの縦横比が一致しない場合、映像の上下または
    /// 左右が中央基準で切り取られます。
    case cover
  }

  /// 希望する映像解像度。
  ///
  /// 可能な限りここで指定された値が尊重されますが、
  /// 例えばデバイス側が対応していない値が指定された場合などは、
  /// ここで指定された値と異なる値が実際には使用されることがあります。
  public var resolution: Resolution

  /// 希望する映像フレームレート(Frames Per Second)。
  ///
  /// 可能な限りここで指定された値が尊重されますが、
  /// 例えばデバイス側が対応していない値が指定された場合などは、
  /// ここで指定された値と異なる値が実際には使用されることがあります。
  public var frameRate: Int

  /// カメラの位置
  ///
  /// `deviceID` が指定された場合は使われません。
  public var position: AVCaptureDevice.Position

  /// 使用するカメラの `AVCaptureDevice.uniqueID`
  ///
  /// 指定した場合は `position` より優先されます。外部カメラは `AVCaptureDevice.position` が
  /// `.unspecified` になるため、 `CameraVideoCapturer.devices` から取得した `uniqueID` を
  /// ここに指定してください。 iPadOS 17.0 以降 (USB-C 搭載 iPad) で利用できる USB 接続の
  /// 外部カメラを対象とします。既定値は `nil` です。
  ///
  /// 指定した `deviceID` のカメラが見つからない場合は、 `position` にフォールバックせず
  /// カメラを起動しません。接続経路ではエラーログだけを出力し、ハードミュート解除の経路では
  /// `SoraError.cameraError` を返します。
  ///
  /// 内蔵カメラの `uniqueID` を指定した場合は、 `CameraVideoCapturer.front` / `.back` が返す
  /// instance とは別の instance が生成されます。起動中の instance は
  /// `CameraVideoCapturer.current` で参照してください。
  public var deviceID: String?

  /// カメラ起動の有無
  public var isEnabled: Bool

  /// 送信するカメラ映像の出力サイズの幅 (ピクセル)
  ///
  /// `height` と両方に 2 以上の偶数を指定した場合だけ有効です。片方だけの指定、1 以下、
  /// 奇数は未指定として扱い、変換しません。`RTCVideoSource` はフレームの寸法を 2 の倍数に
  /// 丸めるため、奇数や 1 は有効になりません。出力サイズは、カメラ映像を最終的に表示する向きで指定します。
  /// カメラの取得フォーマットの選択 (`resolution`) には影響しません。変換する場合は
  /// フレームごとに出力サイズのバッファを確保する (プールから取得する) ため、変換しない
  /// 場合より CPU とメモリを使います。ここで指定したサイズは SDK が変換した直後のサイズであり、最終的な
  /// エンコード解像度は送信設定 (`scaleResolutionDownTo` など) でさらに小さくなることが
  /// あります。既定値は `nil` です。
  public var width: Int32?

  /// 送信するカメラ映像の出力サイズの高さ (ピクセル)
  ///
  /// `width` と両方に 2 以上の偶数を指定した場合だけ有効です。片方だけの指定、1 以下、
  /// 奇数は未指定として扱い、変換しません。詳細は `width` を参照してください。
  /// 既定値は `nil` です。
  public var height: Int32?

  /// 送信するカメラ映像を出力サイズへ収める方法
  ///
  /// `width` / `height` が有効でない場合は使われません。`contain` / `cover` とも、変換した
  /// フレームは出力サイズの新しいバッファへ実体化してから送信します。既定値は `.cover` です。
  public var fitMode: FitMode

  /// 文字列表現を返します。
  public var description: String {
    "\(resolution), \(frameRate)fps"
  }

  /// 初期化します。
  ///
  /// - parameter resolution: 解像度
  /// - parameter frameRate: フレームレート
  /// - parameter position: 配信開始時のカメラの位置
  /// - parameter isEnabled: カメラの起動の有無
  /// - parameter deviceID: 使用するカメラの `AVCaptureDevice.uniqueID`。
  ///   指定した場合は `position` より優先されます。外部カメラは `position` で特定できないため、
  ///   `CameraVideoCapturer.devices` から取得した `uniqueID` を指定してください。
  /// - parameter width: 送信するカメラ映像の出力サイズの幅。`height` と両方に 2 以上の
  ///   偶数を指定した場合だけ有効です。片方だけの指定、1 以下、奇数は未指定として扱います。
  ///   カメラ映像を最終的に表示する向きのサイズです。
  /// - parameter height: 送信するカメラ映像の出力サイズの高さ。`width` と両方に 2 以上の
  ///   偶数を指定した場合だけ有効です。片方だけの指定、1 以下、奇数は未指定として扱います。
  /// - parameter fitMode: 送信するカメラ映像を出力サイズへ収める方法。`width` / `height` が
  ///   有効でない場合は使われません。
  ///
  /// 既存の呼び出しとのソース互換を保つため、新しい引数は既存の引数の後に追加しています。
  public init(
    resolution: Resolution = .hd720p, frameRate: Int = 30,
    position: AVCaptureDevice.Position = .front, isEnabled: Bool = true,
    deviceID: String? = nil,
    width: Int32? = nil, height: Int32? = nil, fitMode: FitMode = .cover
  ) {
    self.resolution = resolution
    self.frameRate = frameRate
    self.position = position
    self.isEnabled = isEnabled
    self.deviceID = deviceID
    self.width = width
    self.height = height
    self.fitMode = fitMode
  }

  /// 変換に使う設定を返します。出力サイズが有効でない場合は `nil` です。
  internal var videoFitSettings: CameraVideoFitSettings? {
    CameraVideoFitSettings.resolve(width: width, height: height, fitMode: fitMode)
  }
}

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
/// 変換結果は出力サイズの新しい pixel buffer へ実体化してから `RTCVideoFrame` に載せます。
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

  /// バッファ座標系の幅と高さです。
  struct Size: Equatable, Sendable {
    /// 幅
    let width: Int32

    /// 高さ
    let height: Int32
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

// MARK: - フレームの変換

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
  /// adapted view をそのまま返さず、出力サイズの新しい pixel buffer へ実体化します。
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
  /// カメラの解放時に呼び出し、プールが保持する pixel buffer を長時間残さないようにします。
  static func releasePixelBufferPools() {
    CameraVideoPixelBuffer.releasePools()
  }
}

// MARK: - cover / contain の出力バッファ

/// cover / contain の出力バッファを作り、変換結果を実体化する CoreVideo の実装です。
///
/// 出力バッファは `CVPixelBufferPool` から都度取得します。`MediaStream.send(videoFrame:)` は
/// 非同期で配送し、`StreamFrameOwner` が最大 4 フレームを滞留させることがあるため、
/// 単一のバッファを使い回すと配送待ちやエンコード中の前フレームの画素データを上書きします。
private enum CameraVideoPixelBuffer {
  /// 出力バッファの最小数。StreamFrameOwner の滞留上限 4、変換中の 1、余裕 1。
  private static let outputBufferMinimumCount = 6

  /// フィットバッファの最小数。出力 1 と拡大縮小中の 1。
  private static let fitBufferMinimumCount = 2

  /// cover / contain で変換できるピクセルフォーマットかを返します。
  ///
  /// 420v / 420f / BGRA / 32ARGB を対象にします。
  static func supports(_ pixelFormat: OSType) -> Bool {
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
    // frame の buffer が crop 情報を持っていても、入力全体を対象にするため包み直す。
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

/// `CVPixelBufferPool` をサイズとピクセルフォーマットごとに保持します。
///
/// cover / contain の出力バッファと、拡大縮小の書き込み先をプールから取得し、
/// 参照がなくなったバッファを再利用します。同じサイズ・フォーマット・最小バッファ数の
/// プールを全フレームで共有します。
///
/// プールはカメラの解放時に `CameraStateOwner.release` から破棄され、変換済みの
/// pixel buffer を長時間保持しません。`@unchecked Sendable` としているのは、可変状態が
/// `pools` だけで、その読み書きをすべて `lock` で排他しているためです。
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
  /// プールの生成に失敗した場合は `nil` を返します。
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

// MARK: -

/// カメラのフレームを `MediaStream` の ingress へ渡す delegate です。
///
/// `capturer(_:didCapture:)` は libwebrtc の capture session queue 上で呼ばれる前提とします
/// (upstream の実装を確認できないため、現行の挙動を前提とします)。
/// `CameraVideoCapturerHandlers.onCapture` を実行した後、加工後の frame を
/// `MediaStream.send(videoFrame:)` の ingress へ渡します。ingress 以降の `VideoFilter` の実行と
/// `RTCVideoSource` への配送は frame ごとの直列 executor 上で行われます。
private class CameraVideoCapturerDelegate: NSObject, RTCVideoCapturerDelegate {
  weak var cameraVideoCapturer: CameraVideoCapturer?

  func capturer(_ capturer: RTCVideoCapturer, didCapture nativeFrame: RTCVideoFrame) {
    guard let cameraVideoCapturer else {
      Logger.debug(type: .cameraVideoCapturer, message: "cameraVideoCapturer is nil")
      return
    }
    // 出力サイズが指定されている場合は、回転を考慮して変換してから onCapture へ渡す。
    // 変換できない場合はフレームを破棄せず、そのまま渡す。
    let convertedFrame = CameraVideoFit.convert(
      nativeFrame,
      settings: cameraVideoCapturer.videoFitSettings)
    let frame = VideoFrame.native(capturer: capturer, frame: convertedFrame)
    if let editedFrame = CameraVideoCapturer.handlers.onCapture?(cameraVideoCapturer, frame) {
      cameraVideoCapturer.stream?.send(videoFrame: editedFrame)
    } else {
      cameraVideoCapturer.stream?.send(videoFrame: frame)
    }
  }
}

// MARK: -

private let resolutionTable: PairTable<String, CameraSettings.Resolution> =
  PairTable(
    name: "CameraVideoCapturer.Settings.Resolution",
    pairs: [
      ("qvga240p", .qvga240p),
      ("vga480p", .vga480p),
      ("hd720p", .hd720p),
      ("hd1080p", .hd1080p),
    ])

/// :nodoc:
extension CameraSettings.Resolution: Codable {
  public init(from decoder: Decoder) throws {
    self = try resolutionTable.decode(from: decoder)
  }

  public func encode(to encoder: Encoder) throws {
    try resolutionTable.encode(self, to: encoder)
  }
}

/// CameraVideoCapturer のイベントハンドラです。
///
/// イベントハンドラのプロパティの get / set は、プロパティごとの `HandlerStorage` が持つ `NSLock` で
/// 排他します。
/// 利用する任意の executor からの設定と、配送する executor (`onCapture` は camera の capture
/// session queue の frame callback、`onStart` / `onStop` は start / stop / restart / change / flip の
/// 完了通知) からの読み取りが並行してもデータ競合しません。配送側は lock を解放してから取得済みの
/// closure を呼びます (`HandlerStorage` の doc 参照)。
///
/// `CameraVideoCapturer.handlers` は型全体で共有する storage が、差し替えない限り同じ instance を
/// 返すため、`CameraVideoCapturer.handlers.onCapture = ...` のような in-place 変更もその instance の
/// `HandlerStorage` が排他します (`CameraHandlersStorage` が排他するのは参照の get / set だけです)。
///
/// 呼び出し元のスレッドは保証されない。UI 更新や共有状態の変更は main queue / main actor へ
/// 束ねること。
///
/// 配送のたびにプロパティを読むため、接続の途中で設定を変更しても次の配送から反映される
/// (プロパティごとの storage が排他するのは読み書きだけであり、配送側は lock を解放してから
/// 取得済みの closure を呼ぶ)。
///
/// Swift 6 言語モードで `@MainActor` の文脈からハンドラーを設定する場合は、クロージャに
/// `@Sendable` を付けるか `nonisolated` な関数へ処理を分離して隔離を外す。`CameraVideoCapturer` は
/// `Sendable` のためそのまま main actor へ渡せる。`VideoFrame` は `Sendable` ではなく、`onCapture`
/// は返した frame の所有権を SDK へ移すため、frame を `Task` へ運ばずに返却前に処理を終えること
/// (`nonisolated(unsafe) let` で frame を main actor へ運ぶと、返却の後に frame を参照・変更する
/// 経路が生まれる)。
///
/// カメラのイベントは新しい購読 API (`Sora.subscribeEvents(bufferingPolicy:)` /
/// `MediaChannel.subscribeEvents(bufferingPolicy:)`) の対象外であり、従来どおりこの handler で
/// 受け取る。
public class CameraVideoCapturerHandlers {
  /// 生成された映像フレームを受け取ります。
  /// 返した映像フレームがストリームに渡されます。
  ///
  /// `CameraSettings.width` / `height` / `fitMode` が有効な場合は、変換できたフレームが
  /// 渡されます。変換できないフレーム (未対応のピクセルフォーマットなど) は元のフレームが
  /// 渡されます。返したフレームには変換を再適用せず、そのフレームをそのまま送信します。
  ///
  /// このクロージャーは libwebrtc の capture session queue 上で、`MediaStream.send(videoFrame:)` の
  /// ingress より前に呼ばれます。ingress 以降の処理 (`VideoFilter` の実行と `RTCVideoSource` への
  /// 配送) は frame ごとの直列 executor 上で行われます。
  ///
  /// 返した frame の所有権は SDK へ移ります。`MediaStream.send(videoFrame:)` は配送の完了を
  /// 待たないため、返した後にその frame と保持する画素データを参照・変更しないでください。
  public var onCapture: ((CameraVideoCapturer, VideoFrame) -> VideoFrame)? {
    get { onCaptureStorage.current }
    set { onCaptureStorage.current = newValue }
  }

  /// CameraVideoCapturer.start(format:frameRate:completionHandler) の completionHandler の後に実行されます。
  /// また CameraVideoCapturer.restart(completionHandler) /
  /// CameraVideoCapturer.change(format:frameRate:completionHandler) /
  /// CameraVideoCapturer.flip(_:completionHandler) でも、内部の start が成功した場合に呼び出されます。
  /// 内部の start は非同期に開始され、その完了通知は stop の完了通知より後に届くため、
  /// restart / change / flip では onStop の後に onStart が呼ばれます。
  public var onStart: ((CameraVideoCapturer) -> Void)? {
    get { onStartStorage.current }
    set { onStartStorage.current = newValue }
  }

  /// CameraVideoCapturer.stop(completionHandler) 内で completionHandler の後に実行されます。
  /// また CameraVideoCapturer.restart(completionHandler) /
  /// CameraVideoCapturer.change(format:frameRate:completionHandler) /
  /// CameraVideoCapturer.flip(_:completionHandler) でも、内部の stop が完了した場合に呼び出されます。
  /// 注意点については、 onStart のコメントを参照してください。
  public var onStop: ((CameraVideoCapturer) -> Void)? {
    get { onStopStorage.current }
    set { onStopStorage.current = newValue }
  }

  /// CameraVideoCapturer のイベントハンドラを初期化します。
  public init() {}

  // MARK: - closure を保持する lock 付き storage

  /// 各イベントハンドラのプロパティを `NSLock` で排他して保持する storage です。
  private let onCaptureStorage = HandlerStorage<((CameraVideoCapturer, VideoFrame) -> VideoFrame)?>(
    nil)
  private let onStartStorage = HandlerStorage<((CameraVideoCapturer) -> Void)?>(nil)
  private let onStopStorage = HandlerStorage<((CameraVideoCapturer) -> Void)?>(nil)
}
