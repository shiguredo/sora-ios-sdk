import CoreMedia
import Foundation
import QuartzCore
import ReplayKit

/// 画面キャプチャの設定です。
public struct ScreenCaptureSettings {
  /// 送信する映像フレームレートの目標値です。
  /// 固定レートではなく上限値となります。また高負荷時はレートを下回る可能性があります。
  /// 1 以上を指定します。入力フレームが高頻度な場合は古いフレームを間引きます。
  /// 指定できる最大値は 120 です。これより大きな値は 120 に丸められます。
  /// 既定値は `15` です。
  ///
  /// フレーム送信間隔は PTS に依存して変動します。
  ///
  /// 間引きの判定は SDK 内部の送信キュー上で行います。間引かれなかった frame が SDK 内部の
  /// 滞留上限で破棄された場合も、送信記録は内部の受理直前に行われるため、間引きの基準としては
  /// 残ります。
  public var targetFPS: Int

  /// 映像フレーム送信前に `CMSampleBuffer` を加工するためのクロージャーです。
  /// `nil` を返すと該当フレームを破棄します。
  ///
  /// このクロージャーは SDK 内部の送信キュー (`sendVideoFrameQueue`) 上で呼ばれます。
  /// `targetFPS` による間引きで破棄されるフレームと、送信処理中のために破棄されるフレーム、
  /// キャプチャ停止中と切断中のフレームでは呼ばれません。送信キューへ投入された後でも、
  /// capture ID の照合 (停止・再開始の競合) と `VideoFrame` への変換に失敗した場合は
  /// 破棄されるため、呼ばれたフレームが必ず送信されるわけではありません。
  ///
  /// 引数の `CMSampleBuffer` と戻り値の `CMSampleBuffer` の所有権は SDK に委ねられます。
  /// 戻り値の buffer が保持する pixel buffer は SDK が送信のために retain するため、
  /// 利用側で解放や再利用の同期を行う必要はありません。戻り値を返した後にその buffer を
  /// 書き換えないでください (送信中のフレームが変更されると映像が壊れます)。
  ///
  /// `MediaStream.send(videoFrame:)` の ingress はこのクロージャーの後に実行されます。
  /// 以降の処理 (`VideoFilter` の実行と `RTCVideoSource` への配送) は frame ごとの直列
  /// executor 上で行われます。
  public var videoSampleBufferTransformer: ((CMSampleBuffer) -> CMSampleBuffer?)?

  /// 画面キャプチャ実行中に発生したエラー通知コールバックです。
  /// 通知専用のため、このコールバック呼び出しではキャプチャ停止を行いません。
  /// 停止が必要な場合は利用側で `MediaChannel.stopScreenCapture()` を呼び出してください。
  public var onRuntimeError: ((Error) -> Void)?

  /// 初期化します。
  ///
  /// - Parameters:
  ///   - targetFPS: 送信する映像フレームレートの目標値
  ///   - videoSampleBufferTransformer: 映像フレーム送信前の加工処理
  ///   - onRuntimeError: 画面キャプチャ実行中エラーの通知コールバック
  ///     - 通知専用のため、このコールバック呼び出しではキャプチャ停止を行いません
  ///     - 停止が必要な場合は利用側で `MediaChannel.stopScreenCapture()` を呼び出してください
  public init(
    targetFPS: Int = 15,
    videoSampleBufferTransformer: ((CMSampleBuffer) -> CMSampleBuffer?)? = nil,
    onRuntimeError: ((Error) -> Void)? = nil
  ) {
    self.targetFPS = min(max(1, targetFPS), 120)
    self.videoSampleBufferTransformer = videoSampleBufferTransformer
    self.onRuntimeError = onRuntimeError
  }
}

/// process-wide の ReplayKit recorder に対する操作順と所有者を管理します。
///
/// `RPScreenRecorder.shared()` は接続間で共有されるため、controller ごとのキューでは
/// 別接続の start / stop が競合します。すべての操作を 1 本のキューへ集約し、
/// 通常の停止経路では owner ID が一致する controller だけが recorder を停止できるようにします。
///
/// 停止に失敗した recorder は隔離し、停止を確認するまで別接続の取得を拒否します。隔離の
/// 解除は次の 2 経路だけです。
///
/// - owner を保持している間は、owner が一致する controller の
///   `finishStop(ownerID:recorderStopped:)` が停止に成功したときだけ解除します。
/// - owner の controller が解放されると、その controller は停止を再試行できません。このため
///   controller は解放時に `abandon(ownerID:)` で owner を手放します。停止を確認せずに手放す
///   場合は、録画が残っていても別接続に再利用させないよう隔離を立てて後続の接続へ引き継ぎます。
///   owner を失った隔離は `hasOrphanedQuarantine` で検出でき、後続の接続が停止を確認したうえで
///   `finishOrphanedQuarantine(recorderStopped:)` で解除します。停止の再試行はこの operation
///   queue の上で行うため、複数の接続が同時に試みることはありません。
///
/// `@unchecked Sendable` の根拠は次のとおりです。不変条件を破る公開経路はありません。
///
/// - `operationQueue` / `shared` / `lock` は不変値です。
/// - `ownerID` / `quarantined` は `lock` で保護し、読み書きはすべて `lock` の区間内で行います。
/// - `shared` は process-wide の単一 instance で、生成後の差し替えは行いません。
final class ScreenCaptureRecorderCoordinator: @unchecked Sendable {
  static let shared = ScreenCaptureRecorderCoordinator()

  private let operationQueue = SerializedAsyncOperationQueue()
  private let lock = NSLock()
  private var ownerID: UUID?
  private var quarantined = false

  /// 直前の ReplayKit 操作が完了した後に処理を実行します。
  @discardableResult
  func enqueue(_ operation: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
    operationQueue.enqueue(operation)
  }

  /// recorder が未使用の場合に owner を予約します。
  func acquire(ownerID: UUID) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard self.ownerID == nil, !quarantined else {
      return false
    }
    self.ownerID = ownerID
    return true
  }

  /// 指定した owner が現在の recorder 所有者かを返します。
  func isOwner(_ ownerID: UUID) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return self.ownerID == ownerID
  }

  /// 指定した owner が保持する recorder を解放します。
  ///
  /// recorder の停止が必要ないことを確認した経路 (ホスト所有の録画、録画が残らない開始結果、
  /// 停止対象の記録がない場合) から呼びます。この経路では隔離を解除しないため、停止に失敗した
  /// recorder の owner を放棄する場合は `abandon(ownerID:)` を使います。
  func release(ownerID: UUID) {
    lock.lock()
    if self.ownerID == ownerID {
      self.ownerID = nil
    }
    lock.unlock()
  }

  /// controller の解放時に recorder の所有権を放棄します。
  ///
  /// 停止を確認せずに owner を手放すと、録画が残ったまま別の接続が recorder を取得できてしまいます。
  /// そのため owner を保持したまま放棄する場合は隔離を立て、後続の接続が停止を確認するまで取得を
  /// 拒否します。owner が一致しない場合 (停止に成功した後など) は何もしません。
  func abandon(ownerID: UUID) {
    lock.lock()
    defer { lock.unlock() }
    guard self.ownerID == ownerID else {
      return
    }
    self.ownerID = nil
    quarantined = true
  }

  /// stop 後の recorder 状態を反映します。
  ///
  /// 実際に停止していない場合は owner を保持した隔離状態とし、別接続の取得を拒否します。
  func finishStop(ownerID: UUID, recorderStopped: Bool) {
    lock.lock()
    guard self.ownerID == ownerID else {
      lock.unlock()
      return
    }
    if recorderStopped {
      self.ownerID = nil
      quarantined = false
    } else {
      quarantined = true
    }
    lock.unlock()
  }

  /// owner を失った隔離かどうかを返します。
  ///
  /// `finishStop(ownerID:recorderStopped:)` で隔離を解除できる controller がプロセス内にいない
  /// 状態です。後続の接続が停止を再試行できるよう、この状態だけを回復の対象にします。
  var hasOrphanedQuarantine: Bool {
    lock.lock()
    defer { lock.unlock() }
    return quarantined && ownerID == nil
  }

  /// owner を失った隔離を、停止の確認結果に基づいて解除します。
  ///
  /// `finishStop(ownerID:recorderStopped:)` は owner の一致を要求するため、owner を放棄した
  /// 隔離は解除できません。この API は `quarantined` かつ `ownerID == nil` の場合だけを対象とし、
  /// 停止を確認できた場合だけ隔離を解除します。
  ///
  /// - Parameter recorderStopped: ReplayKit の録画が停止していることを確認できたか。
  /// - Returns: 隔離を解除した場合は `true`。
  func finishOrphanedQuarantine(recorderStopped: Bool) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard quarantined, ownerID == nil else {
      return false
    }
    guard recorderStopped else {
      return false
    }
    quarantined = false
    return true
  }

  /// recorder の隔離状態をテストから確認します。
  var isQuarantined: Bool {
    lock.lock()
    defer { lock.unlock() }
    return quarantined
  }
}

/// 画面キャプチャのコントローラーです。
///
/// `@unchecked Sendable` の根拠は次のとおりです。不変条件を破る公開経路はありません。
///
/// - `recorder` / `recorderOwnerID` / `recorderCoordinator` / `sendVideoFrameQueue` /
///   `sendVideoFrameSemaphore` / `lock` は不変値です。
/// - `mediaChannel` は弱参照で、接続の所有権は `MediaChannel` 側にあります。
/// - `captureState` / `settings` / `senderStream` / `lastSentVideoPresentationTimestamp` /
///   `lastSentVideoMediaTime` / `captureID` / `activeCaptureID` / `recorderCaptureID` /
///   `recorderStopTask` / `mediaChannelConnectionRequired` は `lock` で保護し、
///   読み書きはすべて `withLock` の区間内で行います。
/// - 送信対象の capture ID と sender stream は `activeCaptureAndStream()` が同じ `lock` 区間で
///   取得します (不変条件は同関数の doc を参照)。
/// - ReplayKit callback と recorder の完了 callback は `@Sendable` を付けた非隔離のクロージャとして
///   ReplayKit のキューから呼ばれます。sample buffer の処理はそのキュー上で行い、MainActor 上の処理
///   (`recorder.isRecording` の読み出し) は完了 callback の中の `Task { @MainActor in ... }` で行います。
///   controller の状態の読み書きはすべて `lock` の区間内で行います。
///
/// この controller の解放時には `ScreenCaptureRecorderCoordinator` へ recorder の所有権の放棄を
/// 通知します。停止を確認していない録画は隔離として残し、後続の接続が停止を確認するまで
/// 取得させません。
final class ScreenCaptureController: @unchecked Sendable {
  // キャプチャー状況の列挙型
  private enum CaptureState {
    case stopped
    case starting
    case running
    case stopping
    case cleanupFailed
  }

  /// ReplayKit が渡した `CMSampleBuffer` の所有権を保持する内部ラッパーです。
  ///
  /// `handleSampleBuffer` が受け取った buffer を `CMSampleBufferCreateCopy` で複製し、
  /// 1 回だけ送信キューへ所有権ごと移動するために使用します。
  ///
  /// `@unchecked Sendable` の根拠は次の 2 点だけです。
  ///
  /// - Create ルールで得た `CMSampleBuffer` オブジェクトの所有権が単一の所有者に移り、
  ///   その所有者だけがオブジェクトを読む (コピー元のオブジェクトは参照カウントの増減以外に触らない)。
  ///   参照カウントの増減は Core Foundation が排他する。
  /// - 値を保持する `ScreenCaptureOwnedFrame` は生成側 (ReplayKit callback の executor) から
  ///   消費側 (`sendVideoFrameQueue`) へ所有権ごと移動し、移動後は生成側が値を参照しない。
  ///   さらに `MediaStream.send(videoFrame:retaining:)` が owner queue へ所有権ごと渡し、
  ///   `StreamOwnedFrame.retainedBacking` が配送完了まで保持する。各移動は単一の所有者が行い、
  ///   複数の executor が同じ値を同時に読まない。
  ///
  /// `CMSampleBufferCreateCopy` は image buffer (画素データ) を共有するため、この型が保証するのは
  /// `CMSampleBuffer` オブジェクトの所有権だけであり、画素データの不変性は保証しません。
  struct ScreenCaptureOwnedSampleBuffer: @unchecked Sendable {
    /// 所有権を持つ sample buffer です。
    let sampleBuffer: CMSampleBuffer

    /// 渡された sample buffer の浅いコピーを作ります。
    ///
    /// `CMSampleBufferCreateCopy` が失敗した場合は `nil` を返します。この失敗は通常の入力では
    /// 発生せず、失敗させる入力も特定できないためユニットテストでは再現できません。
    /// 呼び出し元は `nil` の場合に取得済みの permit を返却してフレームを破棄します。
    init?(_ sampleBuffer: CMSampleBuffer) {
      var copiedBuffer: CMSampleBuffer?
      // CMSampleBufferCreateCopy は &copiedBuffer に作成した sample buffer を書き込む。
      // copiedBuffer はこの init のローカル変数で、呼び出し中は ポインタ が有効。成功時だけ
      // 後続で使う。
      let status = unsafe CMSampleBufferCreateCopy(
        allocator: kCFAllocatorDefault,
        sampleBuffer: sampleBuffer,
        sampleBufferOut: &copiedBuffer)
      guard status == noErr, let copiedBuffer else {
        return nil
      }
      self.sampleBuffer = copiedBuffer
    }
  }

  /// 送信キューへ渡す payload です。
  ///
  /// 送信キューがキャプチャする値はこの型だけに限定し、OS が渡した `CMSampleBuffer` や
  /// `CaptureContext` を escaping closure へ持ち込みません。
  ///
  /// `@unchecked Sendable` の根拠は `ScreenCaptureOwnedSampleBuffer` と同じ 2 点です。
  /// この値は生成側から送信キューへ、さらに `StreamOwnedFrame.retainedBacking` として owner queue へ
  /// 2 回移動し、各移動の移譲元は以後この値を参照しません。
  struct ScreenCaptureOwnedFrame: @unchecked Sendable {
    /// この frame を取得した時点の capture ID です。
    /// 停止・再開始の競合で旧 capture のフレームを送信しないために使用します。
    let captureID: UInt64
    /// frame の presentation timestamp です。間引き判定と送信記録に使用します。
    let presentationTimestamp: CMTime
    /// SDK が所有権を持つ sample buffer です。
    let sampleBuffer: ScreenCaptureOwnedSampleBuffer
    /// この frame を取得した時点の世代の transformer です。
    ///
    /// 停止・再開始をまたいだ旧世代の frame には、その frame の世代の transformer を適用します
    /// (enqueue 時の snapshot)。`nil` の場合は元の sample buffer をそのまま送信します。
    let videoSampleBufferTransformer: ((CMSampleBuffer) -> CMSampleBuffer?)?
  }

  /// ReplayKit の完了コールバック時点のエラーと実際の録画状態
  ///
  /// テストから start のイベント列 (成功 / 失敗 / 録画の有無) を入力するため internal とする。
  struct RecorderOperationResult: Sendable {
    let error: Error?
    let isRecording: Bool
  }

  /// ReplayKit の開始 API を呼んだか、呼ぶ前から別用途で録画中だったかを表します。
  ///
  /// テストから start のイベント列を入力するため internal とする。
  enum RecorderStartResult: Sendable {
    case alreadyRecording
    case completed(RecorderOperationResult)
  }

  /// `startRecorderCaptureIfIdle` の結果に対する recorder の所有権の扱いです。
  enum RecorderStartHandling: Equatable {
    /// SDK 所有の録画が残るため、停止できるよう owner を保持します。
    /// `requiresCleanup` は start 失敗後に停止の後始末が必要かを示します。
    case retainOwner(requiresCleanup: Bool)
    /// ホスト所有の録画、または録画が残らないため owner を解放します。
    case releaseOwner
  }

  /// start 結果から recorder の所有権の扱いと、呼び出し元へ返すエラーを決めます。
  struct RecorderStartResolution {
    let handling: RecorderStartHandling
    let error: Error?
  }

  /// start 結果から recorder の所有権の扱いとエラーをまとめて決めます。
  ///
  /// ReplayKit は録画の所有者を照会する API を提供しないため、`.alreadyRecording`
  /// (SDK が startCapture を発行する前から録画中) だけをホスト所有として扱います。
  /// `.completed` は SDK が startCapture を発行した後の結果であり、録画が残っていれば
  /// SDK 所有として owner を保持します。
  ///
  /// 本番では `finishStartCapture` から呼びます。テストのイベント列からも呼びます。
  static func resolveStart(_ result: RecorderStartResult) -> RecorderStartResolution {
    switch result {
    case .alreadyRecording:
      return RecorderStartResolution(
        handling: .releaseOwner,
        error: SoraError.mediaChannelError(
          reason: "screen capture recorder is already used outside this connection"))
    case .completed(let completed):
      let handling: RecorderStartHandling =
        completed.isRecording
        ? .retainOwner(requiresCleanup: completed.error != nil)
        : .releaseOwner
      let error: Error?
      if let recorderError = completed.error {
        error = recorderError
      } else if !completed.isRecording {
        error = SoraError.mediaChannelError(
          reason: "screen capture start succeeded without an active recorder")
      } else {
        error = nil
      }
      return RecorderStartResolution(handling: handling, error: error)
    }
  }

  /// recorder の停止が必要かを返します。
  ///
  /// 停止対象の capture を記録していても、別用途の recorder を停止しないよう owner の一致も
  /// 要求します。本番の停止経路とテストのイベント列から呼びます。
  static func shouldStopRecorder(hasRecorderCapture: Bool, isOwner: Bool) -> Bool {
    hasRecorderCapture && isOwner
  }

  private weak var mediaChannel: MediaChannel?
  // ReplayKit のレコーダーです
  private let recorder = RPScreenRecorder.shared()
  // 共有 recorder に対する、この controller 固有の所有者 ID
  // テストから停止成功・失敗後の所有権を検証するため internal とする。
  let recorderOwnerID = UUID()
  // process-wide の ReplayKit 操作と所有者を管理する coordinator
  private let recorderCoordinator: ScreenCaptureRecorderCoordinator
  // 画面フレームを順序保証して送信するためのキュー
  private let sendVideoFrameQueue = DispatchQueue(
    label: "jp.shiguredo.sora.screenCapture.sendVideoFrameQueue")
  // 画面フレーム送信を常に 1 件だけに限定するためのセマフォ
  // 低遅延維持のため、送信処理中に到着したフレームは待たずに破棄します。
  // さらに targetFPS に基づく間引きも行い、キュー滞留を防ぎます
  private let sendVideoFrameSemaphore = DispatchSemaphore(value: 1)
  private let lock = NSLock()

  private var captureState: CaptureState = .stopped
  private var settings = ScreenCaptureSettings()
  private var senderStream: MediaStream?
  private var lastSentVideoPresentationTimestamp: CMTime?
  private var lastSentVideoMediaTime: TimeInterval?
  // startCapture の非同期完了を世代管理するための ID です。
  // start/stop が前後したときに、古い start 完了コールバックを無効化します。
  private var captureID: UInt64 = 0
  private var activeCaptureID: UInt64?
  // SDK が start を発行して録画が残り、対応する stop が必要な capture ID
  // (start 成功時と、start が失敗しても録画が残った場合)
  private var recorderCaptureID: UInt64?
  // stop の完了待ちを、同時に停止する呼び出しと切断処理で共有する Task
  private var recorderStopTask: Task<Void, Never>?

  init(
    mediaChannel: MediaChannel,
    recorderCoordinator: ScreenCaptureRecorderCoordinator = .shared
  ) {
    self.mediaChannel = mediaChannel
    self.recorderCoordinator = recorderCoordinator
  }

  deinit {
    // 停止を確認していない recorder の所有権を手放すと、録画が残ったままでも後続の接続が
    // recorder を取得できてしまう。停止を確認できるのは停止を実行する経路だけなので、
    // owner は abandon で放棄し、停止の確認を後続の接続へ引き継ぐ。
    recorderCoordinator.abandon(ownerID: recorderOwnerID)
  }

  // 画面キャプチャを開始します
  func startCapture(
    settings: ScreenCaptureSettings,
    senderStream: MediaStream,
    authorization: VideoSourceCoordinator.Reservation,
    videoSourceCoordinator: VideoSourceCoordinator
  ) async throws {
    guard videoSourceCoordinator.isValid(authorization) else {
      throw SoraError.mediaChannelError(reason: "screen capture start was cancelled")
    }
    let captureID = try beginStartCapture(settings: settings, senderStream: senderStream)

    // beginStartCapture と並行して停止または切断された場合は、ReplayKit の操作を始めない。
    if let error = cancelStartIfNeeded(
      captureID: captureID,
      authorization: authorization,
      videoSourceCoordinator: videoSourceCoordinator)
    {
      throw error
    }

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      recorderCoordinator.enqueue { [self] in
        // start のキュー投入前に stop が完了した場合は、ReplayKit の開始自体を行わない。
        if let error = cancelStartIfNeeded(
          captureID: captureID,
          authorization: authorization,
          videoSourceCoordinator: videoSourceCoordinator)
        {
          continuation.resume(throwing: error)
          return
        }

        // 停止の再試行は coordinator の直列 queue 上のこの操作で行い、複数の接続の同時試行を防ぐ。
        // owner を失った隔離は、この接続が停止を確認した場合だけ解除できる。
        if recorderCoordinator.hasOrphanedQuarantine {
          Logger.warn(
            type: .mediaChannel,
            message: "screen capture recorder is quarantined without an owner; retrying stop")
          let result = await stopRecorderCapture()
          if let error = finishQuarantineRecovery(captureID: captureID, result: result) {
            continuation.resume(throwing: error)
            return
          }
        }

        // 隔離の回復で停止を待つ間に停止または切断された場合は、ReplayKit の開始自体を行わない。
        if let error = cancelStartIfNeeded(
          captureID: captureID,
          authorization: authorization,
          videoSourceCoordinator: videoSourceCoordinator)
        {
          continuation.resume(throwing: error)
          return
        }

        // ReplayKit の recorder は process-wide で共有されるため、別 controller が
        // 使用中の場合は OS の start API を呼ばずに決定的に拒否する。
        guard recorderCoordinator.acquire(ownerID: recorderOwnerID) else {
          let error = SoraError.mediaChannelError(
            reason: "screen capture is owned by another connection")
          _ = completeStartCapture(captureID: captureID, error: error)
          continuation.resume(throwing: error)
          return
        }

        let recorderStartResult = await startRecorderCaptureIfIdle()

        // 所有権の判断、coordinator と capture の記録への適用、状態更新を
        // finishStartCapture にまとめる。start が失敗しても SDK が録画を残した場合は
        // owner を保持し、後続の停止経路で停止できるようにする。
        switch finishStartCapture(captureID: captureID, result: recorderStartResult) {
        case .success:
          continuation.resume(returning: ())
        case .failed(let error):
          continuation.resume(throwing: error)
        case .cancelled:
          // stop は同じ operation queue に投入されており、この start 完了後に
          // recorderCaptureID を確認して ReplayKit を停止する。
          continuation.resume(
            throwing: SoraError.mediaChannelError(reason: "screen capture start was cancelled")
          )
        }
      }
    }
  }

  // 画面キャプチャを停止します
  func stopCapture() async {
    guard let task = scheduleStopCapture() else {
      return
    }
    await task.value
  }

  /// `scheduleStopCapture()` で論理停止を確定した後、必要な ReplayKit 停止を実行します。
  private func stopRecorderCaptureAfterBegin() async {
    let hasRecorderCapture = withLock { recorderCaptureID != nil }
    let needsRecorderStop = ScreenCaptureController.shouldStopRecorder(
      hasRecorderCapture: hasRecorderCapture,
      isOwner: recorderCoordinator.isOwner(recorderOwnerID))
    let recorderStopped: Bool
    if needsRecorderStop {
      let recorderResult = await stopRecorderCapture()
      if let error = recorderResult.error {
        Logger.error(
          type: .mediaChannel,
          message: "failed to stop screen capture: \(error.localizedDescription)"
        )
      }
      if recorderResult.isRecording {
        Logger.error(
          type: .mediaChannel,
          message: "screen capture recorder is still running after stop")
      }
      recorderCoordinator.finishStop(
        ownerID: recorderOwnerID,
        recorderStopped: !recorderResult.isRecording)
      recorderStopped = !recorderResult.isRecording
    } else if hasRecorderCapture {
      // start を記録済みなのに所有者でない場合は、別用途の recorder を停止しない。
      // 所有状態が解消するまで再試行できるよう、クリーンアップ失敗として保持する。
      recorderStopped = false
    } else {
      recorderCoordinator.release(ownerID: recorderOwnerID)
      recorderStopped = true
    }
    completeStopCapture(recorderStopped: recorderStopped)
  }

  // ReplayKit の停止結果を反映し、未停止なら同じ controller から再試行できる状態を保持します。
  private func completeStopCapture(recorderStopped: Bool) {
    withLock {
      captureState = recorderStopped ? .stopped : .cleanupFailed
      if recorderStopped {
        recorderCaptureID = nil
      }
      recorderStopTask = nil
    }
  }

  // 切断時に呼び出される stopCapture です。
  // 公開切断 callback より前に ReplayKit の停止を完了するため、呼び出し元へ Task を返します。
  @discardableResult
  func stopCaptureForDisconnect() -> Task<Void, Never>? {
    // MediaChannel の deinit から呼ばれた場合も、ここでフレーム送出を同期的に無効化する。
    scheduleStopCapture()
  }

  // 画面キャプチャが動作中かどうかを返します。
  // starting / running / stopping / cleanupFailed を動作中として扱います。
  func isCaptureActive() -> Bool {
    withLock {
      captureState != .stopped
    }
  }

  /// 停止が必要な recorder start を記録しているかを返します。
  /// テストから停止対象の選択を検証するため internal とする。
  var hasRecorderCaptureForTesting: Bool {
    withLock {
      recorderCaptureID != nil
    }
  }

  /// 停止処理の完了待ちの状態かを返します。
  /// テストから `.stopping` への遷移を検証するため internal とする。
  var isCaptureStoppingForTesting: Bool {
    withLock {
      captureState == .stopping
    }
  }

  /// 停止に失敗して後始末待ちの状態かを返します。
  /// テストから `.cleanupFailed` への遷移を検証するため internal とする。
  var isCaptureCleanupFailedForTesting: Bool {
    withLock {
      captureState == .cleanupFailed
    }
  }

  // MARK: - Private

  // completeStartCapture / finishStartCapture の戻り値として使用する。
  // テストから比較するため internal とする。
  enum StartCaptureResult {
    case success
    case failed(Error)
    case cancelled
  }

  private func withLock<T>(_ block: () throws -> T) rethrows -> T {
    lock.lock()
    defer { lock.unlock() }
    return try block()
  }

  /// 論理停止を同期的に確定し、共有 recorder の停止 Task を返します。
  ///
  /// すでに停止中の場合は同じ Task を返すため、通常停止と切断が競合しても
  /// 公開切断 callback は先行する停止処理の完了を待てます。
  private func scheduleStopCapture() -> Task<Void, Never>? {
    withLock {
      switch captureState {
      case .stopped:
        return nil
      case .stopping:
        return recorderStopTask
      case .starting, .running, .cleanupFailed:
        captureState = .stopping
        senderStream = nil
        lastSentVideoPresentationTimestamp = nil
        lastSentVideoMediaTime = nil
        activeCaptureID = nil

        // operation closure が ReplayKit の停止コールバックまで controller を強参照する。
        // MediaChannel への参照は weak のため循環参照にはならない。
        let task = recorderCoordinator.enqueue { [self] in
          await stopRecorderCaptureAfterBegin()
        }
        recorderStopTask = task
        return task
      }
    }
  }

  /// 遅延した start 操作が、現在も同じ capture の開始要求に対応するかを確認します。
  /// 本番の operation queue とテストの競合イベント列から呼び出します。
  func shouldIssueRecorderStart(captureID: UInt64) -> Bool {
    withLock {
      captureState == .starting && activeCaptureID == captureID
    }
  }

  /// start が停止または切断で取り消されていないかを確認します。
  ///
  /// 取り消されている場合は開始をキャンセルとして完了し、呼び出し元へ返すエラーを作ります。
  /// 本番では recorder の開始前と、隔離の回復で停止を待った後に呼び、待機中に停止または
  /// 切断された開始を実行しません。本番とテストの競合イベント列から呼ぶため internal とします。
  ///
  /// - Returns: 取り消されていない場合は `nil`。
  func cancelStartIfNeeded(
    captureID: UInt64,
    authorization: VideoSourceCoordinator.Reservation,
    videoSourceCoordinator: VideoSourceCoordinator
  ) -> Error? {
    guard shouldIssueRecorderStart(captureID: captureID),
      videoSourceCoordinator.isValid(authorization)
    else {
      let error = SoraError.mediaChannelError(reason: "screen capture start was cancelled")
      _ = completeStartCapture(captureID: captureID, error: error)
      return error
    }
    return nil
  }

  /// SDK が開始責任を持つ recorder start を記録し、後続の stop が OS 停止を必要とすることを示します。
  ///
  /// start が失敗しても SDK 所有の録画が残る場合に、`applyRecorderStartHandling` から
  /// owner を保持する判断のときだけ呼ばれます。
  private func recordRecorderStart(captureID: UInt64) {
    withLock {
      recorderCaptureID = captureID
    }
  }

  /// start の所有権判断を recorder coordinator と capture の記録へ適用します。
  ///
  /// - Returns: start 失敗後に停止の後始末が必要な場合は `true`。
  private func applyRecorderStartHandling(
    _ handling: RecorderStartHandling,
    captureID: UInt64
  ) -> Bool {
    switch handling {
    case .releaseOwner:
      recorderCoordinator.release(ownerID: recorderOwnerID)
      return false
    case .retainOwner(let requiresCleanup):
      recordRecorderStart(captureID: captureID)
      return requiresCleanup
    }
  }

  /// start 結果の所有権判断を適用し、capture の状態更新まで完了します。
  ///
  /// 所有権の判断 (`resolveStart`)、coordinator と capture の記録への適用、状態更新
  /// (`completeStartCapture`) を 1 つのメソッドにまとめ、判断と状態更新の組み合わせが
  /// ずれないようにします。本番では startCapture() の recorder start 完了後にのみ呼びます。
  /// テストから start 結果のイベント列を入力するため internal とします。
  func finishStartCapture(
    captureID: UInt64,
    result: RecorderStartResult
  ) -> StartCaptureResult {
    let resolution = ScreenCaptureController.resolveStart(result)
    let recordingRequiresCleanup = applyRecorderStartHandling(
      resolution.handling,
      captureID: captureID)
    if recordingRequiresCleanup {
      Logger.warn(
        type: .mediaChannel,
        message: "screen capture start failed while the recorder is active")
    }
    return completeStartCapture(
      captureID: captureID,
      error: resolution.error,
      recordingRequiresCleanup: recordingRequiresCleanup)
  }

  /// 別用途の録画が動作していない場合だけ ReplayKit の開始 API を呼びます。
  private func startRecorderCaptureIfIdle() async -> RecorderStartResult {
    await withCheckedContinuation { continuation in
      // この Task の closure は開始要求を出すまでの短命な処理です。外側の closure が self を
      // 暗黙に強参照したまま内側の handler が `[weak self]` を取ると、Swift 6.4 で追加された
      // ImplicitStrongCapture 警告になるため、外側の強参照を `[self]` で明示します。この強参照で
      // controller が保持されるのは開始 API の完了までです。handler 側の `[weak self]` は、
      // process-wide な recorder が録画中の handler を保持する間、controller が意図せず
      // 生存し続けるのを避けるために必要です。
      Task { @MainActor [self] in
        // 設定変更より前に確認し、ホストアプリが所有する録画へ干渉しない。
        guard !self.recorder.isRecording else {
          continuation.resume(returning: .alreadyRecording)
          return
        }

        // 本 API は画面映像のみを送信対象としており、ReplayKit 経路でのマイク / カメラ入力は使用しません。
        self.recorder.isMicrophoneEnabled = false
        self.recorder.isCameraEnabled = false
        // クロージャは `Task { @MainActor in ... }` の中で作るため、`@Sendable` を付けないと MainActor
        // 隔離を継承します。ReplayKit は handler を自身のキューから呼ぶので、そのままでは実行時隔離
        // チェックでプロセスが終了します。`completionHandler:` は ReplayKit 側で `@Sendable` として
        // import されますが、隔離の契約をコード上で揃えるためこちらにも明示します。
        self.recorder.startCapture(
          handler: { @Sendable [weak self] sampleBuffer, sampleBufferType, error in
            self?.handleSampleBuffer(
              sampleBuffer: sampleBuffer,
              sampleBufferType: sampleBufferType,
              error: error
            )
          },
          completionHandler: { @Sendable error in
            Task { @MainActor in
              continuation.resume(
                returning: .completed(
                  RecorderOperationResult(
                    error: error,
                    isRecording: self.recorder.isRecording)))
            }
          })
      }
    }
  }

  /// ReplayKit の画面キャプチャを停止し、完了時のエラーを返します。
  private func stopRecorderCapture() async -> RecorderOperationResult {
    await withCheckedContinuation { continuation in
      Task { @MainActor in
        // この完了クロージャも `@Sendable` を付けないと MainActor 隔離を継承します
        // (startRecorderCaptureIfIdle の handler と同じ理由)。
        self.recorder.stopCapture { @Sendable error in
          Task { @MainActor in
            continuation.resume(
              returning: RecorderOperationResult(
                error: error,
                isRecording: self.recorder.isRecording))
          }
        }
      }
    }
  }

  /// 隔離の解除結果を start の状態へ反映します。
  ///
  /// `hasOrphanedQuarantine` が true のときだけ呼びます。実 ReplayKit を呼ばず、停止を確認
  /// できたかどうかだけから隔離の解除と開始の成否を決めます。開始の取り消しは呼び出し元の
  /// `cancelStartIfNeeded` が判定します。本番の `startCapture` とテストの両方がこの関数を
  /// 呼びます。停止の実行だけが実 ReplayKit に依存するため、自動テストでは停止結果を
  /// イベント列として渡して検証します。
  ///
  /// - Returns: 開始を続けてよい場合は `nil`、開始を失敗させる場合はそのエラー。
  func finishQuarantineRecovery(
    captureID: UInt64,
    result: RecorderOperationResult
  ) -> Error? {
    // 停止 API のエラーは録画が既に止まっている場合にも返るため、隔離の解除は isRecording で
    // 決め、エラーは記録だけ残す。
    if let error = result.error {
      if result.isRecording {
        Logger.error(
          type: .mediaChannel,
          message:
            "failed to stop the quarantined screen capture recorder: \(error.localizedDescription)"
        )
      } else {
        Logger.debug(
          type: .mediaChannel,
          message:
            "the quarantined screen capture recorder stopped with an error: \(error.localizedDescription)"
        )
      }
    }
    if result.isRecording {
      Logger.error(
        type: .mediaChannel,
        message: "quarantined screen capture recorder is still running after stop")
    }
    let quarantineCleared = recorderCoordinator.finishOrphanedQuarantine(
      recorderStopped: !result.isRecording)
    guard quarantineCleared else {
      let error = SoraError.mediaChannelError(
        reason: "failed to stop the screen capture recorder left by a previous connection")
      // 停止を待つ間に停止または切断された場合は、停止失敗ではなく開始の取り消しとして返す。
      if case .cancelled = completeStartCapture(captureID: captureID, error: error) {
        return SoraError.mediaChannelError(reason: "screen capture start was cancelled")
      }
      return error
    }
    return nil
  }

  // startCapture 前に state チェック、更新を行います
  // 本番では startCapture() からのみ呼ばれる。
  // テストからイベント列 (start / stop / restart) を入力するため internal とする。
  // (completeStartCapture() と対で呼ぶ必要がある。単体で呼ぶと state が .starting で止まる)
  func beginStartCapture(settings: ScreenCaptureSettings, senderStream: MediaStream) throws
    -> UInt64
  {
    try withLock {
      switch captureState {
      case .running:
        throw SoraError.mediaChannelError(reason: "screen capture is already running")
      case .starting, .stopping, .cleanupFailed:
        throw SoraError.mediaChannelError(reason: "screen capture operation is in progress")
      case .stopped:
        captureID += 1
        activeCaptureID = captureID
        // start の世代に紐づく設定をここで確定します。
        // 後続世代の start が走った場合は captureID で旧世代コールバックを無効化します。
        self.settings = settings
        self.lastSentVideoPresentationTimestamp = nil
        self.lastSentVideoMediaTime = nil
        self.senderStream = senderStream
        captureState = .starting
        return captureID
      }
    }
  }

  // startCapture のコールバックが返ってきた後に state 更新等を行います
  //
  // `recordingRequiresCleanup` が `true` の場合、start 失敗後も SDK 所有の録画が残るため
  // `captureState` を `.cleanupFailed` にします。この遷移は error 時の state 更新と同じ lock
  // 区間で行い、並行する `scheduleStopCapture` が `.stopped` を見て停止を取りこぼさないようにします。
  // `error` が `nil` の場合は `recordingRequiresCleanup` を無視し、`.running` にします。
  // 本番では finishStartCapture() から呼ばれる。
  // テストからイベント列 (start / complete / stop / restart) を入力するため internal とする。
  // (beginStartCapture() と対で呼ぶ必要がある。単体で呼ぶと state が不正になる)
  func completeStartCapture(
    captureID: UInt64,
    error: Error?,
    recordingRequiresCleanup: Bool = false
  ) -> StartCaptureResult {
    withLock {
      // startCapture 終了前に stopCapture が実行された場合はキャンセルします
      // この時 activeCaptureID は nil となっており、state は .stopping のまま停止 Task に任せます。
      guard activeCaptureID == captureID else {
        return .cancelled
      }

      if let error {
        captureState = recordingRequiresCleanup ? .cleanupFailed : .stopped
        senderStream = nil
        lastSentVideoPresentationTimestamp = nil
        lastSentVideoMediaTime = nil
        activeCaptureID = nil
        return .failed(error)
      }

      captureState = .running
      return .success
    }
  }

  // キャプチャした画面フレームを映像フレームに変換してストリーム送出します。
  // targetFPS に基づいて PTS 間引きを行い、送信対象フレームを制御します。
  // さらに送信処理中に到着したフレームは待たずに破棄し、キュー滞留と遅延増加を防ぎます。
  // onRuntimeError は通知専用で、エラー発生時の停止処理を含みません。
  // キャプチャを停止するには stopCapture を実行する必要があります。
  private func handleSampleBuffer(
    sampleBuffer: CMSampleBuffer,
    sampleBufferType: RPSampleBufferType,
    error: Error?
  ) {
    if let error {
      let onRuntimeError = withLock { settings.onRuntimeError }
      onRuntimeError?(error)
      return
    }

    guard sampleBufferType == .video else {
      return
    }

    // OS が渡した sample buffer はここで複製し、queue へは所有権を持つ表現だけを渡します。
    enqueueOwnedFrame(
      sampleBuffer: sampleBuffer,
      presentationTimestamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
  }

  /// キャプチャしたフレームを送信キューへ投入します。
  ///
  /// 本番では `handleSampleBuffer` からのみ呼ばれる。テストから間引き・ semaphore の取得失敗・
  /// 停止中の各経路を入力するため internal とする。
  ///
  /// permit の返却はこのメソッドの中で完結します。enqueue しなかった場合はこのメソッドが
  /// signal し、enqueue した場合は送信キュー上の `processOwnedFrame` が signal します。
  ///
  /// - Returns: 送信キューへ enqueue した場合は `true`、フレームを破棄した場合は `false`。
  @discardableResult
  func enqueueOwnedFrame(
    sampleBuffer: CMSampleBuffer,
    presentationTimestamp: CMTime
  ) -> Bool {
    // capture ID は停止・再開始の競合で旧 capture のフレームを送信しないために、
    // 間引き判定より前に固定します。activeCaptureIDForRunningCapture() は
    // 「captureState == .running かつ activeCaptureID != nil」を 1 つの lock 区間で判定します。
    // ここで nil になるのは停止がこの区間の直前で確定した場合だけであり、スレッドの
    // タイミングに依存するためユニットテストでは再現できません。permit はまだ取得していないため
    // 返却するものはありません。
    guard let captureID = activeCaptureIDForRunningCapture() else {
      return false
    }

    // 引数の PTS と targetFPS との比較から、今回のフレームを送信するか判定します
    guard shouldSendVideoFrame(presentationTimestamp: presentationTimestamp) else {
      return false
    }

    // 即取得できなければフレーム詰まりを回避するためにこのフレームは破棄します
    guard tryAcquireSendFlight() else {
      return false
    }

    // ここから先でフレームを破棄する場合は、取得済みの permit を必ず返却します。
    // 返却しないと sendVideoFrameSemaphore が 0 のままになり、以降のフレームが全て破棄されます。
    // このコピー失敗は通常の入力では発生しないため、ユニットテストでは再現できません。
    guard let ownedSampleBuffer = ScreenCaptureOwnedSampleBuffer(sampleBuffer) else {
      Logger.debug(type: .mediaChannel, message: "failed to copy sampleBuffer for screen capture")
      sendVideoFrameSemaphore.signal()
      return false
    }

    // transformer もこの時点で snapshot します。停止・再開始をまたいだ旧世代の frame に
    // 新世代の transformer を適用しないためです (改修前の CaptureContext と同じ粒度)。
    let transformer = withLock { settings.videoSampleBufferTransformer }
    // この時点から queue が処理する値は ScreenCaptureOwnedFrame だけになります。
    // OS が渡した sample buffer はこの closure から参照しません。
    // permit の返却は processOwnedFrame の defer が行うため、この closure では signal しません。
    let ownedFrame = ScreenCaptureOwnedFrame(
      captureID: captureID,
      presentationTimestamp: presentationTimestamp,
      sampleBuffer: ownedSampleBuffer,
      videoSampleBufferTransformer: transformer)
    sendVideoFrameQueue.async { [weak self] in
      self?.processOwnedFrame(ownedFrame)
    }
    return true
  }

  /// 所有権を持つ frame を送信します。
  ///
  /// `sendVideoFrameSemaphore` は取得せず、呼び出し元 (本番の queue closure または
  /// `performSend`) が取得済みであることを前提とします。signal はこのメソッドの `defer` で
  /// 1 回だけ行います。
  ///
  /// このメソッドは frame を `MediaStream.send(videoFrame:)` の ingress へ投入して戻ります。
  /// 画素データの所有権は ingress の payload が配送完了まで保持するため、このメソッドの
  /// 戻り値の後で frame を参照・変更しません。したがって flight permit の返却 (このメソッドの
  /// `defer`) は ingress への投入時点で行われ、後段の滞留は `StreamFrameOwner` の
  /// `maxPendingFrameCount` で制限されます。
  ///
  /// 接続状態の確認は `mediaChannelConnectionRequired` で制御します。本番の queue closure は
  /// この値が `true` のまま実行し、テストは `performSend` または
  /// `setMediaChannelConnectionRequiredForTesting(_:)` で無効化します。
  func processOwnedFrame(_ ownedFrame: ScreenCaptureOwnedFrame) {
    // この frame の処理で消費した permit を返却します
    defer { sendVideoFrameSemaphore.signal() }

    // captureState を確認します。`.running` でなければ transformer を実行せずに破棄します。
    guard isCaptureStateRunning() else {
      return
    }

    // 接続状態を確認します。切断処理と capture の停止は別々に進むため、切断済みなら
    // transformer を実行せずに破棄します。改修前の isReadyToSend と同じ位置 (transformer の前) です。
    // テストは接続を行わないため、接続状態の確認を無効化できるようにしています。
    if requiresMediaChannelConnection, !isMediaChannelConnected() {
      return
    }

    // transformer は改修前と同じく送信キューの executor 上で実行します。
    // 適用する transformer は payload が固定した世代のものです。
    // transformer が未設定の場合は元の buffer をそのまま使い、nil を返した場合だけ破棄します。
    var sampleBufferToSend = ownedFrame.sampleBuffer.sampleBuffer
    if let transformer = ownedFrame.videoSampleBufferTransformer {
      guard let transformedBuffer = transformer(sampleBufferToSend) else {
        return
      }
      sampleBufferToSend = transformedBuffer
    }

    guard let videoFrame = VideoFrame(from: sampleBufferToSend) else {
      Logger.debug(type: .mediaChannel, message: "failed to create VideoFrame from sampleBuffer")
      return
    }

    // 送信直前に capture ID と送信先 stream を照合する。送信準備中 (transformer 実行・
    // VideoFrame 生成など) に stop / restart が完了した場合、旧 capture のフレームを送信しない
    // (captureState の確認だけでは、stop / restart 後の .running で旧 capture の frame を
    // 識別できない)
    guard let (activeCaptureID, senderStream) = activeCaptureAndStream(),
      activeCaptureID == ownedFrame.captureID
    else {
      return
    }

    // 送信直前のみ PTS / 単調時刻 (CACurrentMediaTime()) を記録する (ID 照合を通過しなかった stale frame の破棄で
    // throttle 状態を汚染しない)
    markVideoFrameSent(presentationTimestamp: ownedFrame.presentationTimestamp)
    // ingress へ画素データの所有者ごと渡します。owner が配送完了まで保持するため、
    // この frame を send の後で参照・変更しないという契約を満たせばよくなります。
    if let basicStream = senderStream as? BasicMediaStream {
      basicStream.send(videoFrame: videoFrame, retaining: ownedFrame)
    } else {
      // BasicMediaStream 以外の実装では所有者を渡せないため、public な send へ戻ります。
      // この経路では frame ごとの所有者の保持 (retainedBacking) は行われません。SDK 内の送信
      // stream は BasicMediaStream だけなので通常は到達せず、到達した場合は画素データの
      // 所有者を配送完了まで保てないため不具合として扱います。
      Logger.debug(
        type: .mediaChannel,
        message:
          "screen capture sender stream is not BasicMediaStream; frame ownership is not retained")
      senderStream.send(videoFrame: videoFrame)
    }
  }

  /// flight を取得してから `processOwnedFrame` を実行します。テスト用フックです。
  ///
  /// 本番の送信キューは `enqueueOwnedFrame` が取得した flight を `processOwnedFrame` へ
  /// 引き継ぐため、このメソッドは呼びません。テストから送信経路を直接駆動するために internal とします。
  /// テストは `MediaChannel` を接続しないため、呼び出し前に
  /// `setMediaChannelConnectionRequiredForTesting(false)` を設定しておく必要があります。
  ///
  /// - Returns: flight を取得して `processOwnedFrame` を実行した場合は `true`、
  ///   取得できずにフレームを破棄した場合は `false`。
  @discardableResult
  func performSend(ownedFrame: ScreenCaptureOwnedFrame) -> Bool {
    guard tryAcquireSendFlight() else {
      return false
    }
    processOwnedFrame(ownedFrame)
    return true
  }

  /// 送信キューへ投入した frame の処理完了を待ちます。テスト用フックです。
  ///
  /// 送信キューは serial なので、`sync {}` は先行して enqueue された frame の処理と
  /// `processOwnedFrame` の `defer` signal の完了を待ちます。したがって permit の会計は
  /// `sync {}` の前後で変わりません。このメソッドを送信キュー自身の executor から呼ぶと
  /// 自己デッドロックするため、テストの executor からのみ呼びます。
  func drainSendVideoFrameQueue() {
    sendVideoFrameQueue.sync {}
  }

  /// `sendVideoFrameSemaphore` を即時取得します。取得できた場合だけ `true` を返します。
  ///
  /// 本番では `enqueueOwnedFrame` から、テストでは「送信中の flight を再現する」ために呼びます。
  /// テストが `true` を受け取った場合は、`tryAcquireSendFlightRelease()` で返却してください。
  @discardableResult
  func tryAcquireSendFlight() -> Bool {
    sendVideoFrameSemaphore.wait(timeout: .now()) == .success
  }

  /// テストが `tryAcquireSendFlight()` で保持した flight を返却します。
  ///
  /// 本番の送信キューは `processOwnedFrame` の `defer` で返却するため、このメソッドは呼びません。
  func tryAcquireSendFlightRelease() {
    sendVideoFrameSemaphore.signal()
  }

  // 前回送信したフレームの PTS と targetFPS から今回フレームを送信するかを判定します
  // PTS が利用できない場合は単調時刻でフォールバック判定します
  func shouldSendVideoFrame(presentationTimestamp: CMTime) -> Bool {
    withLock {
      // PTS が無効な場合は単調時刻で間引きます。
      guard presentationTimestamp.isValid, !presentationTimestamp.isIndefinite else {
        return shouldSendVideoFrameWithMediaTime()
      }
      guard
        let lastSentVideoPresentationTimestamp,
        lastSentVideoPresentationTimestamp.isValid,
        !lastSentVideoPresentationTimestamp.isIndefinite
      else {
        return shouldSendVideoFrameWithMediaTime()
      }

      // 間引くフレームの判定を行う
      let targetFPS = min(max(1, settings.targetFPS), 120)
      let minInterval = CMTime(value: 1, timescale: CMTimeScale(targetFPS))
      let elapsed = CMTimeSubtract(presentationTimestamp, lastSentVideoPresentationTimestamp)
      if !elapsed.isValid || elapsed.isIndefinite || CMTimeCompare(elapsed, .zero) < 0 {
        return shouldSendVideoFrameWithMediaTime()
      }
      return CMTimeCompare(elapsed, minInterval) >= 0
    }
  }

  /// 前回送信したフレームの単調時刻と targetFPS から今回フレームを送信するかを判定します。
  ///
  /// 呼び出し元は `lock` を保持していること。
  ///
  /// `CACurrentMediaTime()` は内部で `mach_absolute_time()` を呼びます。画面キャプチャの
  /// フレーム間隔の判定のため、取得した時刻の差分から経過時間を測定しており、この用途は
  /// Required Reason API の SystemBootTime の理由コード `35F9.1` (経過時間の測定) に
  /// 該当します。同梱のプライバシーマニフェストで申告しています。Apple の一覧に
  /// `CACurrentMediaTime()` という名前はないため、審査で指摘される可能性を否定できず
  /// 保守的に申告しています。利用をやめた場合はこのカテゴリの宣言ごと削除してください。
  private func shouldSendVideoFrameWithMediaTime() -> Bool {
    guard let lastSentVideoMediaTime else {
      return true
    }
    let targetFPS = min(max(1, settings.targetFPS), 120)
    let minInterval = 1.0 / Double(targetFPS)
    let elapsed = CACurrentMediaTime() - lastSentVideoMediaTime
    return elapsed >= minInterval
  }

  // 送信したフレームの PTS と単調時刻を保持します
  private func markVideoFrameSent(presentationTimestamp: CMTime) {
    withLock {
      lastSentVideoMediaTime = CACurrentMediaTime()
      guard presentationTimestamp.isValid, !presentationTimestamp.isIndefinite else {
        lastSentVideoPresentationTimestamp = nil
        return
      }
      lastSentVideoPresentationTimestamp = presentationTimestamp
    }
  }

  /// 最後に送信した frame の presentation timestamp を返します。
  ///
  /// 保持するのは payload が持つ transform 前の PTS であり、transformer が返した buffer の
  /// PTS とは異なる場合があります。テストから timestamp の更新有無を確認するため internal とする。
  var lastSentVideoPresentationTimestampForTesting: CMTime? {
    withLock { lastSentVideoPresentationTimestamp }
  }

  /// 最後に送信した frame の単調時刻を返します。
  ///
  /// テストから送信時の記録を確認するため internal とする。
  var lastSentVideoMediaTimeForTesting: TimeInterval? {
    withLock { lastSentVideoMediaTime }
  }

  /// 最後に送信した frame の単調時刻をテストから設定します。
  ///
  /// 実時間に依存せずフォールバック判定を検証するため internal とします。
  func setLastSentVideoMediaTimeForTesting(_ time: TimeInterval?) {
    withLock {
      lastSentVideoMediaTime = time
    }
  }

  /// 送信直前の接続状態の確認を要求するかどうかです。
  ///
  /// 本番では常に `true` とし、`MediaChannel` の接続状態を確認します。テストは
  /// `setMediaChannelConnectionRequiredForTesting(_:)` または `performSend` で無効化します。
  /// `NSLock` で保護し、送信キューとテストの両方から読めるようにします。
  private var mediaChannelConnectionRequired = true

  /// 接続状態の確認を要求するかどうかを設定します。
  ///
  /// 接続を行わずに送信経路を駆動するテストと、接続状態の確認が frame を破棄することを
  /// 確認するテストのために internal とする。本番では常に `true` のままで、この setter は呼びません。
  func setMediaChannelConnectionRequiredForTesting(_ required: Bool) {
    withLock {
      mediaChannelConnectionRequired = required
    }
  }

  /// 送信直前の接続状態の確認が必要かどうかを返します。
  private var requiresMediaChannelConnection: Bool {
    withLock { mediaChannelConnectionRequired }
  }

  /// 現在の capture (`activeCaptureID`) が指定した capture ID と一致するかを返します。
  ///
  /// 本番の送信経路は `processOwnedFrame` が `activeCaptureAndStream` で同じ判定を行う。
  /// テストから世代の進み方を確認するため internal とする。
  func isActiveCaptureID(_ captureID: UInt64) -> Bool {
    withLock {
      return activeCaptureID == captureID
    }
  }

  /// 送信対象の capture ID と送信先 stream を同じ lock 区間で返します。
  ///
  /// `.running` へ遷移するのは completeStartCapture 成功時のみで、その時点で
  /// `activeCaptureID` と `senderStream` は必ず非 nil となります (不変条件)。
  /// また `scheduleStopCapture` は `activeCaptureID` と `senderStream` を同じ lock 区間で
  /// nil にします。この 2 つを別々の区間で読むと、capture A の frame を capture B の
  /// stream へ送る組み合わせが成立し得るため、必ず同じ区間で取得します。
  private func activeCaptureAndStream() -> (UInt64, MediaStream)? {
    withLock {
      guard captureState == .running, let activeCaptureID else {
        return nil
      }
      guard let senderStream else {
        return nil
      }
      return (activeCaptureID, senderStream)
    }
  }

  /// `.running` 中の capture ID を返します。停止中は `nil` を返します。
  ///
  /// `enqueueOwnedFrame` が frame を queue へ渡す前に、その時点の世代を payload へ固定するために使います。
  private func activeCaptureIDForRunningCapture() -> UInt64? {
    withLock {
      guard captureState == .running, let activeCaptureID else {
        return nil
      }
      return activeCaptureID
    }
  }

  /// captureState が `.running` かどうかだけを判定します。
  ///
  /// 接続状態を見ないため、送信キューを持たないテストからも送信経路を駆動できます。
  /// 送信経路はこの判定と `isMediaChannelConnected()` を別々に呼びます。
  private func isCaptureStateRunning() -> Bool {
    withLock { captureState == .running }
  }

  /// mediaChannel が接続中かどうかだけを判定します。
  ///
  /// 切断処理と capture の停止は別々に進むため、送信直前にも接続状態を確認します。
  /// テストから接続状態の判定を確認するため internal とする。
  func isMediaChannelConnected() -> Bool {
    withLock { mediaChannel?.state == .connected }
  }
}
