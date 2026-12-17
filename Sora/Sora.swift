import AVFoundation
import Foundation
import WebRTC

/// `Sora` オブジェクトのイベントハンドラです。
///
/// 呼び出し元のスレッドは保証されない。UI 更新や共有状態の変更は main queue / main actor へ
/// 束ねること。
///
/// 配送のたびにプロパティを読むため、接続の途中で設定を変更しても次の配送から反映される
/// (プロパティの読み書きは内部の lock で排他され、並行する設定変更はデータ競合にならない)。
/// 配送は snapshot 取得時点のクロージャーを 1 回だけ呼ぶ。
///
/// Swift 6 言語モードで `@MainActor` の文脈からハンドラーを設定する場合は、クロージャに
/// `@Sendable` を付けるか `nonisolated` な関数へ処理を分離して隔離を外す。`MediaChannel` と
/// `RTCAudioSession` は `Sendable` ではないため、main actor へ渡す場合は
/// `nonisolated(unsafe) let` で運び、`Task { @MainActor in ... }` で main actor 上へ移す
/// (`AVAudioSession.RouteChangeReason` と `AVAudioSessionRouteDescription` は `Sendable` のため
/// そのまま渡せる)。
///
/// イベントを actor / Task から購読する場合は `Sora.subscribeEvents(bufferingPolicy:)` を使う
/// (接続ごとのイベントは `MediaChannel.subscribeEvents(bufferingPolicy:)`)。新しい購読 API は、
/// この handler と同じ配送点から対応するイベントを配送する。
public final class SoraHandlers: Sendable {
  /// 接続試行の終了時に呼ばれるクロージャー
  ///
  /// 接続に成功した場合は `MediaChannel` が、失敗した場合は `Error` が渡されます。
  public var onConnect: ((MediaChannel?, Error?) -> Void)? {
    get { handlersStorage.onConnect.current }
    set { handlersStorage.onConnect.current = newValue }
  }

  /// 接続解除時に呼ばれるクロージャー
  public var onDisconnect: ((MediaChannel, Error?) -> Void)? {
    get { handlersStorage.onDisconnect.current }
    set { handlersStorage.onDisconnect.current = newValue }
  }

  /// メディアチャネルが追加されたときに呼ばれるクロージャー
  ///
  /// `Sora.connect` が接続試行を開始して `MediaChannel` が `.connecting` へ遷移した後、
  /// 非同期の接続処理より前に呼ばれます。接続ごとの handler は、この時点で
  /// `MediaChannel.handlers` に対して設定します (接続の開始前に `Configuration` へ設定した
  /// handler は、接続ごとのインスタンスにコピー済みです)。
  public var onAddMediaChannel: ((MediaChannel) -> Void)? {
    get { handlersStorage.onAddMediaChannel.current }
    set { handlersStorage.onAddMediaChannel.current = newValue }
  }

  /// メディアチャネルが除去されたときに呼ばれるクロージャー
  public var onRemoveMediaChannel: ((MediaChannel) -> Void)? {
    get { handlersStorage.onRemoveMediaChannel.current }
    set { handlersStorage.onRemoveMediaChannel.current = newValue }
  }

  /// 音声入出力ルートが変更されたときに呼ばれるクロージャー
  ///
  /// `.routeConfigurationChange` の通知は SDK 内部で無視するため呼ばれません。
  ///
  /// - parameter session: 変更通知元の `RTCAudioSession`
  /// - parameter reason: 変更理由
  /// - parameter previousRoute: 変更前のルート情報
  public var onChangeAudioRoute:
    (
      (
        RTCAudioSession, AVAudioSession.RouteChangeReason, AVAudioSessionRouteDescription
      ) -> Void
    )?
  {
    get { handlersStorage.onChangeAudioRoute.current }
    set { handlersStorage.onChangeAudioRoute.current = newValue }
  }

  /// handlers の読み書きを排他する storage
  private let handlersStorage = SoraHandlersStorage()

  /// 初期化します。
  public init() {}
}

/// `SoraHandlers` の handler property を保持する storage です。
///
/// 5 つの handler の get / set は property ごとの `HandlerStorage` が持つ `NSLock` で排他します。
/// `@unchecked Sendable` としているのは、保持する `HandlerStorage` が意図的に `Sendable` では
/// ないためです (`Sora/HandlerStorage.swift` を参照)。各 `HandlerStorage` は lock を解放してから
/// closure を返すため、保持する closure 自体の実行隔離は保証しません。
private final class SoraHandlersStorage: @unchecked Sendable {
  let onConnect = HandlerStorage<((MediaChannel?, Error?) -> Void)?>(nil)
  let onDisconnect = HandlerStorage<((MediaChannel, Error?) -> Void)?>(nil)
  let onAddMediaChannel = HandlerStorage<((MediaChannel) -> Void)?>(nil)
  let onRemoveMediaChannel = HandlerStorage<((MediaChannel) -> Void)?>(nil)
  let onChangeAudioRoute = HandlerStorage<
    ((RTCAudioSession, AVAudioSession.RouteChangeReason, AVAudioSessionRouteDescription) -> Void)?
  >(nil)
}

/// サーバーへのインターフェースです。
/// `Sora` オブジェクトを使用してサーバーへの接続を行います。
public final class Sora: Sendable {
  // MARK: - SDK の操作

  private static let isInitialized: Bool = {
    initialize()
    return true
  }()

  /// 初期化完了ログと、保留中の WebRTC ログ初期化失敗の警告を、`Sora` の static let 初期化の外で
  /// 1 回だけ非同期に出力するための static let です。
  ///
  /// `Sora.isInitialized` の static let 初期化中に `Logger` の利用者 handler を同期実行すると、
  /// handler が `Sora.shared` や `Sora()` を参照した場合に static 初期化へ再入して deadlock
  /// します。`Sora.init` で lifecycle 登録を終えた後にこの static let を参照し、初回の生成処理の
  /// 末尾で非同期出力をスケジュールします。
  private static let initializationCompletionLogScheduled: Bool = {
    DispatchQueue.global().async {
      Logger.debug(type: .sora, message: "initialize SDK")
      SoraLoggerOwner.shared.warnInitializationFailureIfNeeded()
    }
    return true
  }()

  private static func initialize() {
    // ログの初期化は WebRTC のその他の初期化より先に行う。
    SoraLoggerOwner.shared.initializeLoggingIfNeeded()
    RTCInitializeSSL()
    RTCEnableMetrics()
  }

  /// SDK の終了処理を行います。
  ///
  /// 次のいずれかに該当する場合は `preconditionFailure` になります。
  /// - 接続中または接続試行中の接続がある (`disconnect()` は非同期のため、すべての接続で
  ///   切断処理が終わり、接続の登録が解除されるまで待つ。各接続の `onDisconnect` を待つのが
  ///   確実。`mediaChannels` が空になることまでは要求しない)
  /// - `Sora` の生成中 (`Sora.shared` の初回アクセスを含む)
  /// - `Sora.setWebRTCLogLevel(_:)` の実行中
  ///
  /// 2 回目以降の呼び出しは何もしません。終了後は `Sora` の生成 (`Sora.shared` の初回アクセスを
  /// 含む)、`connect(configuration:webRTCConfiguration:handler:)`、`setWebRTCLogLevel(_:)` を
  /// 呼べません (`preconditionFailure` になります)。
  /// `finish()` は SDK の WebRTC ログ出力を停止しますが、WebRTC 全体のログ設定は元に戻せません。
  ///
  /// アプリケーションの終了と同時に SDK の使用を終了する場合、
  /// この関数を呼ぶ必要はありません。
  public static func finish() {
    switch SoraLifecycleOwner.shared.beginFinish() {
    case .alreadyFinished:
      return
    case .busy(let registrationCount):
      preconditionFailure(
        "Sora.finish() must be called after all connections are closed and no initialization "
          + "or log level change is in progress (\(registrationCount) lifecycle registrations remain)"
      )
    case .proceed:
      // 排他区間の外で cleanup を実行する。終了状態は beginFinish() で確定済みのため、
      // 後続の生成と接続は preconditionFailure になる。
      Logger.debug(type: .sora, message: "finish SDK")
      // cleanup 中に古いログが出力されないよう、先に SDK の WebRTC ログ出力を止める。
      SoraLoggerOwner.shared.stop()
      RTCShutdownInternalTracer()
      RTCCleanupSSL()
    }
  }

  /// ログレベル。指定したレベルより高いログは出力されません。
  /// デフォルトは `info` です。
  public static var logLevel: LogLevel {
    get {
      Logger.shared.level
    }
    set {
      Logger.shared.level = newValue
    }
  }

  // MARK: - プロパティ

  /// 接続中のメディアチャネルのリスト
  public var mediaChannels: [MediaChannel] { stateOwner.mediaChannels }

  /// イベントハンドラ
  public let handlers = SoraHandlers()

  /// インスタンスの可変 state (mediaChannels と audio session delegate) を保持する owner です。
  private let stateOwner: SoraInstanceStateOwner

  /// SDK 全体の lifecycle owner です。`finish()` の後は新しい生成・接続・ログレベル設定を拒否します。
  private let lifecycleOwner: SoraLifecycleOwner

  // MARK: - イベントの購読

  /// `Sora` インスタンスのイベントを購読します。
  ///
  /// 購読者ごとに独立した `AsyncStream` を返します。購読ごとに buffer / drop 方針 / 終端が
  /// 独立しており、1 つの購読を解除しても他の購読者へ影響しません。接続ごとのイベントは
  /// `MediaChannel.subscribeEvents(bufferingPolicy:)` で購読します。
  ///
  /// - 配送されるのは `mediaChannelAdded` / `mediaChannelRemoved` / `audioRouteChanged` と、
  ///   このインスタンスが開始した接続の `connected` / `connectFailed` / `disconnected` です。
  /// - イベントは配送順に届きます。通し番号の順序と一致しない場合はあります (同時に配送された
  ///   イベントのみ)。
  /// - buffer は既定で `SoraEvent.defaultBufferSize` 件です。あふれた場合は最も古いイベントが
  ///   破棄されます。`sequence` で欠落を検出できます。
  /// - 購読を開始する前に配送されたイベントは届きません (buffer は購読ごとに作られます)。
  ///   接続前に開始しておけば、`mediaChannelAdded` と接続結果を取り逃しません。
  /// - payload はすべて値として確定しており、配送後も購読者が保持できます。
  /// - 購読の解除は、購読している `Task` の cancel、購読に使った `AsyncStream` への参照の解放、
  ///   または `Sora` インスタンスの解放です。
  /// - 購読している `Task` の loop の中から同期 API (`mediaChannels` などの getter、`connect`、
  ///   `disconnect` を含む) を呼べます。配送は排他区間の外で行うため deadlock しません。
  /// - 配送 executor はイベントの発生元によって異なります (libwebrtc の callback スレッド、
  ///   signaling の受信スレッド、`DispatchQueue.global()`、呼び出し元の executor など)。`AsyncStream`
  ///   の再開後に実行される購読者のコードは、購読している `Task` の executor 上で動きます。
  ///   UI 更新は main actor / main queue へ束ねてください。
  /// - この API の追加によって、既存の `handlers` の callback 型・配送 executor・配送順序・
  ///   発火回数は変わりません。
  ///
  /// - parameter bufferingPolicy: 購読者ごとの buffer と drop 方針
  /// - returns: このインスタンスのイベントを配送する stream
  public func subscribeEvents(
    bufferingPolicy: AsyncStream<SoraEvent>.Continuation.BufferingPolicy = .bufferingNewest(
      SoraEvent.defaultBufferSize)
  ) -> AsyncStream<SoraEvent> {
    eventPublisher.subscribe(bufferingPolicy: bufferingPolicy)
  }

  /// このインスタンスの購読者を管理する storage です。
  private let eventPublisher = SoraEventPublisher()

  /// このインスタンスに紐づくイベントを配送します。
  ///
  /// 呼び出し側は `stateOwner` などの排他区間を保持せずに呼びます。
  func publishEvent(
    kind: SoraEventKind,
    connectionId: String? = nil,
    transportEpoch: Int? = nil,
    error: Error? = nil,
    audioRoute: SoraAudioRouteEvent? = nil
  ) {
    eventPublisher.publish(
      SoraEvent(
        kind: kind,
        connectionId: connectionId,
        transportEpoch: transportEpoch,
        error: error.map(SoraEventError.init),
        audioRoute: audioRoute))
  }

  // MARK: - インスタンスの生成と取得

  /// シングルトンインスタンス
  public static let shared = Sora()

  /// 初期化します。
  /// 大抵の用途ではシングルトンインスタンスで問題なく、
  /// インスタンスを生成する必要はないでしょう。
  /// メディアチャネルのリストをグループに分けたい、
  /// または複数のイベントハンドラを使いたいなどの場合に
  /// インスタンスを生成してください。
  public convenience init() {
    self.init(lifecycleOwner: SoraLifecycleOwner.shared)
  }

  /// 初期化します。
  ///
  /// - parameter lifecycleOwner: 使用する lifecycle owner。テストから差し替えるために internal にしています。
  init(lifecycleOwner: SoraLifecycleOwner) {
    // 生成中の finish() を拒否するため、init の入口で lifecycle owner に登録する。
    let registration: SoraLifecycleRegistration
    switch lifecycleOwner.beginRegistration() {
    case .finished:
      preconditionFailure("Sora must not be created after Sora.finish()")
    case .registered(let value):
      registration = value
    }

    // This will guarantee that `Sora.initialize()` is called only once.
    // - It works even if user initialized `Sora` directly
    // - It works even if user directly use `Sora.shared`
    // - It guarantees `initialize()` is called only once thanks to the `static let` https://developer.apple.com/library/content/documentation/Swift/Conceptual/Swift_Programming_Language/Properties.html#//apple_ref/doc/uid/TP40014097-CH14-ID254
    let initialized = Sora.isInitialized
    // This looks silly, but this will ensure `Sora.isInitialized` is not be omitted,
    // no matter how clang optimizes compilation.
    // If we go for `let _ = Sora.isInitialized`, clang may omit this line,
    // which is fatal to the initialization logic.
    // The following line will NEVER fail.
    if !initialized { fatalError() }

    self.lifecycleOwner = lifecycleOwner
    self.stateOwner = SoraInstanceStateOwner(handlers: handlers, publisher: eventPublisher)
    registration.end()
    // static let の参照が最適化で省略されないよう、戻り値を確認する。
    let initializationLogScheduled = Sora.initializationCompletionLogScheduled
    if !initializationLogScheduled { fatalError() }
  }

  deinit {
    // 購読を終端する前に audio session delegate を解除し、新しい route 変更の配送を止める。
    // 解除は in-flight の callback を待たないため、実行中の callback は完了し得る。
    stateOwner.detachAudioSessionDelegate()
    eventPublisher.finish()
  }

  // MARK: - メディアチャネルの管理

  // stateOwner が mediaChannels を排他し、handlers コールバックはロック外で呼ぶ。
  //
  // ロック内でコールバックを呼ぶと、ユーザーのハンドラから connect() を再呼び出しした場合にデッドロックする。
  func add(mediaChannel: MediaChannel) {
    guard stateOwner.add(mediaChannel: mediaChannel) else {
      return
    }

    // ログは排他区間の外で出す。ロックを保持したまま Logger を呼ぶと、利用者の
    // onOutputHandler が同じロックを取る経路で deadlock する。
    Logger.debug(type: .sora, message: "add media channel")
    handlers.onAddMediaChannel?(mediaChannel)
    publishEvent(
      kind: .mediaChannelAdded,
      connectionId: mediaChannel.connectionId,
      transportEpoch: mediaChannel.transportEpoch)
  }

  // add と同様、stateOwner が mediaChannels を排他し、handlers コールバックはロック外で呼ぶ。
  func remove(mediaChannel: MediaChannel) {
    guard stateOwner.remove(mediaChannel: mediaChannel) else {
      return
    }

    // ログは排他区間の外で出す (add と同じ理由)。
    Logger.debug(type: .sora, message: "remove media channel")
    handlers.onRemoveMediaChannel?(mediaChannel)
    publishEvent(
      kind: .mediaChannelRemoved,
      connectionId: mediaChannel.connectionId,
      transportEpoch: mediaChannel.transportEpoch)
  }

  // MARK: - 接続

  /// サーバーに接続します。
  ///
  /// - parameter configuration: クライアントの設定
  /// - parameter webRTCConfiguration: WebRTC の設定
  ///
  ///   省略時 (`nil`) は `configuration.webRTCConfiguration` を使う。指定した場合は
  ///   接続に使う設定の `configuration.webRTCConfiguration` を引数の値で置き換える
  ///   (フィールド単位のマージはしない。`constraints` / `degradationPreference` なども引数側の
  ///   値になる)。サーバーが offer の `config` で ICE サーバーまたは ICE トランスポートポリシーを
  ///   指定した場合は、既存挙動どおりサーバーの値が優先される。
  /// - parameter handler: 接続試行後に呼ばれるクロージャー。
  ///
  ///   呼び出し元のスレッドは保証されない (接続に成功した場合、設定エラーで終端した場合、接続に
  ///   失敗した場合のいずれも、接続を開始したスレッドとは異なるスレッドから呼ばれ得る)。
  ///   UI 更新や共有状態の変更は main queue / main actor へ束ねること。
  ///
  ///   Swift 6 言語モードで `@MainActor` の文脈から接続する場合は、クロージャに `@Sendable` を
  ///   付けるか `nonisolated` な関数へ処理を分離して隔離を外す。`MediaChannel` は `Sendable` では
  ///   ないため、main actor へ渡す場合は `nonisolated(unsafe) let` で運び、
  ///   `Task { @MainActor in ... }` で main actor 上へ移す。
  /// - parameter mediaChannel: (接続成功時のみ) メディアチャネル
  /// - parameter error: (接続失敗時のみ) エラー
  /// - returns: 接続試行中の状態
  public func connect(
    configuration: Configuration,
    webRTCConfiguration: WebRTCConfiguration? = nil,
    handler:
      @escaping (
        _ mediaChannel: MediaChannel?,
        _ error: Error?
      ) -> Void
  ) -> ConnectionTask {
    // 接続試行中も含めて lifecycle owner に登録する。finish() と接続開始を同じ排他区間で
    // 判定するため、設定 snapshot の生成より前に登録する。
    let lifecycleRegistration: SoraLifecycleRegistration
    switch lifecycleOwner.beginRegistration() {
    case .finished:
      preconditionFailure(
        "Sora.connect(configuration:webRTCConfiguration:handler:) must not be called after Sora.finish()"
      )
    case .registered(let value):
      lifecycleRegistration = value
    }

    // `webRTCConfiguration` 引数は `Configuration` の複製へ畳み込み、snapshot 生成にだけ使う。
    // snapshot 変換の入口を `ConnectionConfigurationSnapshot(configuration:)` 1 つに保つため、
    // snapshot 型には引数を足さない。
    var effectiveConfiguration = configuration
    if let webRTCConfiguration {
      effectiveConfiguration.webRTCConfiguration = webRTCConfiguration
    }

    let mediaChan: MediaChannel
    do {
      // 接続開始後に利用者所有の可変値を参照しないよう、チャネルを生成する前に
      // 設定を snapshot へ写し取る。JSON 化できない設定はここで終端する。
      let snapshot = try ConnectionConfigurationSnapshot(configuration: effectiveConfiguration)
      // 公開互換のため、`MediaChannel.configuration` には元の `configuration` を渡す。
      mediaChan = try MediaChannel(
        snapshot: snapshot,
        configuration: configuration,
        audioDevice: configuration.audioDevice,
        mediaChannelHandlers: configuration.mediaChannelHandlers,
        webSocketChannelHandlers: configuration.webSocketChannelHandlers,
        lifecycleRegistration: lifecycleRegistration)
    } catch {
      // 設定エラーや MediaChannel の生成失敗ではチャネルが生成されないため、ここで登録を解除する。
      // これ以降の終端は MediaChannel が解除する。
      lifecycleRegistration.end()
      // 設定エラーや MediaChannel の生成失敗はチャネルを登録せず接続試行を終端する。
      // 通常の接続経路と同様に、利用者の callback は connect() の呼び出しスタック外で通知する。
      let connectionTask = ConnectionTask()
      if connectionTask.complete() {
        // 完了ログは ConnectionTask の排他区間の外で出す。
        Logger.debug(type: .mediaChannel, message: "connection task completed")
      }
      // 接続 handler は `@Sendable` ではないため、公開している引数の型を変えずに box へ包んで渡す。
      let handlerBox = ConnectErrorHandlerBox(handler)
      DispatchQueue.global().async { [weak self] in
        handlerBox(nil, error)
        self?.handlers.onConnect?(nil, error)
        self?.publishEvent(kind: .connectFailed, error: error)
      }
      return connectionTask
    }
    mediaChan.internalHandlers.onDisconnectLegacy = { [weak self, weak mediaChan] error in
      guard let weakSelf = self else {
        return
      }
      guard let mediaChan else {
        return
      }
      weakSelf.remove(mediaChannel: mediaChan)
      weakSelf.handlers.onDisconnect?(mediaChan, error)
      weakSelf.publishEvent(
        kind: .disconnected,
        connectionId: mediaChan.connectionId,
        transportEpoch: mediaChan.transportEpoch,
        error: error)
    }

    // MediaChannel が接続試行を予約して `.connecting` へ遷移した後に管理対象へ追加する。
    // onAddMediaChannel から同期的に disconnect されても、接続開始前に確実に終端できる。
    // `MediaChannel.connect` の `webRTCConfiguration` は未使用 (既存テスト互換) だが、
    // snapshot と同じ値を渡しておく。
    return mediaChan.connect(
      webRTCConfiguration: effectiveConfiguration.webRTCConfiguration,
      onPrepared: { [weak self, mediaChan] in
        self?.add(mediaChannel: mediaChan)
      },
      handler: { [weak self, mediaChan] error in
        if let error {
          handler(nil, error)
          self?.handlers.onConnect?(nil, error)
          self?.publishEvent(
            kind: .connectFailed,
            connectionId: mediaChan.connectionId,
            transportEpoch: mediaChan.transportEpoch,
            error: error)
          return
        }

        handler(mediaChan, nil)
        self?.handlers.onConnect?(mediaChan, nil)
        self?.publishEvent(
          kind: .connected,
          connectionId: mediaChan.connectionId,
          transportEpoch: mediaChan.transportEpoch)
      })
  }

  // MARK: - 音声ユニットの操作

  /// 音声ユニットの手動による初期化の可否。
  /// ``false`` をセットした場合、音声トラックの生成時に音声ユニットが自動的に初期化されます。
  /// (音声ユニットを使用するには ``audioEnabled`` に ``true`` をセットして初期化する必要があります)
  /// ``true`` をセットした場合、音声ユニットは自動的に初期化されません。
  /// デフォルトは ``false`` です。
  public var usesManualAudio: Bool {
    get {
      RTCAudioSession.sharedInstance().useManualAudio
    }
    set {
      RTCAudioSession.sharedInstance().useManualAudio = newValue
    }
  }

  /// 音声ユニットの使用の可否。
  /// このプロパティは ``usesManualAudio`` が ``true`` の場合のみ有効です。
  /// デフォルトは ``false`` です。
  ///
  /// ``true`` をセットした場合、音声ユニットは必要に応じて初期化されます。
  /// ``false`` をセットした場合、すでに音声ユニットが初期化済みで起動されていれば、
  /// 音声ユニットを停止します。
  ///
  /// このプロパティを使用すると、音声ユニットの初期化によって
  /// AVPlayer などによる再生中の音声が中断されてしまうことを防げます。
  public var audioEnabled: Bool {
    get {
      RTCAudioSession.sharedInstance().isAudioEnabled
    }
    set {
      RTCAudioSession.sharedInstance().isAudioEnabled = newValue
    }
  }

  /// ``AVAudioSession`` の設定を変更する際に使います。
  /// WebRTC で使用中のスレッドをロックします。
  /// このメソッドは次のプロパティとメソッドの使用時に使ってください。
  ///
  /// - ``category``
  /// - ``categoryOptions``
  /// - ``mode``
  /// - ``secondaryAudioShouldBeSilencedHint``
  /// - ``currentRoute``
  /// - ``maximumInputNumberOfChannels``
  /// - ``maximumOutputNumberOfChannels``
  /// - ``inputGain``
  /// - ``inputGainSettable``
  /// - ``inputAvailable``
  /// - ``inputDataSources``
  /// - ``inputDataSource``
  /// - ``outputDataSources``
  /// - ``outputDataSource``
  /// - ``sampleRate``
  /// - ``preferredSampleRate``
  /// - ``inputNumberOfChannels``
  /// - ``outputNumberOfChannels``
  /// - ``outputVolume``
  /// - ``inputLatency``
  /// - ``outputLatency``
  /// - ``ioBufferDuration``
  /// - ``preferredIOBufferDuration``
  /// - ``setCategory(_:withOptions:)``
  /// - ``setMode(_:)``
  /// - ``setInputGain(_:)``
  /// - ``setPreferredSampleRate(_:)``
  /// - ``setPreferredIOBufferDuration(_:)``
  /// - ``setPreferredInputNumberOfChannels(_:)``
  /// - ``setPreferredOutputNumberOfChannels(_:)``
  /// - ``overrideOutputAudioPort(_:)``
  /// - ``setPreferredInput(_:)``
  /// - ``setInputDataSource(_:)``
  /// - ``setOutputDataSource(_:)``
  ///
  /// - parameter block: ロック中に実行されるクロージャー
  public func configureAudioSession(block: () -> Void) {
    let session = RTCAudioSession.sharedInstance()
    session.lockForConfiguration()
    block()
    session.unlockForConfiguration()
  }

  /// 音声モードを変更します。
  /// このメソッドは **接続完了後** に実行してください。
  ///
  /// - parameter mode: 音声モード
  /// - returns: 変更の成否
  public func setAudioMode(
    _ mode: AudioMode,
    options: AVAudioSession.CategoryOptions = [
      .allowBluetooth, .allowBluetoothA2DP, .allowAirPlay,
    ]
  ) -> Result<Void, Error> {
    do {
      var options = options
      let session = RTCAudioSession.sharedInstance()
      session.lockForConfiguration()
      defer {
        session.unlockForConfiguration()
      }
      // 音声出力経路のリセットを行います。
      // RTCAudioSession.overrideOutputAudioPort はカテゴリが playAndRecord の場合のみ有効なため
      // カテゴリ遷移前のこの状態でリセットを行います。
      if shouldResetPortOverride(for: mode)
        && session.category == AVAudioSession.Category.playAndRecord.rawValue
      {
        try session.overrideOutputAudioPort(.none)
      }
      switch mode {
      case .default(let category, let output):
        if output == .speaker {
          options = [options, .defaultToSpeaker]
        }
        try session.setCategory(category, with: options)
        try session.setMode(.default)
      case .videoChat:
        try session.setCategory(.playAndRecord, with: options)
        try session.setMode(.videoChat)
      case .voiceChat(let output):
        if output == .speaker {
          options = [options, .defaultToSpeaker]
        }
        try session.setCategory(.playAndRecord, with: options)
        try session.setMode(.voiceChat)
        try session.overrideOutputAudioPort(output.portOverride)
      }
      return .success(())
    } catch {
      return .failure(error)
    }
  }

  // setAudioMode にて音声入力経路のリセットを行うか判定します
  private func shouldResetPortOverride(for mode: AudioMode) -> Bool {
    switch mode {
    case .default(_, let output):
      return output == .default
    case .videoChat:
      return false
    case .voiceChat(let output):
      return output == .default
    }
  }

  // MARK: - libwebrtc のログ出力

  /// libwebrtc のログレベルを指定します。
  ///
  /// 指定したレベル以上のログを、時刻とレベルを付けた形式で標準出力へ出力します。
  /// SDK の WebRTC ログ出力の既定レベルは `.none` で、libwebrtc のログを出力しません。
  /// 呼び出し後もログレベルを変更できます。libwebrtc の標準エラー出力は `debugSeverity` の
  /// 既定値に従います。
  ///
  /// libwebrtc のログ出力は `RTCInitializeLogging(_:)` でプロセスで 1 回だけ初期化されます。
  /// SDK は、このメソッドの呼び出しまたは `Sora` の生成のうち、先に行われた操作で初期化します。
  /// すでにログが初期化されている場合 (同じプロセス内で WebRTC を利用する他のコードが
  /// `RTCInitializeLogging(_:)` を呼んだ場合や、WebRTC が既にログを出力した場合) は、SDK からは
  /// libwebrtc のログを出力できません。
  /// この場合は SDK の `Logger` に警告を出力します。`Sora` の生成経路では、この警告は初期化完了後に
  /// 非同期で出力します。`Sora.setWebRTCLogLevel(_:)` の経路では同期で出力します。SDK が先に
  /// 初期化した場合は、同じプロセス内で WebRTC を利用する他のコードが後から
  /// `RTCInitializeLogging(_:)` を呼んでも、そのログ設定は反映されません。
  ///
  /// `Sora.finish()` は SDK の WebRTC ログ出力を停止しますが、WebRTC 全体のログ設定は元に戻せません。
  ///
  /// `finish()` の後は `preconditionFailure` になります。
  public static func setWebRTCLogLevel(_ severity: RTCLoggingSeverity) {
    // finish() とログの初期化・severity 設定を同じ排他区間で判定するため、登録を保持してから設定する。
    switch SoraLifecycleOwner.shared.beginRegistration() {
    case .finished:
      preconditionFailure("Sora.setWebRTCLogLevel(_:) must not be called after Sora.finish()")
    case .registered(let registration):
      defer { registration.end() }
      // Sora の生成より先に呼ばれる経路でもログを初期化できるよう、severity の設定より先に
      // ログの初期化を試みる。
      SoraLoggerOwner.shared.initializeLoggingIfNeeded()
      SoraLoggerOwner.shared.setSeverity(severity)
      // 警告の出力中も登録を保持し、Sora.finish() が setWebRTCLogLevel の実行中として
      // preconditionFailure になる契約を維持する。
      SoraLoggerOwner.shared.warnInitializationFailureIfNeeded()
    }
  }
}

/// `Sora` インスタンスの可変 state (mediaChannels と audio session delegate) を保持する owner です。
///
/// `mediaChannels` の読み書きと delegate の登録状態は `lock` で排他します。`@unchecked Sendable`
/// としているのは、`lock` で保護した可変状態を checked `Sendable` では証明できないことと、
/// 非 `Sendable` な `MediaChannel` と `SoraRTCAudioSessionDelegateAdapter` を保持するためです。
/// delegate の登録は `init` で行い、解除は `detachAudioSessionDelegate()` で行います。
/// `Sora.deinit` は購読を終端する前にこの owner の delegate を解除します。解除は in-flight の
/// callback を待たないため、解除と同時に実行中の callback が利用者 handler を呼ぶことはあります。
final class SoraInstanceStateOwner: @unchecked Sendable {
  private let lock = NSLock()
  private var _mediaChannels: [MediaChannel] = []
  private var audioSessionDelegateAttached = true
  let audioSessionDelegateAdapter: SoraRTCAudioSessionDelegateAdapter

  init(handlers: SoraHandlers, publisher: SoraEventPublisher) {
    // adapter は Sora を強参照できないため、Sora.publishEvent ではなく publisher を直接使う。
    audioSessionDelegateAdapter = SoraRTCAudioSessionDelegateAdapter {
      session, reason, previousRoute in
      handlers.onChangeAudioRoute?(session, reason, previousRoute)
      publisher.publish(
        SoraEvent(
          kind: .audioRouteChanged,
          audioRoute: SoraAudioRouteEvent(reason: reason, previousRoute: previousRoute)))
    }
    RTCAudioSession.sharedInstance().add(audioSessionDelegateAdapter)
  }

  deinit {
    detachAudioSessionDelegate()
  }

  /// audio session delegate の登録を解除します。解除は 1 回だけ有効です。
  func detachAudioSessionDelegate() {
    lock.lock()
    let attached = audioSessionDelegateAttached
    audioSessionDelegateAttached = false
    lock.unlock()
    guard attached else {
      return
    }
    RTCAudioSession.sharedInstance().remove(audioSessionDelegateAdapter)
  }

  /// 接続中のメディアチャネルのリストです。
  var mediaChannels: [MediaChannel] {
    lock.lock()
    defer { lock.unlock() }
    return _mediaChannels
  }

  /// 管理対象へ追加し、新しく追加された場合だけ true を返します。
  func add(mediaChannel: MediaChannel) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if _mediaChannels.contains(mediaChannel) {
      return false
    }
    _mediaChannels.append(mediaChannel)
    return true
  }

  /// 管理対象から除去し、実際に除去した場合だけ true を返します。
  func remove(mediaChannel: MediaChannel) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard let index = _mediaChannels.firstIndex(of: mediaChannel) else {
      return false
    }
    _mediaChannels.remove(at: index)
    return true
  }
}

/// SDK 全体の lifecycle 状態 (生成・接続・ログレベル設定の登録数、finish 済みか) を保持する owner です。
///
/// cleanup (`RTCShutdownInternalTracer()` / `RTCCleanupSSL()`) は実行しません。`Sora.finish()` が
/// `beginFinish()` の結果を確認してから cleanup を実行します。`@unchecked Sendable` としているのは、
/// `lock` で保護した可変状態 (`registrations` / `nextRegistrationID` / `isFinished`) を checked
/// `Sendable` では証明できないためです。可変状態はすべて `lock` で排他します。
final class SoraLifecycleOwner: @unchecked Sendable {
  /// 生成・接続・ログレベル設定の登録結果です。
  enum RegistrationResult {
    /// 登録できた。解除は `SoraLifecycleRegistration.end()` で行う。
    case registered(SoraLifecycleRegistration)
    /// すでに finish 済みで登録できない。
    case finished
  }

  /// finish の開始結果です。
  enum FinishResult {
    /// cleanup を実行してよい。
    case proceed
    /// 生成・接続・ログレベル設定の登録が残っているため cleanup できない。
    /// - parameter registrationCount: 判定時点の登録数
    case busy(registrationCount: Int)
    /// すでに finish 済み。
    case alreadyFinished
  }

  /// process-wide な owner です。
  static let shared = SoraLifecycleOwner()

  private let lock = NSLock()
  private var registrations: Set<Int> = []
  private var nextRegistrationID = 0
  private var isFinished = false

  /// 初期化します。テストから独立した owner を作るために internal にしています。
  init() {}

  /// 生成・接続・ログレベル設定を登録します。
  func beginRegistration() -> RegistrationResult {
    lock.lock()
    defer { lock.unlock() }
    guard !isFinished else {
      return .finished
    }
    nextRegistrationID += 1
    registrations.insert(nextRegistrationID)
    return .registered(SoraLifecycleRegistration(owner: self, id: nextRegistrationID))
  }

  /// 登録を解除します。同じ ID の解除は 1 回だけ有効で、2 回目以降は何もしません。
  fileprivate func endRegistration(id: Int) {
    lock.lock()
    registrations.remove(id)
    lock.unlock()
  }

  /// finish を開始できるか確認し、できる場合は終了状態にします。
  func beginFinish() -> FinishResult {
    lock.lock()
    defer { lock.unlock() }
    if isFinished {
      return .alreadyFinished
    }
    guard registrations.isEmpty else {
      return .busy(registrationCount: registrations.count)
    }
    isFinished = true
    return .proceed
  }

  #if DEBUG
    /// 現在の登録数です。テストから登録の解除を確認するために internal にしています。
    var registrationCount: Int {
      lock.lock()
      defer { lock.unlock() }
      return registrations.count
    }
  #endif

}

/// 1 回だけ解除できる lifecycle の登録です。
///
/// 参照がすべてなくなった時点でも `deinit` から解除します。解除を忘れた登録が残ると
/// `Sora.finish()` が永久に `.busy` になるため、保持者の寿命に解除を紐付けます。
final class SoraLifecycleRegistration {
  private let lock = NSLock()
  private var ended = false
  private let owner: SoraLifecycleOwner
  private let id: Int

  fileprivate init(owner: SoraLifecycleOwner, id: Int) {
    self.owner = owner
    self.id = id
  }

  deinit {
    end()
  }

  /// 登録を解除します。2 回目以降は何もしません。
  func end() {
    lock.lock()
    let alreadyEnded = ended
    ended = true
    lock.unlock()
    guard !alreadyEnded else {
      return
    }
    owner.endRegistration(id: id)
  }
}

/// libwebrtc のログ出力先を process-wide に管理する owner です。
///
/// `RTCLoggingConfig` のログ出力先は `RTCInitializeLogging(_:)` でプロセスで 1 回だけ登録でき、
/// 登録した handler は解除できません。また `RTCLoggingConfig` の `minSeverity` は初期化時に
/// 固定されるため、ログ出力先にはすべてのログを受け取る設定で登録し、現在の severity で SDK 側で
/// 絞り込みます。
///
/// ログ出力先の handler はログを出したスレッドで同期的に呼ばれます。libwebrtc はログ出力先の呼び出しを
/// 同期化しません。handler は登録時の generation を保持し、`stop()` で進めた現在の generation と
/// 一致しない場合や、メッセージが現在の severity より詳細な場合は出力しません。出力の最終確認と
/// `print` は `outputLock` で直列化し、`stop()` は `outputLock` を取得してから generation を
/// 進めるため、`stop()` の完了後に古いログが出力されることはありません。
///
/// lock の責務は次のとおりです。
/// - `initializationLock`: `RTCInitializeLogging(_:)` の呼び出し、`initializationAttempted`、
///   `initializationWarningPending` の排他
/// - `stateLock`: `severity` と `generation` の排他
/// - `outputLock`: ログ出力先の出力の最終確認と `print`、`stop()` / `setSeverity(_:)` の排他
///
/// lock の取得順は `initializationLock` → `stateLock`、`outputLock` → `stateLock` です。
/// `initializationLock` を保持したまま `RTCInitializeLogging(_:)` や `config.addSink` を呼び、
/// その処理中にログ出力先の handler が呼ばれた場合は `initializationLock` → `outputLock` →
/// `stateLock` の順で取得します。`outputLock` を保持したまま `initializationLock` を取得する経路は
/// ありません。`stateLock` は単独で取得するか、`initializationLock` または `outputLock` を保持した
/// 状態で取得します。`stateLock` を保持したまま他の lock を取得しません。
///
/// `static let shared` とログ出力先の handler は任意のスレッドからアクセスするため `Sendable` が
/// 必要です。可変状態は lock で保護していますが、コンパイラはその保護を checked `Sendable` と
/// して検証できないため `@unchecked Sendable` としています。
final class SoraLoggerOwner: @unchecked Sendable {
  /// process-wide な owner です。
  static let shared = SoraLoggerOwner(isProcessWide: true)

  /// 日時整形に使う共有 formatter です。
  ///
  /// `NSDateFormatter` のヘッダ (`NSDateFormatter.h`) には `NS_SWIFT_SENDABLE` と
  /// "On iOS 7 and later `NSDateFormatter` is thread safe" が記載されており、`DateFormatter` は
  /// `Sendable` として公開されています。初期化後に `dateFormat` を変更しないため、複数のスレッドから
  /// 同時に `string(from:)` を呼んでもかまいません。
  private static let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return formatter
  }()

  /// process-wide の owner かどうかです。テスト用の owner はログを初期化しません。
  private let isProcessWide: Bool

  private let initializationLock = NSLock()
  private let stateLock = NSLock()
  private let outputLock = NSLock()
  /// `RTCInitializeLogging(_:)` を呼び出したかどうかです。
  private var initializationAttempted = false
  /// ログがすでに初期化されていた場合の警告が未出力かどうかです。
  private var initializationWarningPending = false
  private var severity: RTCLoggingSeverity = .none
  private var generation = 0

  #if DEBUG
    /// テスト用の独立した owner を生成します。
    ///
    /// process-wide のログ初期化とログ出力先の登録は行いません。
    init() {
      isProcessWide = false
    }
  #endif

  /// process-wide の owner を生成します。
  private init(isProcessWide: Bool) {
    self.isProcessWide = isProcessWide
  }

  /// process-wide の WebRTC ログを初期化します。
  ///
  /// `RTCInitializeLogging(_:)` はプロセスで 1 回だけ有効です。すでにログが初期化されている場合
  /// (同じプロセス内で WebRTC を利用する他のコードが `RTCInitializeLogging(_:)` を呼んだ場合や、
  /// WebRTC が既にログを出力した場合) は戻り値が `false` になるため、SDK からはログを出力できない
  /// 旨の警告を後から出力できるよう保留し、以降も初期化を試みません。警告は
  /// `warnInitializationFailureIfNeeded()` が `Sora` の static 初期化の外から出力します。
  ///
  /// `RTCInitializeLogging(_:)` の呼び出しは `initializationLock` で排他します。
  /// `initializationLock` を保持したまま `currentGeneration()` で `stateLock` を取得しますが、
  /// `RTCInitializeLogging(_:)` と `config.addSink` はログ出力先の handler が取る `stateLock` や
  /// `outputLock` を保持せずに呼びます。`RTCInitializeLogging(_:)` や `config.addSink` の処理中に
  /// ログが出力されても、ログ出力先の handler が lock を待って deadlock しないようにするためです。
  func initializeLoggingIfNeeded() {
    guard isProcessWide else {
      return
    }
    initializationLock.lock()
    defer { initializationLock.unlock() }
    guard !initializationAttempted else {
      return
    }
    initializationAttempted = true
    let config = RTCLoggingConfig()
    // ログ出力先にはすべてのログを渡し、出力するかどうかは現在の severity で判定する。
    config.minSeverity = .verbose
    config.logThreads = false
    config.logTimestamps = false
    // debugSeverity は変更しない。libwebrtc の標準エラー出力への出力閾値であり、SDK の既定 severity
    // (.none) とは別の値である。release ビルドの WebRTC の既定値 (none) を維持する。
    let registrationGeneration = currentGeneration()
    config.addSink { [weak owner = SoraLoggerOwner.shared] message, severity in
      owner?.emit(message: message, severity: severity, generation: registrationGeneration)
    }
    if !RTCInitializeLogging(config) {
      initializationWarningPending = true
    }
  }

  /// 初回の初期化試行でログがすでに初期化されていた場合に、警告を 1 回だけ出力します。
  ///
  /// `Logger` の利用者 handler を `Sora` の static 初期化中に同期実行すると、handler が
  /// `Sora.shared` や `Sora()` を参照した場合に static 初期化へ再入して deadlock します。
  /// このメソッドは `Sora` の static 初期化の外 (`Sora` の生成処理の末尾でスケジュールした
  /// 非同期処理か、`Sora.setWebRTCLogLevel(_:)` の lifecycle 登録中) から呼びます。
  func warnInitializationFailureIfNeeded() {
    initializationLock.lock()
    let pending = initializationWarningPending
    initializationWarningPending = false
    initializationLock.unlock()
    guard pending else {
      return
    }
    Logger.warn(
      type: .sora,
      message: "failed to initialize WebRTC logging: logging is already initialized")
  }

  /// ログの閾値を設定します。
  ///
  /// generation は進めません。generation を進めるのはログ出力先の登録を無効化する `stop()` だけです。
  /// 出力の最終確認と `print` は `outputLock` で直列化するため、このメソッドは実行中の出力が
  /// 完了してから severity を更新します。このメソッドの完了後は新しい severity でログが
  /// 絞り込まれます。
  func setSeverity(_ severity: RTCLoggingSeverity) {
    outputLock.lock()
    defer { outputLock.unlock() }
    stateLock.lock()
    self.severity = severity
    stateLock.unlock()
  }

  /// SDK のログ出力先からの出力を停止します。
  ///
  /// `RTCLoggingConfig` のログ出力先は解除できないため、generation を進めます。登録時の generation を
  /// 持つ handler は、停止後に届いたメッセージを generation の不一致で出力しません。
  /// `outputLock` を取得してから generation を進めるため、`stop()` は実行中の `print` の完了を
  /// 待ち、`stop()` の完了後に古いログが出力されることはありません。
  func stop() {
    outputLock.lock()
    defer { outputLock.unlock() }
    stateLock.lock()
    generation += 1
    stateLock.unlock()
  }

  /// 指定した generation と severity のログを出力してよいかを返します。
  ///
  /// generation が現在の値と一致し、現在の severity とメッセージの severity がともに `.none` ではなく、
  /// メッセージの severity が現在の severity 以上の場合だけ `true` を返します。
  func shouldEmit(generation: Int, severity messageSeverity: RTCLoggingSeverity) -> Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    guard self.generation == generation else {
      return false
    }
    guard severity != .none, messageSeverity != .none else {
      return false
    }
    return messageSeverity.rawValue >= severity.rawValue
  }

  /// ログ出力先の handler から受け取ったログを 1 件出力します。
  ///
  /// 出力対象外のログで `outputLock` を取らないよう、先に `stateLock` だけで判定します。
  /// 出力する場合は日時とログ行を整形してから `outputLock` を取得し、`stateLock` で generation と
  /// severity を再確認して `print` します。
  private func emit(message: String, severity: RTCLoggingSeverity, generation: Int) {
    guard shouldEmit(generation: generation, severity: severity) else {
      return
    }
    let severityName: String
    switch severity {
    case .info:
      severityName = "INFO"
    case .verbose:
      severityName = "VERBOSE"
    case .warning:
      severityName = "WARNING"
    case .error:
      severityName = "ERROR"
    case .none:
      return
    @unknown default:
      return
    }
    let timestamp = Date()
    let line =
      "\(Self.dateFormatter.string(from: timestamp)) libwebrtc \(severityName): \(message.trimmingCharacters(in: .whitespacesAndNewlines))"
    outputLock.lock()
    defer { outputLock.unlock() }
    guard shouldEmit(generation: generation, severity: severity) else {
      return
    }
    print(line)
  }

  /// 現在の generation を返します。
  private func currentGeneration() -> Int {
    stateLock.lock()
    defer { stateLock.unlock() }
    return generation
  }

  #if DEBUG
    /// 現在の generation です。テストから参照するために internal にしています。
    var currentGenerationForTesting: Int {
      currentGeneration()
    }
  #endif
}

/// 設定エラー通知の接続 handler を並行処理境界へ渡すための、用途限定の内部ラッパーです。
///
/// `@unchecked Sendable` を認める根拠は、次の 3 条件をすべて満たすことです。
/// - 可変状態を持たず、保持する handler は `init` で確定した `let` であること
/// - 変更前から handler を渡していた `DispatchQueue.global()` の block を包み直すだけで、
///   配送先・通知順序・呼び出し回数を変えず、別系統の境界へ新たに渡さないこと
/// - 保持するのは handler の closure だけで、SDK 内部の参照型を新たに保持しないこと
///
/// 生成は `Sora.connect` の設定エラー経路の 1 箇所だけで、1 つの block へ 1 回だけ渡して
/// 1 回だけ実行する使用契約です (型では強制されません)。`Sendable` にするのはこの入れ物だけで、
/// handler とその捕捉状態を `Sendable` にはしません。捕捉状態の所有と同期は、呼び出しスレッドを
/// 保証しない既存の挙動の下で利用者の責務です。実行スレッドの同一性・直列性も契約にしません。
private final class ConnectErrorHandlerBox: @unchecked Sendable {
  private let handler: (MediaChannel?, (any Error)?) -> Void

  init(_ handler: @escaping (MediaChannel?, (any Error)?) -> Void) {
    self.handler = handler
  }

  func callAsFunction(_ mediaChannel: MediaChannel?, _ error: (any Error)?) {
    handler(mediaChannel, error)
  }
}

/// サーバーへの接続試行中の状態を表します。
/// `cancel()` で接続をキャンセル可能です。
public final class ConnectionTask {
  /// 接続状態を表します。
  ///
  /// 公開 API であるため、利用者が switch で全ケースを網羅している場合に備えて
  /// ケースは追加しない。内部でキャンセル処理中の `cancelRequested` 状態を
  /// 持つ場合も、外部からは `.canceled` として観測される。
  public enum State: Sendable {
    /// 接続試行中
    case connecting

    /// 接続試行が終端した。成功・接続失敗・切断を区別しない
    case completed

    /// キャンセル済み
    case canceled
  }

  /// 内部の状態遷移を表します。
  /// `cancelRequested` (キャンセル要求を受領し、キャンセル処理中) を公開 enum から
  /// 分離するために、公開 `State` とは別に管理する。
  private enum InternalState {
    case connecting
    case cancelRequested
    case completed
    case canceled
  }

  private let stateLock = NSLock()
  private weak var _peerChannel: PeerChannel?
  private var _internalState: InternalState

  /// 接続状態
  public var state: State {
    stateLock.lock()
    defer { stateLock.unlock() }
    switch _internalState {
    case .connecting:
      return .connecting
    case .cancelRequested:
      return .canceled
    case .completed:
      return .completed
    case .canceled:
      return .canceled
    }
  }

  init() {
    _internalState = .connecting
  }

  /// 接続処理を開始するために PeerChannel を設定します。
  /// キャンセル要求済みの場合は false を返し、呼び出し元は接続処理を開始してはいけません。
  func attach(peerChannel: PeerChannel) -> Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    guard _internalState == .connecting else {
      return false
    }
    _peerChannel = peerChannel
    return true
  }

  /// キャンセル要求を受領済みかどうかの確認を伴わず、キャンセル状態を確定させます。
  /// `attach` が false を返した場合、または `cancel()` が peerChannel を切断した場合に、
  /// 呼び出し元がキャンセルとして終端するために使います。
  func markCanceled() {
    stateLock.lock()
    defer { stateLock.unlock() }
    if _internalState == .cancelRequested {
      _internalState = .canceled
    }
  }

  /// 接続試行をキャンセルします。
  /// すでに接続済みであれば何もしません。
  public func cancel() {
    // peerChannel の取得はロック下で行い、disconnect の呼び出しはロックの外で行う。
    // ロックを保持したまま disconnect を呼ぶと、切断時の callback から complete() や
    // cancel() が再入した場合に deadlock するためである。
    let peerChannel: PeerChannel?
    var requestedCancellation = false
    stateLock.lock()
    if _internalState == .connecting {
      _internalState = .cancelRequested
      peerChannel = _peerChannel
      requestedCancellation = true
    } else {
      peerChannel = nil
    }
    stateLock.unlock()

    // ログは排他区間の外で出す。ロックを保持したまま Logger を呼ぶと、利用者の
    // onOutputHandler が ConnectionTask.state を読む経路で deadlock する。
    if requestedCancellation {
      Logger.debug(type: .mediaChannel, message: "connection task cancelled")
    }

    if let peerChannel {
      // reason: .user としているため、 cancel は SDK 内部で使用してはならない
      peerChannel.disconnect(error: SoraError.connectionCancelled, reason: .user)
    }
    // peerChannel の有無にかかわらず、キャンセル要求を必ず確定させる。
    // (peerChannel が nil の場合は disconnect が行われないため、ここで確定しないと
    // attach の呼び出し元が markCanceled() を呼ぶまで .cancelRequested のまま残る)
    markCanceled()
  }

  /// 接続試行中であれば完了状態へ遷移し、遷移できたかを返します。
  ///
  /// 接続成功と `cancel()` が競合した場合に、どちらが先に終端状態を確定したかを
  /// 呼び出し元が判断できるようにするための操作です。
  /// ログは排他区間の外で出すため本メソッドでは出力せず、遷移できたかを返します。
  @discardableResult
  func tryComplete() -> Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    guard _internalState == .connecting else {
      return false
    }
    _internalState = .completed
    return true
  }

  /// 接続試行中であれば完了状態へ遷移し、遷移できたかを返します。
  /// ログは排他区間の外で出すため、呼び出し元が戻り値を確認して出力します。
  @discardableResult
  func complete() -> Bool {
    tryComplete()
  }
}

// RTCAudioSessionDelegate を実装し、audioSessionDidChangeRoute イベントを受けて、
// handlers.onChangeAudioRoute を呼び出す中継クラスです。
//
// オーディオ経路変更通知の流れ
// 1. オーディオ経路の変更を RTCAudioSession::handleRouteChangeNotification で AVAudioSessionRouteChangeNotification で受信
// 2. RTCAudioSession::notifyDidChangeRouteWithReason で audioSessionDidChangeRoute:reason:previousRoute: が呼ばれる
// 3. SoraRTCAudioSessionDelegateAdapter(本クラス) の audioSessionDidChangeRoute で通知を受ける
// 4. onChangeAudioRoute と SoraEventKind.audioRouteChanged の購読者へ通知する
final class SoraRTCAudioSessionDelegateAdapter: NSObject, RTCAudioSessionDelegate {
  private let onChangeAudioRoute:
    (
      RTCAudioSession, AVAudioSession.RouteChangeReason, AVAudioSessionRouteDescription
    ) -> Void

  init(
    onChangeAudioRoute:
      @escaping (
        RTCAudioSession, AVAudioSession.RouteChangeReason, AVAudioSessionRouteDescription
      ) -> Void
  ) {
    self.onChangeAudioRoute = onChangeAudioRoute
  }

  func audioSessionDidChangeRoute(
    _ session: RTCAudioSession,
    reason: AVAudioSession.RouteChangeReason,
    previousRoute: AVAudioSessionRouteDescription
  ) {
    switch reason {
    case .unknown, .newDeviceAvailable, .oldDeviceUnavailable, .categoryChange, .override,
      .wakeFromSleep, .noSuitableRouteForCategory:
      onChangeAudioRoute(session, reason, previousRoute)
    case .routeConfigurationChange:
      // WebRTC 側でも routeConfigurationChange を無視しているため、ここでも無視します
      break
    @unknown default:
      onChangeAudioRoute(session, reason, previousRoute)
    }
  }
}
