# 変更履歴

- CHANGE
  - 下位互換のない変更
- ADD
  - 下位互換がある追加
- UPDATE
  - 下位互換がある変更
- FIX
  - バグ修正

## develop

- [CHANGE] `Sora.finish()` の呼び出し条件を明示し、条件を満たさない呼び出しを `preconditionFailure` にする
  - 接続中・接続試行中、`Sora` の生成中、`setWebRTCLogLevel(_:)` の実行中は cleanup を実行せずに停止する
  - `disconnect()` は非同期のため、すべての接続で切断処理が終わり接続の登録が解除されるまで待つ必要がある (各接続の `onDisconnect` を待つのが確実)
  - `finish()` は SDK の WebRTC ログ出力を停止してから cleanup を実行する (WebRTC 全体のログ設定は元に戻せない)
  - `finish()` の 2 回目以降の呼び出しは何もしない
  - `finish()` の後は `Sora` の生成 (`Sora.shared` の初回アクセスを含む)、`connect(configuration:webRTCConfiguration:handler:)`、`setWebRTCLogLevel(_:)` を呼ぶと停止する
  - `Sora.finish()` を明示的に呼んで SDK の終了処理を行っているアプリは、すべての接続の完了を待ち、`finish()` 後に `Sora` を再利用しないよう対応が必要
  - @t-miya
- [CHANGE] `CameraVideoCapturer.flip(_:completionHandler:)` が front / back 以外のカメラでエラーを返すようにする
  - 外部カメラなど `AVCaptureDevice.position` が `.unspecified` の capturer が対象
  - iOS / iPadOS の内蔵カメラ (`.front` / `.back`) の flip には影響しない
  - @t-miya
- [ADD] 送信するカメラ映像の出力サイズと contain / cover の指定に対応する
  - `CameraSettings.width` / `CameraSettings.height` を追加してカメラ映像の出力サイズを指定できるようにする
  - `CameraSettings.fitMode` を追加する
    - `CameraSettings.FitMode` の `.contain` / `.cover` を指定できる
    - `.contain` は映像全体を収めて余白を黒で埋め、`.cover` は出力サイズいっぱいに拡大してはみ出した部分を切り取る
  - 変換の計算と画素処理の実装は `CameraVideoFit.swift` と `CameraVideoPixelBuffer.swift` に分ける
  - @t-miya
- [ADD] 切断クリーンアップのタイムアウト (`Configuration.disconnectCleanupTimeout`) と `SoraError.disconnectCleanupTimeout` を追加する
  - 切断要求が SDK 内部の切断処理に引き渡されないまま既定 30 秒を超えた場合に強制切断し、`onDisconnect` に `.error(SoraError.disconnectCleanupTimeout(original:))` を通知する
  - 接続試行中にタイムアウトした場合は `onConnect` にも同じエラーを通知する
  - 0 以下は無効 (デバッグ用途のみ、非推奨)
  - タイムアウトの判定は、切断要求が SDK 内部の切断処理に引き渡されるまでの待ち時間だけを対象とし、MediaChannel の切断準備・カメラ停止・WebSocket のクローズ完了は待たない (通知は切断準備とカメラ停止の完了後)
  - `Configuration.disconnectCleanupTimeout` は既定値を追加するだけで既存コードの変更は不要だが、`SoraError` を網羅 switch している利用者は `default` の追加が必要
  - @t-miya
- [ADD] ICE candidate の収集失敗時に url / errorCode / errorText / address / port をデバッグログに出力する
  - 既定のログレベル (`info`) では出力されない
  - @t-miya
- [ADD] iPadOS 17.0 以降の USB-C 搭載 iPad で USB 接続の外部カメラ (UVC) を映像入力として選択できるようにする
  - `CameraVideoCapturer.devices` に外部カメラを含め、`CameraSettings.deviceID` に `AVCaptureDevice.uniqueID` を指定して接続できるようにする
  - `deviceID` は `position` より優先し、接続時のカメラ起動と、保存済み capturer がない `setVideoHardMute(false)` の開始で使う
  - `deviceID` を指定しない場合の front / back の接続挙動は変えない
  - @t-miya
- [UPDATE] libwebrtc を m160.8195.0.1 に更新する
  - libwebrtc のログ出力 API の変更に伴い、ログ初期化は `RTCInitializeLogging(_:)` の初回呼び出しのみが有効になる
    - 既存のアプリの `Sora.setWebRTCLogLevel(_:)` 呼び出しは変更不要。また、SDK が出力する libwebrtc ログの形式は変わらない
    - libwebrtc 側で削除された `RTCCallbackLogger` や `RTCSetMinDebugLogLevel()` をアプリが直接利用している場合は、代替として `RTCLoggingConfig` と `RTCInitializeLogging(_:)` へ移行する必要がある
  - 映像エンコード完了コールバックの返却後のパケット化処理が network thread 上で非同期に実行されるようになる
    - H.265 の送信では、エンコード結果のバッファがパケット化の完了まで有効である必要があるため、 m160.8195.0.1 にはバッファの所有権の修正が含まれている
  - @t-miya
- [UPDATE] ステレオ設定の維持だけのために保持していた未接続の PeerConnection を削除する
  - m150.7871.3.3 より ADM が Init のたびにステレオ設定を適用するようになっている
  - @t-miya
- [UPDATE] 送信シグナリングメッセージを書き換え可能な内部ハンドラ `onSend` を削除する
  - SDK 独自のハンドラであり、利用されていなかったため削除する
  - @t-miya
- [UPDATE] `Sora` と `SoraHandlers` を `Sendable` に対応させ、handler の読み書きを排他する
  - `Sora` の `@unchecked Sendable` を除去し、可変状態を SDK 内部の owner / storage に移す
  - `SoraHandlers` の 5 つの handler property の get / set を `NSLock` で排他し、callback は配送のたびに handler の snapshot を取得して 1 回だけ呼ぶ
  - SDK の WebRTC ログ出力を lock で排他し、停止後に届く古いログを出力しない
  - `SoraHandlers` に `Sendable` 準拠を追加したため、利用側で独自に追加していた `Sendable` 準拠がある場合は削除が必要 (重複適合はコンパイルエラーになる)
  - @t-miya
- [UPDATE] `DeviceInfo.current` の `nonisolated(unsafe)` を除去し、読み書きを `NSLock` で保護する
  - 初期 snapshot は storage の lock の外で生成し、未設定の場合のみ lock 下で publish する
  - storage の lock を保持したまま main queue を待たないため、同時初回取得で storage lock に起因する deadlock は起きない
  - main thread を塞いだ状態から background thread が初回取得する呼び出し側の待ちは SDK では防げない
  - 公開 API のシグネチャと environment の文字列表現は変わらない
  - @t-miya
- [FIX] `Logger` の出力 handler が `Sora` を参照すると、`Sora` の初期化中に再入して deadlock またはクラッシュする問題を修正する
  - `Sora` の生成経路では、初期化完了ログと WebRTC ログ初期化失敗の警告を非同期で出力するようになる
  - @t-miya
- [FIX] `MediaChannel` の接続人数の読み書きを NSLock で保護する
  - `type: notify` の受信スレッド (WebSocket / DataChannel) と利用者の読み出しスレッドの間、および受信スレッド同士でデータ競合しないようにする
  - 公開 API のソース互換 (名前・型・アクセスレベル) と利用者の挙動は変わらない
  - @t-miya
- [FIX] `LogType.signaling` のログがどの `Logger.Group` にも含まれず出力されない問題を修正する
  - `Logger.Group.channels` が出力対象とするログの種別に `.signaling` を追加し、既定値 (`level = .info`、`groups = [.channels, .user]`) でも `Signaling.swift` の異常系ログが出力されるようにする
  - notify の `data` を解釈できなかったときのログは、JSON に戻せるときは JSON 形式で出力してマスク対象キーの文字列値を伏せ、戻せないときはデータ本体を出力しない
  - マスクの対象は `Logger` のマスク対象キーの文字列値のみで、それ以外の値は平文で出力される (既存のマスクの方針と同じ)
  - 公開 API のソース互換 (名前・型・アクセスレベル) は変わらず、出力されるログが増える
  - @t-miya
- [FIX] `RTCPeerConnectionState` の状態遷移のデバッグログが case 名ではなく raw 表現で出力される問題を修正する
  - `WebRTCEnumDescription` に `peerConnectionState(_:)` を追加し、`peer connection state: connected` のように case 名を出力する
  - 未知の raw value は `"unknown(<rawValue>)"` で出力する
  - 対象は `Logger.debug` で出力するデバッグログ (type: `.peerChannel`) のみで、ログの種別・レベル・出力箇所は変わらず、公開 API のソース互換 (名前・型・アクセスレベル) も変わらない
  - @t-miya
- [FIX] 画面キャプチャの停止に失敗した接続が解放されると、以後の画面キャプチャを開始できなくなる問題を修正する
  - 解放時にも最後の停止を試み、それにも失敗した場合だけ recorder の所有権を放棄して隔離を残す
  - 開始処理まで進んだ開始要求ごとに、残った recorder の停止を 1 回だけ試み、録画が停止していることを確認できた場合だけ隔離を解除して開始する
  - 前の接続が残した recorder を停止するときは、開始要求の時点でホストアプリが開始していた録画を停止することがある
  - 解放直後は前の接続の後始末が終わるまで開始が別の接続の使用中として失敗することがある。その場合は開始を再試行する
  - @t-miya
- [FIX] `ZLibUtil.unzip` のメモリ解放の契約違反と、`bufferSize` を超える展開結果の切り詰めの見逃しを修正する
  - `allocate` で確保したバッファを成功経路でも `deallocate` で解放し、`.free` を使用しないようにする
  - 展開結果が `bufferSize` を超える場合は切り詰めたデータを成功として扱わず失敗にする
  - 解凍に失敗したときのエラーログに DataChannel の label を含める
  - 圧縮を有効にした DataChannel の成功往復・受信失敗と `ZLibUtil.unzip` の境界値・zlib 形式のテストを追加する
  - @t-miya
- [FIX] DeviceInfo の `currentMachineName()` で sysctl の取得に失敗したときに未初期化または範囲外のメモリを読む問題を修正する
  - 1 回目と 2 回目の `sysctlbyname` の戻り値と、取得した長さを確認し、失敗した場合は空文字を返す
  - 取得に失敗した場合は原因を追えるよう警告ログを出力する
  - NUL 終端を確認してから文字列へ変換し、確保したバッファは失敗経路でも解放する
  - sysctl name を引数に取る内部ヘルパーを追加し、存在しない sysctl name、埋め込み NUL を含む name、NUL 終端されない値を返す `hw.cputype` のテストと、戻り値、長さ、容量の判定のテストを追加する
  - @t-miya

### misc

- [ADD] E2E テストの切断検証に `SoraCloseEvent` の理由と `MediaChannel.state` の確認を追加する
  - `E2ETestBase.disconnectAndVerify` で `.ok(code: 1000, reason: "NO-ERROR")` の reason と、切断後の `MediaChannel.state == .disconnected` も確認する
  - async テスト用の同等ヘルパーも同じ検証にそろえる
  - @t-miya
- [UPDATE] `Sora` target で strict memory safety mode を有効にする
  - `Package.swift` の `Sora` target に `.strictMemorySafety()` を追加する
  - `Makefile` と `.github/workflows/build.yml` の `OTHER_SWIFT_FLAGS` に `-strict-memory-safety` を追加し、xcodebuild の `OTHER_SWIFT_FLAGS` による上書きで strict memory safety mode が無効にならないようにする
  - 52 件の strict memory safety 診断を解消する。unsafe な操作を `unsafe` 式や `@unsafe` で明示し、`String(format:)` などは安全な実装へ置き換える
  - 公開 API と SDK の実行時挙動は変更しない
  - @t-miya

## 2026.5.1

**リリース日**: 2026-11-06

- [FIX] プライバシーマニフェストを同梱し、Required Reason API (システム起動時刻) の利用理由を申告する
  - `Sora` ターゲットの resources に `PrivacyInfo.xcprivacy` を追加する
  - `CACurrentMediaTime()` は Apple の Required Reason API リストには含まれないが、内部で `mach_absolute_time()` を呼ぶ
  - スクリーンキャスト機能における、画面キャプチャのフレーム間隔の判定では、取得した時刻の差分から経過時間を測定している。この用途は `NSPrivacyAccessedAPICategorySystemBootTime` の理由コード `35F9.1` (経過時間の測定) に該当するため、これを宣言する
  - 公開 API と SDK の挙動は変わらない
  - プライバシーマニフェストの同梱と申告内容を検査する CI とテストを追加する
  - @t-miya

## 2026.5.0

**リリース日**: 2026-11-05

- [UPDATE] 画面キャプチャのフレーム間引きのフォールバック処理において `ProcessInfo.systemUptime` を使わないようにする
  - `CACurrentMediaTime()` に置き換える
  - @t-miya
- [UPDATE] テスト専用のダミー音声デバイスを SDK ターゲットから外す
  - 公開 API では利用していないため SDK の挙動は変わらない
  - @t-miya
- [UPDATE] libwebrtc を m156.8078.5.1 に更新する
  - 専用 worker thread が廃止され、録音の pause / resume は network thread 上で実行される (SDK の API と呼び出し経路は変わらない)
  - 受信コーデック更新時のデコーダー再利用、VP8 の破損フレーム拒否、ICE restart を伴わない renegotiation での ICE role 保持などが入る
  - @zztkm
- [FIX] `Sora.connect(configuration:webRTCConfiguration:handler:)` の `webRTCConfiguration` 引数が接続に反映されない問題を修正する
  - 引数の型を `WebRTCConfiguration?`、既定値を `nil` に変更する。非 optional の値はそのまま渡せるため、既存の呼び出し箇所のソース変更は不要
  - 引数に非 `nil` を指定した接続では `Configuration.webRTCConfiguration` を使わず、`WebRTCConfiguration` 全体を引数の値で置き換える (フィールド単位のマージはしない。`constraints` / `degradationPreference` なども引数側の値になる)。ICE サーバーや ICE トランスポートポリシーなどの WebRTC の設定を接続単位で指定できるようになる
  - 引数を指定していた接続は、これまで無視されていた値が反映されるようになる。`Configuration.webRTCConfiguration` に設定した値は使われないため、意図した設定か確認すること
  - サーバーが offer の `config` で ICE サーバーまたは ICE トランスポートポリシーを指定した場合は、既存挙動どおりサーバーの値が優先される
  - 引数を省略した接続は従来どおり `Configuration.webRTCConfiguration` を使う。`MediaChannel.configuration` は、引数を指定しても渡した `Configuration` の値を返す
  - @t-miya
- [FIX] ログと文字列表現から TURN の認証情報が漏れないようにする
  - ログのマスク対象に `username` を追加し、文字列リテラルへ埋め込まれてエスケープされた JSON でも対象キーの値をマスクする。エスケープされた形の値が 4096 文字を超える場合、値の中の引用符の直後に区切りが続く場合、終端が無い途切れたエスケープ形、値がバックスラッシュで終わる不正な JSON、値の直後が区切りでも末尾でもない不正な JSON、二重にエスケープされた JSON はマスクしない
  - `ICEServerInfo.description` は `username` と `credential` の値を伏せる。`Codable` の出力は変わらない
  - シグナリング URL の userinfo をログと redirect のエラーメッセージから除く。invalid redirect のエラーメッセージは認証情報を含まない表記に変わる
  - WebSocket の受信失敗ログは、接続先 URL を含む `NSError` の userInfo を出さず、domain / code / description を出す
  - @t-miya
- [FIX] `Configuration.mediaChannelHandlers` が接続間で共有され、初期化後に handler を差し替えられ、切断後も handler が発火しうる問題を修正する
  - 1 つの `Configuration` から複数の接続を作ると `MediaChannelHandlers` のインスタンスが共有されるため、`MediaChannel` の初期化後に `Configuration` 側で handler property を変更すると接続済みの接続の handler が差し替わっていた。また、切断済みの接続に設定した handler が、同じ `Configuration` から作った別の接続のイベントで発火しうる状態だった
  - @t-miya
- [FIX] 画面キャプチャの開始に失敗したときに ReplayKit の録画が停止されないまま残る問題を修正する
  - 開始に失敗しても SDK が `startCapture` を発行した後に録画が残っている場合は、SDK 所有として録画を停止する
  - 停止に成功するまで録画の所有権を保持し、停止に失敗した場合は隔離して以後の画面キャプチャ開始を失敗させる
  - ホストアプリが同時に `RPScreenRecorder` を使用している場合は、SDK がホストの録画を停止することがある
  - @t-miya
- [FIX] flip を 2 回した時に接続時の解像度に戻らない問題を修正する
  - 接続時の解像度を切り替え先のカメラがサポートしない場合に発生する
  - flip は接続時に設定した `CameraSettings.resolution` を基準に切り替え先の解像度を選ぶ。接続時の実フォーマットが目標解像度と異なる場合、単発の flip でも選択結果が変わり得る
  - `change()` で解像度を変更した後に flip すると、接続時の解像度が使われる
  - @voluntas
- [FIX] 画面キャプチャの停止に失敗して後始末待ちの状態で `startScreenCapture()` を呼んだときに、カメラ競合ではなく `stopScreenCapture()` による停止の再試行を案内するエラーを返すようにする
  - 開始要求のエラーが `setVideoHardMute(true)` を案内していた
  - @t-miya

### misc

- [UPDATE] Required Reason API の再導入を検出する CI 検査を追加する
  - @t-miya

## 2026.4.0

**リリース日**: 2026-10-20

- [CHANGE] `swift-tools-version` を 6.3 に上げ、Swift 6 言語モードを manifest で宣言する
  - SwiftPM 6.3 未満 (Xcode 26.6 未満) では package を解決できなくなる
  - `swiftLanguageModes: [.v6]` により、SwiftPM で取り込んだ consumer も SDK を Swift 6 言語モードで compile する。公開 API と SDK の挙動は変わらない
  - アプリ側が Swift 5 言語モードの場合はそのまま利用できる
  - @t-miya
- [CHANGE] システム要件の Xcode バージョンを 26.6+ に更新する
  - @t-miya
- [CHANGE] `RPCErrorDetail.data` の型を `Any?` から `JSONValue?` に変更する
  - `RPCErrorDetail` を `Sendable` な型とするため
  - `data` の `as? [String: Any]` のようなキャストは `always fails` の警告が出て常に `nil` になる (warnings-as-errors では build できない)。`JSONValue` の case 分岐へ書き換える
  - JSON-RPC 2.0 の `error.data` が省略された場合は `nil`、`null` の場合は `.null` になる。数値は `JSONSerialization` を経由するため `decimal` / `double` の case で復元され、小数の表記が変わる場合がある (例: `0.1` は `.decimal(0.10000000000000001)`)
  - @t-miya
- [CHANGE] WebRTC の enum 型への `CustomStringConvertible` 準拠を削除する
  - 別 module の型へ protocol 準拠を追加していた retroactive conformance の警告 (SE-0364) を解消するため
  - `RTCSignalingState` / `RTCIceConnectionState` / `RTCIceGatheringState` / `RTCDataChannelState` / `RTCDegradationPreference` / `RTCPriority` の準拠を削除する。`RTCDegradationPreference` は raw value で判定するようになり、m154 で追加された `maintainFramerateAndResolution` (値 0、削除予定の `disabled` の別名) も `"disabled"` として扱う
  - 利用者コードの `description` はコンパイルエラーになり、文字列補間と `String(describing:)` は `RTCSignalingState(rawValue: 0)` のような raw 表現に変わる (`debugPrint` や Optional / 配列を経由した場合は `__C.` 付きの表現)
  - `RTCRtpParameters.description` から `Optional(...)` が消え、未知の値は `RTCDataChannelState` も `RTCDegradationPreference` も `"unknown(<rawValue>)"` になる (`messagingError` の reason と SDK のログにも現れる)
  - @t-miya
- [CHANGE] 公開 API `Utilities.Stopwatch` を非推奨にする
  - `Stopwatch` は 1 秒ごとに経過時間を `"時:分:秒"` の文字列で handler へ通知するカウンタで、Sora SDK 固有の機能ではなく SDK 内でも利用していない。2027 年中に廃止予定であり、削除までに移行する
  - 1 秒ごとの定期実行や表示の更新には、Foundation の `Timer` を MainActor 上のタイマーとして管理する方法か、Swift の `ContinuousClock` と `Task.sleep(for:)` を組み合わせる方法へ移行する
  - 経過時間の計測だけが目的の場合は、`ContinuousClock` / `SuspendingClock` の `now` の差分 (`Duration`) へ移行する
  - 用途によって移行先が異なるため、SDK 固有の代替 timer は提供しない。単一の万能な代替があるわけではないため、用途に合う仕組みを選ぶ
  - @t-miya
- [CHANGE] 公開 API `Utilities.randomString` を非推奨にする
  - Sora SDK 固有の機能ではなく SDK 内でも利用していない汎用ユーティリティであり、次期 major version で削除予定である。削除までに移行する
  - ランダムな文字列が必要な場合は、`UUID` や標準の乱数 API (`randomElement()` / `UInt32.random(in:)` など) を利用する。出力の長さ指定と文字集合 (紛らわしい `l` / `I` / `O` を除く英数字 59 文字) は変わるため、同じ出力が必要な場合は文字集合を自前で定義する
  - 用途によって移行先が異なるため、SDK 固有の代替ユーティリティは提供しない
  - シグネチャと挙動は変わらない
  - @t-miya
- [ADD] Sendable なイベント購読 API を追加する
  - `Sora.subscribeEvents(bufferingPolicy:)` と `MediaChannel.subscribeEvents(bufferingPolicy:)` を追加する。Sendable な `SoraEvent` を `AsyncStream` で配送し、購読者ごとに独立した buffer / drop 方針 / 終端を持ち、購読の解除は他の購読者へ影響しない
  - 公開型 `SoraEvent` / `SoraEventKind` / `SoraEventError` / `SoraAudioPortSnapshot` / `SoraAudioRouteSnapshot` / `SoraAudioRouteEvent` を追加する。イベントの payload に `MediaChannel` / `MediaStream` / raw WebRTC object を含めない
  - 既存の handler API と callback の型・配送 executor・配送順序・発火回数は変わらない
  - @t-miya
- [ADD] Sendable な statistics snapshot API を追加する
  - immutable で Sendable な公開値型 `StatisticsSnapshot` / `StatisticsEntrySnapshot` と、`MediaChannel.getStatsSnapshot(handler:)` / `MediaChannel.getStatsSnapshot() async throws -> StatisticsSnapshot` を追加する
  - 統計値を `JSONValue` で保持するため、結果を actor / Task 境界へそのまま渡せる。`Statistics` (mutable class) と `getStats(handler:)` のシグネチャと挙動は変わらない
  - @t-miya
- [ADD] JSON の値を表す公開型 `JSONValue` を追加する
  - @t-miya
- [ADD] Sendable な RPC API を追加する
  - `SendableRPCMethodProtocol` (`Params: Encodable & Sendable` / `Result: Decodable & Sendable` を要求) と、応答型 `SendableRPCResponse<Result: Sendable>`、呼び出しメソッド `MediaChannel.sendableRPC(method:params:isNotificationRequest:timeout:)` を追加する。既存 `MediaChannel.rpc` とは別名のため、新旧両方の protocol へ準拠した型でも既存 `rpc` の戻り値 `RPCResponse<M.Result>?` は変わらない
  - ジェネリックな組み込みメソッド用に `SendablePutSignalingNotifyMetadata` と `SendablePutSignalingNotifyMetadataItem` を追加する
  - params と result を actor / Task 境界で安全に扱えるようにする
  - @t-miya
- [UPDATE] libwebrtc を m155.8059.4.1 に更新する
  - m155 の iOS 用 ADM で録音の pause / resume を WebRTC の worker スレッド上で実行する契約になったため、`RTCPeerConnectionFactory.run(onWorker:)` 経由で呼ぶようにする
  - @zztkm
- [UPDATE] libwebrtc を m154.8037.1.2 に更新する
  - m154 で `RTCAudioDeviceModule` のステレオ再生設定 API が、生成後に `setStereoPlayoutEnabled(_:)` で設定する方式から `init(bypassVoiceProcessing:stereoPlayoutEnabled:)` の生成時指定方式に変更されたため、ADM の生成時に `stereoPlayoutEnabled` を渡すようにする
  - m154 で追加された `RTCDegradationPreference.maintainFramerateAndResolution` に対応する
  - @zztkm
- [UPDATE] CameraVideoCapturer のカメラ状態の所有者を単一化する
  - `CameraVideoCapturer` から `@unchecked Sendable` と `nonisolated(unsafe)` を除去して `Sendable` に準拠させ、`front` / `back` / `current` / `isRunning` / `format` / `frameRate` を computed property にする (読み取り専用の利用はソース互換である)
  - `CameraVideoCapturer.stream` は capturer が `MediaStream` を強参照しなくなり、利用者が capturer 以外に強参照を保たない場合は `nil` になる (SDK 内部の経路は接続側が `MediaStream` を保持するため影響しない)
  - @t-miya
- [UPDATE] SignalingChannel と URLSessionWebSocketChannel の状態所有者を統一する
  - signaling の phase、接続 URL、`data_channel_signaling` / `ignore_disconnect_websocket` のフラグと `URLSessionWebSocketChannel` の可変状態を 1 つの owner が保持し、`connect` / `send` / `redirect` / `disconnect` と URLSession delegate callback を同じ直列 queue で順序付ける
  - @t-miya
- [UPDATE] 公開値型を `Sendable` に対応させる
  - 接続と設定: `ConnectionState` / `ConnectionTask.State` / `SoraCloseEvent` / `MediaConstraints` / `DegradationPreference` / `Configuration.Spotlight` / `ForwardingFilterRuleField` / `ForwardingFilterRuleOperator` / `ForwardingFilterAction` / `ForwardingFilterRule`
  - メディア、ログ、表示: `AudioMode` / `AudioOutput` / `CameraSettings` / `LogType` / `LogLevel` / `Log` / `Logger.Group` / `VideoViewConnectionMode` / `WebSocketMessage`
  - シグナリング: `SignalingAnswer` / `SignalingUpdate` / `SignalingReOffer` / `SignalingReAnswer` / `SignalingSwitched` / `SignalingRedirect` / `SignalingClose` / `SignalingPing` / `SignalingPong` / `SignalingDisconnect`
  - RPC: `RPCErrorDetail`
  - 利用者が actor / Task 境界へ SDK の値をそのまま渡せるようにする
  - `SoraCloseEvent.error` が運ぶ `Error` の実体が `Sendable` であることまでは保証しない (標準ライブラリの `Error: Sendable` に依存する)
  - SDK 側で公開型に `Sendable` 準拠を追加したため、利用側で独自に追加していた `Sendable` 準拠がある場合は削除が必要
  - @t-miya
- [UPDATE] RPC の params / result 型を `Sendable` に対応させる
  - `RequestSimulcastRidParams` / `RequestSpotlightRidParams` / `ResetSpotlightRidParams` / `RequestSimulcastRidResult` / `RequestSpotlightRidResult` / `ResetSpotlightRidResult` へ `Sendable` 準拠を追加する
  - `PutSignalingNotifyMetadataParams` は `Metadata` が `Sendable` の場合、`PutSignalingNotifyMetadataItemParams` は `Value` が `Sendable` の場合に `Sendable` へ準拠する (conditional conformance)
  - 非ジェネリックな組み込みメソッド `RequestSimulcastRid` / `RequestSpotlightRid` / `ResetSpotlightRid` は `SendableRPCMethodProtocol` へも準拠する
  - SDK 側で公開型に `Sendable` 準拠を追加したため、利用側で独自に追加していた `Sendable` 準拠がある場合は削除が必要 (重複適合は warnings-as-errors の build を壊す)
  - @t-miya
- [UPDATE] 接続設定を immutable な Sendable snapshot へ変換する
  - 数値の表記が変わる場合がある (`Float` / `Double` の指数表記の展開、`-0.0` の符号)
  - `dataChannels` を設定している場合は connect message の `Double` / `Float` の 17 桁表記が解消され、`JSONEncoder` の表記に揃う
  - JSON オブジェクトのキー順は不定になる (`Dictionary` の順序のため。JSON として等価)
  - @t-miya
- [UPDATE] ScreenCapture の sample buffer の所有境界を明確にする
  - `ScreenCaptureSettings.videoSampleBufferTransformer` が受け取る `CMSampleBuffer` は、ReplayKit が渡した buffer の浅いコピーになる。画素データは従来どおり共有され、`CMSampleBufferGetPresentationTimeStamp` などの読み取りも従来どおり動作する
  - `ScreenCaptureSettings.videoSampleBufferTransformer` と `MediaChannel.startScreenCapture` のドキュメントに、呼び出し executor と返却した sample buffer の所有契約を明記する
  - @t-miya
- [UPDATE] MediaStream の映像フレーム処理 executor を単一化する
  - `VideoRenderer` の callback の配送 executor を main queue に統一する (これまでと異なるスレッドから呼ばれる場合がある)。ストリームをまたぐ callback の順序は保証しない
  - `MediaStream.videoRenderer` / `videoEnabled` / `audioEnabled` の setter と `VideoView.start()` は callback の配送完了を待たず、getter は即時に新値を返す (`VideoView.start()` は main queue 上で `isRendering` を同期で更新する)。`videoRenderer` を別の instance へ交換した場合は以前の renderer に `onRemoved` が 1 回配送され、同じ instance の再設定と `nil` から `nil` への代入では何も配送しない
  - `MediaStream.send(videoFrame:)` は配送の完了を待たずに戻り、呼び出し側はフレームの所有権を SDK へ移す (`send` が戻った後にフレームとそれが保持する画素データを参照・変更してはならない)。映像トラックを持たないストリーム (video source が `nil`) では `VideoFilter` が呼ばれず、処理の滞留時は上限を超えて到着したフレームが破棄される
  - `MediaStream.terminate()` は冪等になり、以降に到着したフレームと renderer の frame / size / switch を受理も配送もしない。`onDisconnect` は 1 回だけ配送し、`onRemoved` は配送しない。`terminate()` の後に `videoRenderer` へ新しい renderer を設定しても何も配送しない (`nil` の代入による取り外しは行える)
  - @t-miya
- [UPDATE] Logger の共有可変状態を同期する
  - `Logger.shared` / `level` / `groups` / `onOutputHandler` の読み書きを lock で保護し、`Logger` の `@unchecked Sendable` を checked な `Sendable` へ置き換える
  - 並行に設定を変更した場合に、1 回の出力が異なる時点の設定を混ぜて観測しなくなる
  - `level` / `groups` / `onOutputHandler` は computed property になるが、読み書きの利用はソース互換である
  - @t-miya
- [UPDATE] `Sora.connect` の設定エラー通知経路の closure capture を解消する
  - @t-miya
- [UPDATE] `Sora` target の closure capture の `#SendableClosureCaptures` 警告を解消する
  - 非 `@Sendable` な closure (`handler` / `completionHandler`)
  - WebRTC / AVFoundation の型 (`RTCSessionDescription` / `RTCMediaConstraints` / `RTCPeerConnection` / `AVCaptureDevice.Format`)
  - @t-miya
- [UPDATE] `PeerChannel` の接続ライフサイクルの排他を接続状態の所有者へ統合する
  - @t-miya
- [UPDATE] `Sora` target の SDK 内部インスタンスを捕捉する `#SendableClosureCaptures` 警告 10 件を解消する
  - `self` (`PeerChannel` / `MediaChannel`) の 8 件と、 `ConnectionTask` / `DataChannel` の 2 件を解消する
  - @t-miya
- [UPDATE] `Utilities.Stopwatch` の `Timer` closure が `self` を捕捉する `#SendableClosureCaptures` 警告を解消する
  - @t-miya
- [UPDATE] `ICEServerInfo.tlsSecurityPolicy` の実装を変更する
  - 非推奨化した TLSSecurityPolicy を SDK 内部で使わないようにする
  - 宣言・型・非推奨の扱いと読み書きの挙動は変わらない
  - @t-miya
- [UPDATE] イベントハンドラのプロパティの読み書きを排他する
  - `MediaChannelHandlers` / `WebSocketChannelHandlers` / `CameraVideoCapturerHandlers` / `MediaStreamHandlers` が持つイベントハンドラのプロパティ (`onDisconnect` などのクロージャ) の get / set を `NSLock` で排他し、`MediaChannel.handlers` の差し替えも lock 付きアクセサにする。利用するスレッドでハンドラを設定しながら配送が並行したときにデータ競合 (未定義動作) にならないようにする
  - 配送側は lock を解放してからハンドラを呼ぶため、ハンドラの中から別のハンドラを設定しても deadlock しない。公開 API のソース互換と配送セマンティクス (接続途中の設定が次の配送から反映される) は変わらない
  - @t-miya
- [UPDATE] `MediaChannel.state` の保持と読み出しを単一の lock 付き storage へ移す
  - @t-miya
- [FIX] 切断要求後に届いた受信メッセージで利用者 handler が呼ばれることがある問題を修正する
  - `Configuration.webSocketChannelHandlers` の `onReceive` を、切断要求後に届いた受信結果では呼ばないようにする
  - @t-miya
- [FIX] `dataChannels` を設定していると connect message に載る `Decimal` が Double の精度に丸められて送信される問題を修正する
  - `Configuration.dataChannels` を設定しているときに、`signalingConnectMetadata` / `signalingConnectNotifyMetadata` / codec 別パラメーター / `ForwardingFilter.metadata` の `Decimal` が Double の精度に丸められる問題を修正する
  - @t-miya
- [FIX] JSON 化できない `dataChannels` を設定すると接続時にプロセスが abort する問題を修正する
  - `Configuration.dataChannels` に JSON 化できない値 (`Data` / `Date` / `Set` / `URL` / 非 String キーの辞書 / `NaN` / `Infinity` / `Decimal` の `NaN` / 入れ子の非有限値) を設定した場合に、接続開始前に `SoraError.configurationError` として返す
  - @t-miya
- [FIX] connect message に載る metadata の encode に失敗すると接続がタイムアウトする問題を修正する
  - `Configuration.signalingConnectMetadata` / `signalingConnectNotifyMetadata` / codec 別パラメーター / `ForwardingFilter.metadata` の encode に失敗した場合に、接続開始前に `SoraError.configurationError` として返す
  - `JSONEncoder` がエラーにしない `Decimal` の `NaN` も検出する
  - @t-miya
- [FIX] setVideoHardMute(true) の失敗時に映像が黒塗りのまま残る問題を修正する
  - `VideoHardMuteActor` の所有権を取得できなかった呼び出しは `videoEnabled` を変更しない
  - 接続終了中 (lease が無効) の失敗では復元せず、黒塗りのまま終了する
  - `setVideoHardMute(true)` の経路では `onSwitchVideo` が `VideoHardMuteActor` の executor で発火する (これまでと異なるスレッドから呼ばれる場合がある)
  - @t-miya
- [FIX] 未知の WebRTC enum 値で `description` が `fatalError` によりプロセスを終了する問題を修正する
  - `RTCSignalingState` / `RTCIceConnectionState` / `RTCIceGatheringState` の `description` の `@unknown default` が `fatalError("unknown state")` を呼んでいた (これらの `description` は WebRTC の enum 型への `CustomStringConvertible` 準拠の削除でなくなる)
  - @t-miya
- [FIX] SDK 内部の排他区間を保持したまま Logger を呼ぶと利用者の出力 handler が deadlock する問題を修正する
  - 排他区間を保持したままログを出していた箇所のログ出力を排他区間の外へ移す
  - ログの内容 (`level` / `type` / `message`) と同一スレッド・同一経路での出力順序は変わらない
  - @t-miya
- [FIX] `createAnswer` の `setRemoteDescription` 完了 closure で `self` が解放済みの場合も handler を呼ぶようにし、handler を呼ばずに return する経路をなくす
  - @t-miya
- [FIX] `PeerChannel.onConnect` が複数スレッドから排他制御なしで読み書きされるデータ競合を解消する
  - @t-miya
- [FIX] `videoEnabled` / `audioEnabled` を複数の公開 API から並行に変更したときに、失敗時の復元が後続の変更を上書きすることがある問題を修正する
  - `MediaStream.videoEnabled` / `audioEnabled` の getter は SDK の保持する確定値を返し、`onSwitchVideo` / `onSwitchAudio` は値の変化ごとに 1 回だけ呼ばれる
  - 並行して変更した場合、書き込みは世代で比較され、より大きい世代が先に確定していると破棄される
  - @t-miya
- [FIX] `WrapperVideoEncoderFactory.shared.simulcastEnabled` が無同期で読み書きされるデータ競合を解消する
  - `simulcastEnabled` の get / set を `NSLock` で排他する。接続開始時と `type: offer` の受信時に書き換え、libwebrtc が `supportedCodecs()` / `createEncoder(_:)` から読む
  - @t-miya
- [FIX] redirect の無効化と並行した `sendMessage` が旧 DataChannel へ送信されるデータ競合を解消する
  - `PeerChannel` の `dataChannels` / `switchedToDataChannel` / `rpcChannel` の読み書きを単一の `NSLock` 付き storage へ移し、`MediaChannel.sendMessage` は送信の可否判定から送信までを 1 つの排他区間で行う
  - redirect の無効化が完了した後に開始した `sendMessage` は `SoraError.messagingError` を返し、旧 DataChannel へ送信しない
  - `MediaChannel.performRPC` の `rpcChannel` の参照取得も同じ排他単位へ移す
  - @t-miya
- [FIX] 画面キャプチャの ReplayKit コールバックが MainActor 隔離を継承し、配信開始時に実行時隔離チェックでプロセスが終了する問題を修正する
  - `RPScreenRecorder.startCapture` の `handler:` と `RPScreenRecorder.stopCapture` の完了クロージャに `@Sendable` を付け、ReplayKit が自身のキューから呼んでも実行時隔離チェックに掛からないようにする
  - `startCapture` の `completionHandler:` にも `@Sendable` を明示し、3 つのコールバックの隔離の契約をコード上で揃える (import 時点で非隔離のため診断は変わらない)
  - MainActor 上の処理はクロージャの中の `Task { @MainActor in ... }` で行い、公開 API と SDK の挙動は変えない
  - @t-miya

### misc

- [CHANGE] E2E テストの workflow を `ci.yml` から `e2e-test.yml` にリネームする
  - @t-miya
- [ADD] Swift 5 言語モードの consumer が `Sora` を import して build できることを検証する CI を追加する
  - `TestConsumers/Swift6Consumer` に `ConsumerSwift5` target を追加し、SDK が Swift 6 言語モードで compile される一方で consumer の言語モードは consumer 側の設定で独立に決まることを、`consumer-test.yml` の compile 行 (`-swift-version`) の検査で固定する
  - @t-miya
- [ADD] Sora iOS SDK を利用したアプリ実装と同じ形で `Sora` を import する consumer package と公開 API の baseline を追加する
  - `TestConsumers/Swift6Consumer/` に Sora を import する独立した SwiftPM package を追加し、`import Sora` する compile (Swift 6 language mode と warnings-as-errors) と、公開 API の baseline 比較を CI (`consumer-test.yml`) で検証する
  - 公開 API の削除・変更と `Sendable` 準拠の削除を baseline の比較で検出し、`MediaChannel` が `Sendable` でないことを負例で検出する
  - @t-miya
- [ADD] 公開 API baseline が現在の `Sora` module と一致していることを CI で検証する
  - `make api-check-fresh` を追加し、公開 API を追加したまま baseline を再生成漏れ状態を検出する
  - @t-miya
- [ADD] 参照保持 box が担う `getStats` の判定、`createClientOfferSDP` の一時 `RTCPeerConnection` の `close()`、`MediaChannel.state` の回帰テストを追加する
  - `getStats` の完了 block が、統計要求時と同じ `RTCPeerConnection` なら成功を 1 回返し、完了 block の内側で `nativeChannel` が差し替わった場合と接続状態が `.disconnected` になった場合は失敗を 1 回返すことを固定する
  - `MediaChannel` の解放開始後に完了 block が走った場合も、解放前に接続状態が変わっていても `MediaChannel is unavailable` の失敗を 1 回返すことを固定する
  - `getStats` の入口の guard (未接続 / `nativeChannel` が nil) が失敗を 1 回返すことと、テスト用の seam で作った接続状態が `state` と `isAvailable` から同じ値として読めることも固定する
  - 完了 block の末尾で一時 `RTCPeerConnection` を `close()` していることを、実 `RTCPeerConnection` の `.closed` への遷移で固定する
  - @t-miya
- [ADD] Thread Sanitizer を有効にした concurrency runtime stress CI を追加する
  - `e2e-test.yml` に `tsan` job を追加し、`-enableThreadSanitizer YES` の `build-for-testing` が作った `SoraTests.xctest` を `simctl spawn` で全件実行する。compile-time の Sendable / actor isolation 検査では検出できない実行時のデータ競合を検出し、race の report だけを artifact として保存する
  - `ConnectionStateOwner` と `ConnectionTimer` の交差を反復する stress test と、実 Sora 接続を反復する E2E stress test を追加する
  - @t-miya
- [UPDATE] E2E テストの concurrency 診断抑止を除去する
  - `@testable @preconcurrency import Sora` を `@testable import Sora` に戻し、`DummyVideoCapturer` の `@unchecked Sendable` を削除して `@MainActor` に隔離する。`SoraTests` が `@preconcurrency import Sora` を使っていないことを CI で検査する
  - `E2ETestBase` の `setUp` / `tearDown` と `SendonlyE2ETests` の `setUp` を async 化し、connect callback と `Timer` の扱いを main queue に束ねる。`RpcE2ETests` の RPC 呼び出しは `MediaChannel` をまとめた `@unchecked Sendable` のボックス経由にする
  - @t-miya
- [UPDATE] GitHub Actions の Build ワークフローの XCode バージョン等を更新する
  - Xcode の version を 26.6 に更新する
  - SDK を iOS 26.5 に更新する
  - @t-miya
- [UPDATE] `SoraTests` target を warnings-as-errors にする
  - `SoraTests` の警告を gate で error として検出する (非推奨 API の警告だけは残す)
  - @t-miya
- [FIX] reconnect E2E テストの API 失敗時の後始末を修正する
  - エラーパスと共通ヘルパーの早期 return で未 wait の expectation を残さず、切断イベントの検証を wait 後に行って assertion の誤帰属を防ぐ
  - API 呼び出しごとに使い捨ての `URLSession` を使い、keep-alive 接続の再利用による接続断を避ける。wait のタイムアウトをリクエストより長くし、コールバックの結果を保持して wait 後に検証する
  - @t-miya
- [FIX] `DummyAudioDevice` の共有状態競合を修正する
  - `RTCAudioDevice` の lifecycle state を 1 つの lock へ統一し、録音・再生の timer に世代を持たせて停止・終了後に届いた callback を破棄する。停止と開始が交差した場合に timer や AudioUnit が停止後に残らないよう、ライフサイクルの世代で開始処理を検証する
  - `pcmGenerator` を `@Sendable` にし、テストの波形生成器 (`SineWaveGenerator` / `StereoSineWaveGenerator`) の可変状態を lock で保護する
  - @t-miya
- [FIX] E2E テストの CI で `e2e` job と `tsan` job が同じチャンネル ID を使い、片方の接続がタイムアウトしてテストが失敗する問題を修正する
  - 両 job の `TEST_CHANNEL_ID_SUFFIX` に job 名を足し、同じ run の job 間でチャンネル ID が重複しないようにする
  - @t-miya
- [FIX] E2E テストの RPC 切断競合テストが、前の接続の切断完了を待たずに同じチャンネル ID へ再接続して断続的に失敗する問題を修正する
  - `RpcE2ETests.testRPCRaceWithDisconnectTerminatesAll` の 2 回目以降の試行で、再接続の前に前試行の `onDisconnect` を待つ。切断の完了を待たないと、Sora 側で前のセッションが解放される前に接続シグナリングが届き、SDK の `connectionTimeout` で接続が失敗することがある
  - 切断完了の待ちは `E2ETestBase.disconnectAll(channels:)` と同じ 10 秒を上限とし、待ち切れなかった場合は失敗を記録して後始末する
  - 再接続の待ち時間を `connectionTimeout` 60 秒 + 余裕 30 秒の 90 秒にして、SDK の `connectionTimeout` の発火を wait の内側で処理する
  - @t-miya
- [FIX] `PeerChannelMessagingRaceTests` の後始末で WebRTC オブジェクトを明示的に `close()` する
  - `tearDown` が native の `RTCPeerConnection` / `RTCDataChannel` を閉じずに解放していたため、参照を落とす前に閉じる (クラッシュの原因は未確定であり、後始末の不備を解消する対応)
  - @t-miya
- [FIX] E2E テストの crash 診断から、過去の実行で採取された report を除外する
  - `Show E2E Crash Diagnostics` step は共有 runner の Simulator に残った過去の実行の crash report も出力し得たため、テスト実行の開始時刻以降に採取された report だけを表示する。report 名・採取時刻・スレッド情報も出力する
  - ハング時に診断 step を実行できるよう、`Run E2E Tests` に step 単位の timeout を設ける
  - @t-miya

## 2026.3.0

**リリース日**: 2026-09-10

- [ADD] ステレオ音声出力に対応する
  - `RTCAudioSessionConfiguration` のテンプレートを原子的に差し替えてカテゴリー要求を接続間で共有し、すべての音声接続を解放したときに SDK が設定したテンプレートだけを元のカテゴリーへ戻す
  - 接続中にホストアプリが `RTCAudioSessionConfiguration` のテンプレートを差し替えた場合は、その設定を維持する
  - モノラル受信接続中にモノラル送信接続を追加する場合も、既存の接続を維持したまま `PlayAndRecord` を適用する
  - ステレオでも送信側だけがマイク入力を初期化し、受信専用ではマイク権限を不要にする
  - ステレオの送信側でも初期マイクミュートとハードミュートを利用できるようにする
  - Sora iOS SDK が管理する音声接続全体でステレオ接続を 1 つに限定し、他の音声接続と排他にする
  - @voluntas
- [ADD] `Configuration.audioOpusParams` を追加して audio.opus_params を指定できるようにする
  - オーディオコーデックが `.opus` として明示された場合のみ送信される
  - @t-miya
- [ADD] DataChannel がラベルごとに OPEN になった時点で呼ばれる `onDataChannelOpened` を追加する
  - 受け取ったすべての DataChannel（`#` 始まりのラベルに限定しない）が対象
  - @t-miya
- [ADD] WebSocket シグナリングと TURN-TLS で insecure モードを利用できるようにする
  - `Configuration.insecure = true` の場合はサーバー証明書の検証をスキップする
  - @t-miya
- [ADD] spotlightEnabled を Bool で設定できる isSpotlightEnabled プロパティを追加する
  - `Configuration.isSpotlightEnabled = true` でスポットライトを有効にする
  - @t-miya
- [UPDATE] PeerChannel の接続状態フラグの所有者を単一の reducer へ集約する
  - `webSocketDisconnectScheduled` / `disconnectTimerScheduled` / `disconnectTimerGeneration` / `dataChannelGeneration` / `isRedirecting` の 5 つのフラグを `ConnectionStateOwner` (単一所有者) で管理する
  - `nonisolated(unsafe)` を除去し、スナップショット読みに置き換える
  - @t-miya
- [UPDATE] libwebrtc m150.7871.3.5 に上げる
  - @voluntas
- [UPDATE] `onDataChannel` の発火タイミングをクライアント側の DataChannel 準備完了時に変更する
  - `type: switched` 受信時には発火しない
  - メッセージング用ラベル（`#` 始まり）が存在しない接続では発火しない
  - @t-miya
- [UPDATE] `TLSSecurityPolicy` と `ICEServerInfo.tlsSecurityPolicy` を非推奨化する
  - 2027 年中に廃止予定
  - 移行先は `Configuration.insecure`
  - @t-miya
- [UPDATE] enum 型の `Configuration.spotlightEnabled` を非推奨にする
  - 移行先は `Configuration.isSpotlightEnabled`
  - Configuration 内のプロパティで型の一貫性を持たせるため変更
  - @t-miya
- [FIX] 初期マイクミュートから最初に解除する要求が ADM に渡らない問題を修正する
  - SDK のミュート状態キャッシュを除き、ADM の成功・失敗を返す
  - @voluntas
- [FIX] TURN-TLS の証明書エラーで接続失敗した後も libwebrtc のログが流れ続ける問題を修正する
  - 接続試行中の切断要求で `connect()` の初期ロックを確実に解放し、 `RTCPeerConnection` をクローズする
  - 接続失敗時のエラー通知が二重に呼ばれないようにする
  - @t-miya
- [FIX] 受信中にネットワークが切断されてもエラー通知がない問題を修正する
  - 接続完了後に `RTCPeerConnectionState` が `.disconnected` のまま停滞した場合、猶予時間の経過後に切断する
  - 切断時はシグナリング経由で明示的な切断メッセージを送信する
    - WebSocket シグナリング構成ではサーバー側セッションを即時解放できる
    - DataChannel シグナリング構成では切断中は同じ ICE 上を流れるため届かない
  - @t-miya
- [FIX] `ConnectionTask` の即時キャンセルが接続開始を止めない競合を修正する
  - `ConnectionTask` の状態と `PeerChannel` の紐付けを排他ロックで保護する
  - キャンセル要求を受領した状態 (`cancelRequested`) を保持し、`PeerChannel` の設定と接続開始の前後でキャンセルを確認する
  - 接続開始前にキャンセルされた場合は接続を開始せず、通常の接続失敗と同様に `connectionCancelled` を通知する
  - `onAddMediaChannel` から即時切断された場合は、シグナリングを開始せず接続試行を終端する
  - 接続完了コールバックでもキャンセル済みか確認し、キャンセル後の接続成功通知を発火しない
  - cancel 済みの接続の状態を `.canceled` のまま保持する (`.completed` に上書きしない)
  - @t-miya
- [FIX] `PeerChannel` の接続完了ハンドラーが複数回呼ばれる、または呼ばれない問題を修正する
  - offer SDP の生成エラーが外側の `error` へ置き換わり、`sdpError` が利用者へ伝播しない問題を修正する
  - `createAnswer` で `nativeChannel` が nil の場合に handler を呼ばずに return し、切断処理が行われず接続が残ってしまう問題を修正する
  - 接続成功・失敗・切断の各経路で callback を先に取り出してクリアする take-and-clear に統一し、callback 内から同期的に `disconnect()` されても二重実行されないようにする
  - @t-miya
- [FIX] 切断時の invalidate と RPC 呼び出しが競合して、RPC が完了しない問題を修正する
  - `RPCChannel` に invalidated 状態を持たせ、`call()` の利用可能性確認と pending 登録を `invalidate()` と同じ排他単位で行うようにする
  - invalidate 後の `call()` は pending を登録せず、`rpcDataChannelClosed` で即時に失敗させる
  - pending の完了 (response / timeout / invalidate / 送信失敗) を `finishPending` に集約し、競合しても 1 回だけ完了する
  - `MediaChannel.rpc` の Task がキャンセルされた場合は `CancellationError` で完了するようにする
  - @t-miya
- [FIX] redirect 受理後も旧 DataChannel と RPC を利用できる問題を修正する
  - redirect 受理時に旧 transport を論理的に無効化し、以後の `sendMessage` / RPC / stats が旧 DataChannel / 旧 PeerConnection を参照しないようにする
  - `switchedToDataChannel` を false にし、旧 DataChannel の参照を解放する
  - 旧 `rpcChannel` を invalidate して nil にする
  - 旧 `MediaStream` を終端して解放する
  - @t-miya
- [FIX] `ConnectionTimer` の旧タイマーが新しい接続を切断する問題を修正する
  - `run()` の再実行前に既存 Timer を無効化し、`timer` プロパティを nil にする
  - Timer ごとの生成世代 (generation) を持たせ、callback 発火時に世代が一致する場合のみ timeout 処理を実行する
  - Timer closure は `self` を weak capture し、`stop()` で `timer = nil` を設定して循環参照を解消する
  - `run()` / `stop()` の状態 (`timer` / `isRunning` / `generation`) を排他ロックで保護する
  - @t-miya
- [FIX] 画面共有の再開始後に旧フレームが送信される問題を修正する
  - 画面キャプチャの CaptureContext に capture ID を持たせ、送信直前に現在の capture ID と照合する
  - 停止・再開始の競合後も、旧 capture のフレームが古い sender stream へ送信されないようにする
  - 送信確定後のみフレームの間引き情報 (PTS / uptime) を記録し、破棄されたフレームで throttle 状態を汚染しないようにする
  - 旧世代の start 完了が遅延して届いた場合に、新世代のキャプチャを誤って停止しないようにする
  - プロセス全体で共有される ReplayKit の start / stop と所有権を接続間で直列化する
  - 切断完了通知より前に ReplayKit の停止完了を待ち、別接続の開始との競合を防ぐ
  - @t-miya
- [FIX] 映像ハードミュートの capturer が別接続で再開される問題を修正する
  - カメラ操作の所有者を識別する lease と sender stream の所有情報を導入し、保存する capturer を接続に紐付ける
  - 別接続が保存した capturer の取得や再開を `SoraError.mediaChannelError` で拒否する
  - 各 `await` 復帰後に lease の破棄状態を再確認し、切断済み接続の保存状態が残らないようにする
  - SDK 内部と公開 API によるカメラの start / stop / restart / change / flip をプロセス全体で直列化する
  - 切断対象の送信ストリームが所有するカメラだけを停止し、カメラの停止完了を切断完了通知より前に待つ
  - カメラのクリーンアップに失敗した場合は共有状態を隔離し、別接続による再利用を防ぐ
  - 接続切断時にその接続の保存状態を破棄し、進行中のカメラのクリーンアップ完了を待つ
  - @t-miya
- [FIX] camera flip で切り替え先の旧 stream へフレームが送られる問題を修正する
  - 切り替え先 capturer の stream を start より前に設定し、フレームが古い stream へ送られないようにする
  - start / stop 失敗時は切り替え先の stream を元の値へ rollback する
  - 連続実行時の競合を re-entrance フラグと camera queue の直列化で防ぐ
  - @t-miya

### misc

- [CHANGE] E2E テストをテスト種別ごとに分割する
  - テストクラスを recvonly / sendonly / sendrecv / simulcast の 4 つに分割し、共通処理は E2ETestBase に集約した
  - @t-miya
- [ADD] E2E テスト用にダミー音声デバイスを追加する
  - テストから internal な `Configuration.audioDevice` にカスタム `RTCAudioDevice` を注入できる
  - @t-miya
- [ADD] sendrecv E2E テストを追加する
  - 同一チャンネルに 2 台の sendrecv クライアントを接続し、互いの映像を送受信できることを検証する
  - @t-miya
- [ADD] simulcast E2E テストを追加する
  - sendonly と recvonly を同一チャンネルに接続し、3 レイヤー (r0 / r1 / r2) の simulcast 送信と受信を検証する
  - @t-miya
- [ADD] reconnect E2E テストを追加する
  - Sora API (DisconnectConnection) でサーバー側から切断し、再接続できることを検証する
  - @t-miya
- [ADD] DataChannel シグナリング切り替え E2E テストを追加する
  - DataChannel シグナリング有効時に type: "switched" メッセージの受信とシグナリングの切り替えを検証する
  - @t-miya
- [ADD] DataChannel messaging E2E テストを追加する
  - 同一チャンネルに 2 台の sendrecv クライアントを接続し、DataChannel 経由のメッセージ送受信と DataChannel stats を検証する
  - @t-miya
- [ADD] RPC E2E テストを追加する
  - recvonly クライアントが RequestSimulcastRid で受信 rid を切り替え、解像度変化で確認できることを検証する
  - @t-miya
- [ADD] DataChannel シグナリング切断経路 E2E テストを追加する
  - DataChannel シグナリング有効時にサーバー側切断が DataChannel 経由で伝播し、切断理由が SoraCloseEvent で通知されることを検証する
  - @t-miya
- [ADD] ダミー音声デバイスによるステレオ送受信テストを追加する
  - マイク / スピーカーを使わず、実際の Opus / RTP / ADM を通した再生 PCM の左右の分離を検証する
  - @voluntas

## 2026.2.1

**リリース日**: 2026-09-09

- [FIX] PackageInfo.swift の Sora iOS SDK リリースバージョンが canary となっているのを修正する
  - @t-miya

## 2026.2.0

**リリース日**: 2026-07-29

- [CHANGE] TURN-TLS の証明書検証で iOS のルートストアを利用する
  - `RTCSSLCertificateVerifier.verifyChain` を利用して証明書チェーン全体を取得し、 Security フレームワークで検証する
  - `offer.configuration` で TURN-TLS の ICE サーバー設定を受け取った後に、接続に利用する `RTCPeerConnection` を生成する
  - @zztkm
- [CHANGE] ログ出力時にクレデンシャル情報をマスクするようにする
  - Logger の全ログ出力において `access_token`、`token`、`secret`、`authorization`、`credential` の値を `***` に置換する
  - @t-miya
- [UPDATE] SwiftLint に force_unwrapping / implicitly_unwrapped_optional ルールを追加する
  - @t-miya
- [UPDATE] libwebrtc m150.7871.3.0 に上げる
  - @t-miya
- [UPDATE] `NativePeerChannelFactory` 接続単位で生成して利用するようにする
  - 音声入力処理のバイパス追加に伴い、接続単位での管理が必要となったため
  - @t-miya
- [UPDATE] MediaChannelHandlers.onReceiveSignaling を非推奨にする
  - 移行先は `MediaChannelHandlers.onReceiveSignalingJSON`
  - @zztkm
- [UPDATE] `PairTable` を不変な値型に変更し、関連する型を `Sendable` に対応させる
  - Swift 6 言語モードでビルドするための対応
  - SDK 側で公開 enum に `Sendable` 準拠を追加したため、利用側で独自に追加していた `Sendable` 準拠がある場合は削除が必要
  - @zztkm
- [UPDATE] `URLSessionWebSocketChannel` と `Proxy` を Swift 6 の `Sendable` 要件に対応させる
  - `URLSessionWebSocketChannel` を `final class` かつ `@unchecked Sendable` とし、 `Proxy` を `Sendable` に対応させる
  - @zztkm
- [UPDATE] 静的共有状態と singleton を Swift 6 の concurrency-safe 要件に対応させる
  - `CameraVideoCapturer`, `Logger`, `NativePeerChannelFactory`, `Sora` などの共有状態を整理する
  - `MediaStream` のダミー capturer と `MediaChannelConfiguration.maxBitRate` の共有状態を見直す
  - `CameraSettings.default` を共有保存値から新しい値を返す計算プロパティに変更する
  - SDK 側で公開 class に `Sendable` 準拠を追加したため、利用側で独自に追加していた `Sendable` 準拠がある場合は削除が必要
  - @zztkm
- [UPDATE] Swift 6 言語モードのビルドで発生する UIKit 依存 API の MainActor 関連ビルドエラーが発生しないように暫定対応を行う
  - `DeviceInfo` を `UIDevice` 依存の状態保持から `Sendable` なスナップショットへ変更する
  - Swift 6 では `UIDevice` の参照を保持したまま `DeviceInfo` を actor 境界で扱うと `MainActor` 隔離と `Sendable` 制約によりビルドエラーになるため、 `systemName` と `systemVersion` を値として保持する形に変更した
  - `VideoView` の `VideoRenderer` 準拠を `@preconcurrency` で扱い、 `VideoRendererAdapter` の main thread への受け渡しを整理する
  - `MediaStream`, `MediaChannel`, `NativePeerChannelFactory` の非 `Sendable` な受け渡しを整理する
  - `NativePeerChannelFactory.createClientOfferSDP` の `offer` は `Task + async / await` では `passing closure as a 'sending' parameter risks causing data races` エラーになるため、コールバック形式へ変更する
  - @zztkm
- [ADD] TURN-TLS でユーザー指定の CA 証明書を検証できるようにする
  - @t-miya
- [ADD] WebSocket シグナリングでユーザー指定の CA 証明書を検証できるようにする
  - @t-miya
- [ADD] Configuration に H.265 向け映像コーデックパラメーター videoH265Params を追加する
  - @t-miya
- [ADD] offer の encodings の networkPriority を RTCRtpEncodingParameters に反映する
  - SignalingOffer.Encoding に networkPriority: RTCPriority? プロパティを追加する
  - updateOfferEncodings と rtpEncodingParameters で networkPriority を反映する
  - @t-miya
- [ADD] Configuration にサーバー証明書検証用の CA 証明書を指定する公開プロパティを追加する
  - `caCertificate` に PEM 文字列を設定可能にし、後続 issue で証明書検証に利用する前提の API を追加する
  - @t-miya
- [ADD] Configuration に接続時の音声入力処理のバイパスを設定する `bypassVoiceProcessing` を追加する
  - `RTCAudioDeviceModule.initWithBypassVoiceProcessing(_:)` を接続単位で利用する
  - @t-miya
- [ADD] MediaChannelHandlers にシグナリングメッセージを JSON 文字列として取得する `onReceiveSignalingJSON` を追加する
  - @zztkm
- [ADD] 音声ルート変更イベントとして `SoraHandlers.onChangeAudioRoute` を追加する
  - `RTCAudioSessionDelegate.audioSessionDidChangeRoute` を利用してコールバックする
  - コールバック引数として `RTCAudioSession`, `reason`, `previousRoute` を渡す
  - 音声ルートの状態などの評価はコールバック内で `RTCAudioSession.currentRoute` を参照する
  - @t-miya
- [ADD] iOS 端末画面をキャプチャして配信する ScreenCapture を追加する
  - MediaChannel に画面キャプチャ開始 / 停止 API を追加する
  - 画面キャプチャ開始時に渡す設定として `ScreenCaptureSettings` 構造体を追加する
    - targetFPS パラメータにより送信 FPS を指定することができる
    - PTS が無効な場合は単調時刻でフォールバックして間引く
  - 画面キャプチャには ReplayKit を利用する
  - @t-miya
- [FIX] videoCodec と不一致の codec 固有パラメーターが送信される問題を修正する
  - @t-miya
- [FIX] DataChannel の signaling ラベル受信を契機に WebSocket を切断するようにする
  - `type: switched` 受信時から DataChannel `signaling` ラベルでのメッセージ受信時に変更する
  - @t-miya
- [FIX] `PeerChannel` のクロージャに `[weak self]` を追加し、解放遅延リスクを縮小する
  - statistics コールバック、createClientOfferSDP コールバック、createAnswer setRemoteDescription コールバックに追加する
  - @t-miya
- [FIX] `PeerChannel.initializeCameraVideoCapture` の `CameraVideoCapturer.current` への force unwrap を除去し、レースリスクを縮小する
  - @t-miya
- [FIX] `CameraVideoCapturerDelegate` の `weak var cameraVideoCapturer` の暗黙的アンラップ型を Optional に変更し、nil 時のクラッシュを防止する
  - @t-miya
- [FIX] `URLSessionWebSocketChannel.send` の `webSocketTask` force unwrap を修正し、nil 時のクラッシュを防止する
  - @t-miya
- [FIX] ZLibUtil.unzip の入力長チェックを追加し、7 バイト未満の不正データによるクラッシュとメモリリークを修正する
  - @t-miya
- [FIX] Sora.add/remove の DispatchQueue.global().sync を NSLock に置換し、mediaChannels へのスレッドセーフなアクセスを保証する
  - @t-miya
- [FIX] PeerChannel.Lock の count / shouldDisconnect にスレッド間の排他制御を追加し、データレースおよび切断と新規処理開始の並走を防止する
  - @t-miya
- [FIX] シグナリングチャンネル接続エラー時に `connect()` で取得したロックが解放されないバグを修正する
  - `sendConnectMessage(error:)` のエラーパスで `lock.unlock()` が呼ばれていなかったため
  - @zztkm
- [FIX] `Sora.setAudioMode` で AudioMode が `.default` であれば入力経路のオーバーライドをリセットする
  - 入力経路を `.speaker` にオーバーライドした後に他モードを指定しても経路がリセットされなかったため
  - @t-miya

### misc

- [CHANGE] prek.toml に切り替える
  - @voluntas
- [CHANGE] Slack 通知を rtCamp/action-slack-notify から shiguredo/github-actions の slack-notify に置き換える
  - 2 つの通知ジョブを 1 つに統合し、notify_mode による通知制御と Fixed 通知に対応
  - @voluntas
- [UPDATE] build.yml の xcodebuild build コマンドに `SWIFT_VERSION=6` を追加する
  - @zztkm
- [ADD] Test にダミー映像キャプチャ DummyVideoCapturer を追加する
  - 8 色のカラーバーを生成し、実機カメラ不要の E2E テストを可能にする
  - @t-miya
- [ADD] iOS E2E テストを self-hosted macOS runner で CI 実行できるようにする
  - ci.yml を追加し、recvonly 接続テストを iOS Simulator 上で実行する
  - @t-miya
- [ADD] API ドキュメントを GitHub Pages で公開するワークフローを追加する
  - deploy-apidoc.yml を追加し、Jazzy で生成した API ドキュメントを GitHub Pages にデプロイする
  - @voluntas

## 2026.1.0

**リリース日**: 2026-02-20

- [UPDATE] PeerChannel.initializeAudioInput での音声入力初期化時にマイク入力をミュートするか設定するようにする
  - `RTCAudioSession.setInitialMicrophoneMute` に `Configuration.initialMicrophoneEnabled` の否定値を渡す
  - @t-miya
- [UPDATE] libwebrtc m144.7559.2.2 に上げる
  - @t-miya
- [UPDATE] VideoHardMuteActor での映像ハードミュート解除時にカメラキャプチャ未起動なら開始するようにする
  - `Configuration.initialCameraEnabled` により接続時にカメラ初期化が行われていない場合の分岐
  - @t-miya
- [UPDATE] Statistics, StatisticsEntry をドキュメント対象として公開する
  - `getStats` メソッドの返り値である `Statistics` のドキュメントを生成するため
  - @t-miya
- [UPDATE] Configuration.simulcastRid を非推奨にする
  - 移行先は `Configuration.simulcastRequestRid`
  - @zztkm
- [ADD] Configuration に接続確立時のマイク入力を有効にするか設定できる `initialMicrophoneEnabled` を追加する
  - 接続時に音声ハードミュートを行うために利用する
  - @t-miya
- [ADD] Configuration に接続確立時にカメラ初期化を行わない設定 `initialCameraEnabled` を追加する
  - 接続時に映像ハードミュートを行うために利用する
  - @t-miya
- [ADD] MediaChannel に音声ソフトミュートを設定する `setAudioSoftMute(_:)` を追加する
  - 送信ストリームの AudioTrack を取得し、MediaStream.audioEnabled を切り替える
    - デジタルサイレンスパケットが送られる状態となり、マイクからの音声は送出されない
  - MediaChannel から AudioTrack の有無判定を行うため、 MediaStream に `hasAudioTrack` を追加する
  - @t-miya
- [ADD] MediaChannel に映像ソフトミュートを設定する `setVideoSoftMute(_:)` を追加する
  - 送信ストリームの VideoTrack を取得し、MediaStream.videoEnabled を切り替える
  - MediaChannel から VideoTrack の有無判定を行うため、 MediaStream に `hasVideoTrack` を追加する
  - @t-miya
- [ADD] MediaChannel に映像ハードミュートを設定する `setVideoHardMute(_:)` を追加する
  - CameraVideoCapturer の `stop` と `restart` のラッパー
    - ハードミュートの複数同時実行を防ぐための Actor `VideoHardMuteActor` を追加する
  - 映像ソフトミュートも併用し、黒塗りフレームの状態で停止させる
  - @t-miya
- [ADD] 音声のハードミュート有効化/無効化機能を追加する
  - iOS 端末のマイクインジケーターを消灯させる
  - AudioDeviceModuleWrapper クラスを追加する
    - RTCAudioDeviceModule の pauseRecording/resumeRecording を実行するためのラッパークラス
    - インスタンスは NativePeerChannelFactory が保持する
  - MediaChannel に setAudioHardMute(_:) を追加する
    - 内部で NativePeerChannelFactory 経由で AudioDeviceModuleWrapper.setAudioHardMute(_:) を呼び出す
  - @t-miya
- [ADD] MediaChannel に libwebrtc の統計情報を取得する `getStats` メソッドを追加する
  - @t-miya
- [ADD] RTCAudioTrack から音声データを受け取るためのコールバックプロトコルである RTCAudioTrackSink を追加する
  - @zztkm
- [ADD] MediaStream に RTCAudioTrackSink を RTCAudioTrack と関連付ける / 関連付けを解除するためのメソッドを追加する
  - 追加したメソッド
    - `addAudioTrackSink(_ sink: RTCAudioTrackSink)`
    - `removeAudioTrackSink(_ sink: RTCAudioTrackSink)`
  - @zztkm
- [ADD] シグナリング接続時に視聴するストリームの rid を指定する `Configuration.simulcastRequestRid: SimulcastRequestRid` を追加する
  - rid を指定できる値の列挙型として SimulcastRequestRid を追加する
    - デフォルト値の `unspecified` の場合はシグナリングパラメータに `simulcast_request_rid` を含めない
  - role が sendrecv または recvonly の場合、かつ simulcast が true の場合にのみ有効
  - @zztkm
- [ADD] サイマルキャストの rid を表す汎用型 `Rid` 列挙型を追加する
  - @zztkm
- [ADD] RPC 機能を追加する
  - `SignalingOffer` に以下の項目を追加する
    - `rpcMethods: [String]?`
  - `MediaChannel` に `rpc` メソッドを追加する
  - RPC メソッドを定義するための `RPCMethodProtocol` プロトコルを追加する
  - `RPCMethodProtocol` に準拠した型を追加する
    - `RequestSimulcastRid`
    - `RequestSpotlightRid`
    - `ResetSpotlightRid`
    - `PutSignalingNotifyMetadata`
    - `PutSignalingNotifyMetadataItem`
  - RPC エラー応答の詳細を表す `RPCErrorDetail` 構造体を追加する
  - RPC 成功応答を表す `RPCResponse<Result>` ジェネリック構造体を追加する
  - DataChannel 経由の RPC を扱う `RPCChannel` クラスを追加する
  - `SoraError` に RPC 関連のエラーケースを追加する
    - `rpcUnavailable(reason: String)`
    - `rpcEncodingError(reason: String)`
    - `rpcDecodingError(reason: String)`
    - `rpcDataChannelClosed(reason: String)`
    - `rpcTimeout`
    - `rpcServerError(detail: RPCErrorDetail)`
  - @zztkm

### misc

- [UPDATE] GitHub Actions のビルド環境を更新する
  - macOS の version を 26 に変更
  - Xcode の version を 26.2 に変更
  - SDK を iOS 26.2 に変更
  - @t-miya
- [UPDATE] SwiftLintPlugins を 0.63.2 に上げる
  - @zztkm
- [UPDATE] `Claude Assistant` の `claude-response` を `ubuntu-slim` に移行する
  - @zztkm
- [UPDATE] jazzy の設定ファイルを更新する
  - `module_version` を 2025.3.0 に変更
  - @zztkm
- [UPDATE] URLSessionWebSocketChannel の iOS 13 以上を指定する @available アトリビュートを削除する
  - システム条件として iOS 14 以上となっているため不要
  - @t-miya
- [ADD] dependabot を導入する
  - `.github/dependabot.yml` を追加する
  - @voluntas
- [ADD] `Package.swift` に `testTarget` を追加する
  - xcodebuild で test を実行するために target を追加
  - @zztkm
- [ADD] pre-commit を導入する
  - .pre-commit-config.yaml ファイルを追加する
  - 初期導入では hooks に format / lint をそれぞれ fix / check を追加し合計 4 つの hook を設定する
  - ツールは prek を利用することを前提とする
    - https://github.com/j178/prek
  - @zztkm
- [FIX] GitHub Actions のビルド環境を更新する
  - macOS 15 での利用中に `error: iOS 18.4 Platform Not Installed.` となってしまったため
  - Xcode の version を 16.4 に変更
  - SDK を iOS 18.5 に変更
  - @t-miya

## 2025.2.0

**リリース日**: 2025-09-18

- [CHANGE] connect メッセージの `multistream` を true 固定で送信する処理を削除する破壊的変更
  - Configuration.role に .sendrecv を指定している場合に multistream を true に更新する処理を削除
  - Configuration.spotlightEnabled に .enabled を指定している場合に multistream を true に更新する処理を削除
  - 結果、connect メッセージには Configuration.multistreamEnabled に指定した値が送信される
  - 今後は Configuration.role に .sendrecv を指定している場合または Configuration.spotlightEnabled に .enabled を指定している場合に Configuration.multistreamEnabled に false を指定すると接続エラーになる
  - @zztkm
- [CHANGE] `MediaChannelHandlers` の `onDisconnect: ((Error?) -> Void)?` を `onDisconnectLegacy` という名前に変更し、非推奨にする
  - `onDisconnect: ((SoraCloseEvent) -> Void)?` に移行するため、名前を変更した
  - @zztkm
- [CHANGE] CocoaPods でのライブラリ提供を廃止する
  - `Sora.podspec` を削除した
  - @zztkm
- [UPDATE] WebRTC m138.7204.0.3 に上げる
  - @zztkm
- [UPDATE] `Configuration.multistreamEnabled` を非推奨にする
  - 合わせて `Configuration` のイニシャライザの multistreamEnabled をオプション引数にし、デフォルト値を nil に変更
  - @zztkm
- [UPDATE] WebRTCConfigration.swift を WebRTCConfiguration.swift にリネームする
  - @zztkm
- [UPDATE] Sora との接続を終了した際のイベント情報を表す、SoraCloseEvent を追加する
  - @zztkm
- [UPDATE] `MediaChannelHandlers` に `onDisconnect: ((SoraCloseEvent) -> Void)?` を追加する
  - @zztkm
- [ADD] サイマルキャストの映像のエンコーディングパラメーター `scaleResolutionDownTo` を追加する
  - @zztkm
- [ADD] Sora から DataChannel シグナリングを切断する際に "type": "close" メッセージを受信する機能を追加する
  - DataChannel シグナリングが有効、かつ ignore_disconnect_websocket が true、かつ Sora の設定で data_channel_signaling_close_message が有効な場合に受信することが可能
  - "type": "close" に対応するため、 `Signaling` のケースに `close` を追加した
    - `close` の associated value の型である `SignalingClose` 構造体を追加した
  - `SoraError` に DataChannel シグナリングで "type": "close" を受信して接続が解除されたことを表すケースである `dataChannelClosed` を追加した
  - @zztkm
- [FIX] Sora から切断された場合の切断処理を修正し適切なエラーを ``MediaChannelHandlers.onDisconnect`` で受け取ることができるようにする
  - Sora iOS SDK 2025.1.1 までは Sora から Close Frame を受け取ったり、ネットワークエラーが起きたりしても、WebSocket メッセージ受信失敗に起因する ``SoraError.webSocketError`` しか受信できなかったが、以下の内容を受信できるようになった
    - Sora から Close Frame を受け取った場合のステータスコードと理由
      - ステータスコードが 1000 で正常に切断された場合も ``MediaChannelHandlers.onDisconnect`` で通知する
    - ネットワークエラーや Sora がダウンした場合のエラー内容
  - この変更によって ``MediaChannelHandlers.onDisconnect`` で受信するメッセージの内容は変わるが、コールバックが発火するタイミングに変更はない
  - @zztkm

### misc

- [CHANGE] フォーマッターを swift-format に移行する
  - SwiftFormat のための設定ファイルである .swiftformat と .swift-version を削除
  - フォーマット設定はデフォルトを採用したため、.swift-format は利用しない
  - swift-format のデフォルト設定で、format lint を行った結果、警告が出た部分はすべて修正
  - JSON デコード処理に使う JSON のキー名を指定するための enum の定義については、`AlwaysUseLowerCamelCase` ルールを無効化するためのコメントを追加
    - シグナリングメッセージのキー名にスネークケースが採用されている項目があるため、この対応を行った
  - @zztkm
- [UPDATE] システム条件を変更する
  - CocoaPods 廃止に伴いシステム条件から削除
  - WebRTC SFU Sora 2025.1.0 以降
  - @zztkm
- [UPDATE] SwiftLint の管理を CocoaPods から Swift Package Manager に移行する
  - @zztkm
- [UPDATE] 開発用の依存管理を Swift Package Manager に移行したため Podfile.dev を削除する
  - GitHub Actions で Podfile.dev を利用していたため、利用しないように変更
  - @zztkm
- [UPDATE] GitHub Actions で Lint と Format Lint を行うコマンドを Makefile に変更
  - 今まで lint-format.sh で一括実行したところを Makefile に移行したので、GitHub Actions でも Makefile を利用するように変更
  - @zztkm
- [UPDATE] フォーマッターとリンターの実行を Makefile に移行したため、不要になった lint-format.sh を削除
  - @zztkm
- [UPDATE] GitHub Actions のビルド環境を更新する
  - Xcode の version を 16.3 に変更
  - SDK を iOS 18.4 に変更
  - @zztkm
- [UPDATE] CocoaPods の廃止対応のため、canary.py から Sora.podspec の更新処理を削除する
  - @zztkm
- [UPDATE] フォーマッターの設定に合わせて canary.py で PackageInfo.swift に書き込む際のスペースを 4 から 2 に変更する
  - @zztkm
- [UPDATE] canary.py でファイルの読み書きを行う際の encoding を明示的に utf-8 に設定する
  - Windows 環境で canary.py を実行した際に、予期せぬ文字化けが発生してしまうため修正を行った
  - @zztkm
- [UPDATE] GitHub Actions での CI で依存関係の解決を Swift Package Manager で行うようにする
  - CocoaPods 関連のステップ（Show CocoaPods Version、Restore Pods、Install Dependences）を削除
  - xcodebuild コマンドから -workspace オプションを削除し、-scheme のみを使用するように変更
  - xcodebuild に -destination 'generic/platform=iOS' オプションを追加
    - GitHub Actions では実機デバイスが存在しないので、特定のデバイスを指定するのではなく `generic/` をつけて iOS を汎用ターゲットとして指定した
  - WebRTC Non-public API チェックを Swift Package Manager のビルド成果物のパスに変更
  - 不要な Sora.xcodeproj、Podfile、Gemfile、を削除
    - `Sora.xcodeproj` があると、Package.swift の依存関係を参照しないため削除した
    - このリポジトリで CocoaPods を利用しなくなるため、Podfile と Gemfile を削除した
  - @zztkm
- [UPDATE] jazzy の設定ファイルを更新する
  - `swift_build_tool` に `xcodebuild` を指定して、xcodebuild が使われるように設定した
  - CocoaPods 削除に合わせて `xcodebuild_arguments` の更新
    - xcodebuild でのビルドのために `-destination 'generic/platform=iOS'` を追加した
    - Sora.xcworkspace がなくなったため `-workspace` オプションを削除した
    - xcodebuild 側で iOS 向け SDK を決定してくれるため、`-sdk` オプションを削除した
    - xcodebuild 側で Swift のコンパイルが行われるため Swift のバージョン指定は不要と判断し `swift_version` オプションを削除した
  - @zztkm
- [UPDATE] actions/checkout@v4 を @v5 に上げる
  - @torikizi
- [UPDATE] build.yml の `release` job は運用上利用していないため、削除する
  - @torikizi
- [ADD] swift-format と SwiftLint 実行用の Makefile を追加する
  - lint-format.sh で実行していたコマンドを個別に実行できるようにした

## 2025.1.3

**リリース日**: 2025-07-28

- [FIX] Sora の設定が、DataChannel 経由のシグナリングの設定、かつ、WebSocket の切断を Sora への接続が切断したと判断しない設定の場合に、SDP 再交換に失敗することがある問題を修正する
  - WebSocket 経由から DataChannel 経由へのシグナリング切替時に `type: switched` と `type: re-offer` をほぼ同時に受信した際、`type: re-answer` を WebSocket 経由で送信する前に WebSocket を切断してしまい `type: re-answer` の送信に失敗することがあるため
  - DataChannel 経由へのシグナリング切替後でも、まだ WebSocket 経由で送信中のメッセージが存在する可能性を考慮し、余裕を持って切断するために 10 秒の待機時間を設けるようにした
  - WebSocket を切断する前に PeerChannel の接続状態を確認する処理を追加し、既に切断されている場合は WebSocket の切断処理を呼ばないようにした
  - @zztkm

## 2025.1.2

**リリース日**: 2025-05-07

- [FIX] マルチストリーム利用時に SDP 再ハンドシェイク中に SDK が終了処理をした際に EXC_BAD_ACCESS (不正なメモリアクセス) によりクラッシュする問題を修正する
  - SDP 再ハンドシェイク処理である `createAndSendReAnswer` と `createAndSendReAnswerOverDataChannel` で参照カウンタを加算する lock() の呼び出し位置を以下のように変更
    - 変更前: createAnswer 呼び出し前
    - 変更後: createAnswer の引数である handler (クロージャー) 内
  - これにより、SDP 再ハンドシェイク中に SDK が終了処理をした際に不正なメモリアクセスが発生することがなくなった
  - @zztkm

## 2025.1.1

**リリース日**: 2025-01-23

- [FIX] WebRTC m132.6834.5.2 に上げる
  - Apple 非公開 API を利用していたため、App Store Connect へのアップロードに失敗する問題に対応
  - @zztkm

## 2025.1.0

**リリース日**: 2025-01-21

- [UPDATE] WebRTC m132.6834.5.1 に上げる
  - @miosakuma @zztkm
- [UPDATE] システム条件の iOS を 14.0 に上げる
  - IPHONEOS_DEPLOYMENT_TARGET を 14.0 に上げる
  - SwiftPM の platforms の設定を v14 に上げる
  - CocoaPods の platform の設定を 14.0 に上げる
  - libwebrtc の対象バージョンに追従した
    - <https://webrtc.googlesource.com/src/+/9b81d2c954128831c62d8a0657c7f955b3c02d32>
  - @miosakuma
- [UPDATE] SignalingOffer に項目を追加する
  - 追加する項目
    - `version`
    - `simulcastMulticodec`
    - `spotlight`
    - `channelId`
    - `sessionId`
    - `audio`
    - `audioCodecType`
    - `audioBitRate`
    - `video`
    - `videoCodecType`
    - `videoBitRate`
  - @zztkm
- [UPDATE] SignalingNotify に項目を追加する
  - 追加する項目
    - `timestamp`
    - `spotlightNumber`
    - `failedConnectionId`
    - `currentState`
    - `previousState`
  - @zztkm
- [ADD] `ForwardingFilter` に name と priority を追加する
  - @zztkm
- [ADD] シグナリング connect 時にリスト形式の転送フィルターを設定するための項目を追加する
  - `Configuration`, `SignalingConnect` に forwardingFilters を追加する
  - @zztkm


### misc

- [CHANGE] GitHub Actions の ubuntu-latest を ubuntu-24.04 に変更する
  - @voluntas
- [UPDATE] システム条件を変更する
  - iOS 14 以降
  - Xcode 16.0
  - macOS の条件を外す
    - Xcode とほぼ同時更新なので一旦不要と判断
  - @miosakuma
- [UPDATE] GitHub Actions のビルド環境を更新する
  - runner を macos-15 に変更
  - Xcode の version を 16.2 に変更
  - SDK を iOS 18.2 に変更
  - @zztkm
- [UPDATE] jazzy の設定ファイルを更新する
  - `swift_version` を 6.0.3 に変更
  - `xcodebuild_arguments` の iphoneos を 18.2 に変更
  - @zztkm
- [ADD] canary.py を追加する
  - @zztkm

## 2024.3.0

**リリース日**: 2024-09-06

- [CHANGE] `MediaChannelConfiguration` を非推奨にする
  - SDK 内部では利用していないため
  - @zztkm
- [UPDATE] WebRTC m127.6533.1.1 に上げる
  - @miosakuma
  - @zztkm
- [UPDATE] `SignalingOffer` に `simulcast` を追加する
  - @zztkm
- [FIX] SignalingConnect の `metadata`, `signaling_notify_metadata` が nil の場合に {} として送信されてしまう問題を修正する
  - @zztkm
- [FIX] `WrapperVideoEncoderFactory.shared.simulcastEnabled` の値を type: offer の際に設定される simulcast の値で上書きする
  - 認証ウェブフック成功時に払い出された type: offer の `simulcast` の値が反映されない不具合への対応
  - @zztkm
- [FIX] `Configuration.spotlightEnabled` はサイマルキャストを有効化するための条件ではないのに、判定条件に加わっていた問題を修正する
  - `WrapperVideoEncoderFactory.shared.simulcastEnabled` の判定条件から `Configuration.spotlightEnabled` を削除する
  - <https://github.com/shiguredo/sora-ios-sdk/commit/44f3b81fd81694f3f670e3de568afc2a6bab5f9f> の修正漏れ
  - @zztkm
- [FIX] URL 構造体が TURN URI に対応していないのに、URL に変換していたのを修正する
  - 意図しないエスケープが発生しないようにした
  - @zztkm

### misc

- [UPDATE] GitHub Actions の定期実行をやめる
  - build.yml の起動イベントから schedule を削除
  - @zztkm
- [UPDATE] GitHub Actions の Xcode のバージョンを 15.4 にあげる
  - 合わせて iOS の SDK を iphoneos17.5 にあげる
  - @miosakuma
- [UPDATE] CocoaPods のソースリポジトリを GitHub から CDN に変更する
  - CocoaPods 1.8 からソースリポジトリのデフォルトが `https://cdn.cocoapods.org/` になった
  - <https://blog.cocoapods.org/CocoaPods-1.8.0-beta/>
  - @zztkm
- [UPDATE] システム条件を変更する
  - macOS 14.6.1 以降
  - Xcode 15.4
  - WebRTC SFU Sora 2024.1.0 以降
  - @miosakuma

## 2024.2.0

- [CHANGE] シグナリング `connect` メッセージの `libwebrtc` に含まれるバージョン文字列を Android と揃える
  - branch-heads を追加する
  - () 内の libwebrtc バージョンについて最初の 1 文字を削る
  - 送信される文字列は `Shiguredo-build M122 (M122.1.0 6b419a0)` から、`Shiguredo-build M122 (122.6261.1.0 6b419a0)` に変更される
- [UPDATE] WebRTC m122.6261.1.0 に上げる
  - @miosakuma
- [UPDATE] システム条件を変更する
  - macOS 14.4.1 以降
  - Xcode 15.3
  - Swift 5.10
  - @miosakuma

## 2024.1.0

- [CHANGE] SignalingNotify の metadataList を削除する
  - 2022.1.0 の Sora で metadata_list が廃止されたため
  - SignalingNotify の data で値の取得が可能
  - @miosakuma
- [CHANGE] VideoView のバックエンドを RTCEAGLVideoView から RTCMTLVideoView に変更する
  - WebRTC のアップデートに伴い RTCEAGLVideoView が deprecated になったことに伴う修正
  - @miosakuma
- [UPDATE] システム条件を変更する
  - macOS 14.3.1 以降
  - WebRTC SFU Sora 2023.2.0 以降
  - Xcode 15.2
  - Swift 5.9.2
  - CocoaPods 1.15.2 以降
  - @miosakuma
- [UPDATE] CameraVideoCapturer のログを出力する
  - @enm10k
- [UPDATE] WebRTC 121.6167.4.0 に上げる
  - @miosakuma
- [UPDATE] 解像度に qHD (960x540) を追加する
  - @enm10k
- [UPDATE] CocoaPods を v1.15.2 に更新する
  - @enm10k @miosakuma
- [UPDATE] ForwardingFilter に version と metadata　を追加する
  - @enm10k @miosakuma
- [ADD] VideoCodec に H265 を追加する
  - @enm10k
- [ADD] WebRTCConfiguration に degradationPreference を追加する
  - @enm10k
- [FIX] ForwardingFilter の action を未指定にできるようにする
  - @miosakuma
- [FIX] SignalingNotify に項目を追加する
  - sessionId
  - kind
  - destinationConnectionId
  - sourceConnectionId
  - recvConnectionId
  - sendConnectionId
  - streamId
  - @miosakuma

## 2023.3.1

- [FIX] AVCaptureDevice.Format の選択時にフレームレートを考慮するように修正する
  - フレームレートに 60 を設定しても、 AVFrameRateRange が 1-30 の AVCaptureDevice.Format が選択されてしまうケースがあった
  - 修正前は、カメラから同じ解像度の AVCaptureDevice.Format が複数取得された場合、最初に解像度が一致した AVCaptureDevice.Format を選択しており、フレームレートが考慮されていないという問題があった
  - @enm10k

## 2023.3.0

- [CHANGE] `@available(*, unavailable)` は廃止になるため削除する
  - Swift 5.9 以降 `@available(*, unavailable)` が禁止された
  - Sora iOS SDK では廃止となったプロパティに対して `@available(*, unavailable)` を付与していたが、削除した
  - @torikizi
- [CHANGE] `@available(*, deprecated, ... )` としていた非推奨項目を削除する
  - 非推奨であった項目について削除に移行する
  - 移行方法については <https://sora-ios-sdk.shiguredo.jp/> の移行ドキュメントに記載されている
  - @torikizi
- [CHANGE] 廃止された `onConnectHandler` を `onConnect` に置き換える
  - すでに廃止済みの `onConnectHandler` が残っていたので、`onConnect` に置き換えた
  - `PeerChannel.swift` と `SignalingChannel.swift` 以外はすでに `onConnect` に置き換えていた
  - @torikizi
- [UPDATE] WebRTC 116.5845.6.1 に上げる
  - @miosakuma
- [FIX] `MediaChannel` の `connectionCount`, `publisherCount`, `subscriberCount` に値が設定されない不具合を修正する
  - Sora のシグナリングメッセージから channel_upstream_connections, channel_downstream_connections が廃止された契機で値が設定されなくなっていた
  - Sora のシグナリングメッセージ、channel_sendrecv_connections, channel_sendonly_connections, channel_recvonly_connections, channel_connections を元に値を設定するよう修正
  - @miosakuma

## 2023.2.0

- [UPDATE] システム条件を変更する
  - macOS 13.4.1 以降
  - WebRTC SFU Sora 2023.1.0 以降
  - Xcode 14.3.1
  - Swift 5.8.1
  - CocoaPods 1.12.1 以降
  - @miosakuma
- [UPDATE] WebRTC 115.5790.7.0 に上げる
  - @szktty @miosakuma
- [ADD] 転送フィルター機能を追加する
  - `Configuration` に `forwardingFilter` を追加する
  - @szktty
- [ADD] 映像コーデックパラメーターの設定を追加する
  - `Configuration` に `videoVp9Params`, `videoAv1Params`, `videoH264Params` を追加する
  - @miosakuma
- [ADD] サイマルキャストを VP9 / AV1 に対応する
  - @szktty

## 2023.1.0

- [UPDATE] WebRTC 112.5615.1.0 に上げる
  - @miosakuma
- [UPDATE] システム条件を変更する
  - macOS 13.3 以降
  - Xcode 14.3
  - Swift 5.8
  - WebRTC SFU Sora 2022.2.0 以降
  - @miosakuma
- [UPDATE] `CameraSettings` の `Resolution` に `uhd2160p`, `uhd3024p` を追加する
  - @miosakuma
- [ADD] `Configuration` に `audioStreamingLanguageCode` を追加する
  - @miosakuma
- [FIX] m107.5304.4.1 の利用時、シグナリング時に EXEC_BAD_ACCESS が発生する事象を修正する
  - `RTCPeerConnection.offer()` に渡すブロック内で `RTCPeerConnection.close()` を呼んでいるのが原因だと思われるため、 async/await を使って offer() の終了を待ってから close() する
  - `RTCPeerConnection.offer()` の実行が非同期で行われるようになるが、 `NativePeerChannelFactory.createClientOfferSDP()` の用途では問題ない
  - @szktty

## 2022.6.0

- [CHANGE] bitcode を無効にする
  - WebRTC 105.5195.0.0 より bitcode が廃止になりました。bitcode を無効にしてビルドをする必要があります
  - @miosakuma
- [CHANGE] 対応アーキテクチャから x86_64 を無効にする
  - @miosakuma
- [UPDATE] WebRTC 105.5195.0.0 に上げる
  - @miosakuma
- [UPDATE] システム条件を変更する
  - macOS 12.6 以降
  - Xcode 14.0
  - Swift 5.7
  - CocoaPods 1.11.3 以降
  - @miosakuma

## 2022.5.0

- [UPDATE] WebRTC 104.5112.8.0 に上げる
  - @miosakuma
- [ADD] HTTP プロキシに対応する
  - @enm10k

## 2022.4.0

- [CHANGE] mid を必須にする
  - この修正の結果、 type: offer に mid が含まれない場合は、エラーになります
  - @enm10k
- [CHANGE] `Configuration.spotlightEnabled == .enabled` の際に、自動的にサイマルキャストを有効化しない
  - サイマルキャストを有効化する場合は明示的に `Configuration.simulcastEnabled == true` を設定してください
  - @enm10k
- [UPDATE] システム条件を変更する
  - macOS 12.3 以降
  - WebRTC SFU Sora 2022.1.0 以降
  - @miosakuma
- [UPDATE] WebRTC 103.5060.4.0 に上げる
  - @miosakuma
- [ADD] Sora の bundle_id に対応する
  - `Configuration.bundleId` を追加する
  - @enm10k

## 2022.3.0

- [UPDATE] システム条件を変更する
  - Xcode 13.4
  - Swift 5.6.1
  - @miosakuma
- [UPDATE] WebRTC 102.5005.7.6 に上げる
  - @miosakuma
- [UPDATE] mid に対応する

## 2022.2.1

- [UPDATE] App Store Connect に bitcode を有効にしてバイナリをアップロードするとエラーになる問題の暫定回避策として、 WebRTC 97.4692.4.0 に下げる
  - @miosakuma

## 2022.2.0

- [CHANGE] DataChannel 経由で受信したメッセージのうち label が signaling, push, notify のものは `MediaChannelHandlers.onReceiveSignaling` が呼ばれるように修正する
  - @enm10k
- [CHANGE] `MediaChannel.connectedUrl`を更新するタイミングを修正する
  - type: connect を送信するタイミングで `MediaChannel.connectedUrl` を更新していたが、 type: offer を受信したタイミングで値を更新するように修正
  - @enm10k
- [UPDATE] WebRTC 99.4844.1.0 に上げる
  - @miosakuma
- [ADD] メッセージング機能に対応する
  - @enm10k
- [ADD] `MediaChannel.contactUrl` を追加する
  - `MediaChannel.contactUrl` は、最初に type: connect メッセージを送信した Sora のシグナリング URL
  - @enm10k

## 2022.1.1

- [FIX] Sora との接続確立後に WebSocket のエラーが発生した場合、 エラーが正しく伝搬されず、終了処理が実行されないため修正する
  - 接続確立後に WebSocket のエラーが発生した場合、 Sora との接続を切断して終了処理を行うのが正しい処理です
  - 詳細な仕様は <https://sora-doc.shiguredo.jp/SORA_CLIENT> に記載されています
  - @enm10k

## 2022.1.0

- [CHANGE] スポットライトレガシーを削除する
  - @miosakuma
- [CHANGE] WebSocketChannel プロトコルを廃止する
  - `Configuration.webSocketChannelType` を廃止する
  - `Configuration.allowsURLSessionWebSocketChannel` を廃止する
  - `WebSocketChannelHandlers.onDisconnect` を廃止する
  - `WebSocketChannelHandlers.onPong` を廃止する
  - `WebSocketChannelHandlers.onSend` を廃止する
  - `MediaChannel.webSocketChannel` を廃止する
  - `WebSocketChannelHandlers` を廃止する
  - @enm10k
- [CHANGE] Starscream を削除して、 URLSessionWebSocketTask をデフォルトで使用する
  - @enm10k
- [CHANGE] サポートする iOS のバージョンを 13 以上に変更する
  - @enm10k
- [CHANGE] `MediaChannel.native` の型を `RTCPeerConnection` から `RTCPeerConnection?` に変更する
  - PeerChannel で force unwrapping している箇所を修正する際に、併せて修正した
  - @enm10k
- [UPDATE] システム条件を変更する
  - macOS 12.2 以降
  - Xcode 13.2
  - Swift 5.5.2
  - @miosakuma
- [UPDATE] WebRTC 98.4758.0.0 に上げる
  - @miosakuma
- [UPDATE] MediaStream から MediaChannel にアクセスできるようにする
  - @enm10k
- [ADD] 複数シグナリング URL の指定に対応する
  - `Configuration.url` を廃止して `Configuration.urlCandidates` を追加する
  - `MediaChannel.connectedUrl` を追加する
  - @enm10k
- [ADD] type: rediret に対応する
  - @enm10k
- [FIX] CameraVideoCapturer で force unwrapping していた箇所を修正する
  - @enm10k
- [FIX] VideoView に debugMode = true を設定した際にメモリー・リークが発生する問題を修正する
  - @szktty @enm10k

## 2021.3.1

- [FIX] RTCPeerConnectionState が .failed に遷移した際の切断処理中にクラッシュする問題を修正する
  - BasicPeerChannelContext と PeerChannel の循環参照を防ぐために弱参照を利用していましたが、それが原因で BasicPeerChannelContext より先に PeerChannel が解放されるケースがあり、クラッシュの原因となっていました
  - @enm10k
- [FIX] DataChannel クラスで利用しているデータ圧縮/復号処理にメモリー・リークがあったので修正する
  - @enm10k

## 2021.3.0

- [CHANGE] PeerChannel, SignalingChannel protocol を削除する
  - `Configuration.peerChannelType` を廃止
  - `Configuration.signalingChannelType` を廃止
  - `Configuration.peerChannelHandlers` を廃止
  - `Configuration.signalingChannelHandlers` を廃止
  - `MediaChannel.native` を追加
  - `MediaChannel.webSocketChannel` を追加
  - @szktty @enm10k
- [UPDATE] システム条件を変更する
  - macOS 12.0 以降
  - Xcode 13.1
  - Swift 5.5
  - CocoaPods 1.11.2
  - @miosakuma
- [UPDATE] WebRTC 95.4638.3.0 に上げる
  - @miosakuma
- [ADD] DataChannel シグナリングに対応する
  - `Configuration.dataChannelSignaling` を追加
  - `Configuration.ignoreDisconnectWebSocket` を追加
  - @szktty @enm10k
- [FIX] Sora 接続時に audioEnabled = false を設定すると answer 生成に失敗してしまう問題についてのワークアラウンドを削除する
  - @miosakuma

## 2021.2.1

- [FIX] Swift Package Manager に対応するためバージョニングを修正
  - @miosakuma

## 2021.2

- [CHANGE] 接続開始時のカメラ・デバイスを指定可能にする
  - `Configuration.cameraSettings.position` に `.front` または `.back` を設定して、接続開始時のカメラ・デバイスを指定します
  - この修正に伴い、以下の API が変更されました
    - `CameraVideoCapturer` の API を破壊的に変更
    - `CameraVideoCapturer.Settings` を `CameraSettings` にリネーム
    - `VideoCapturerHandlers` を `CameraVideoCapturerHandlers` にリネーム
    - `VideoCapturer` を廃止
    - `VideoCapturerDevice` を廃止
    - `CameraPosition` を廃止
    - `Configuration.videoCapturerDevice` を廃止
    - `MediaStream.videoCapturer` を廃止
  - @szktty @enm10k
- [UPDATE] Swift Package Manager に対応する
  - @miosakuma @enm10k
- [UPDATE] WebRTC 93.4577.8.0 に上げる
  - @miosakuma
- [UPDATE] システム条件を変更する
  - iOS 12.1 以降
  - @miosakuma
- [UPDATE] Starscream のバージョンを 4.0.4 に更新する
  - @szktty @enm10k
- [UPDATE] シグナリング・メッセージ re-offer, re-answer に対応する
  - @enm10k
- [UPDATE] AES-GCM を有効にする
  - @enm10k
- [UPDATE] SoraDispatcher を追加する
  - libwebrtc 内部で利用されているディスパッチ・キューをラップし、 SDK のユーザーから利用しやすくした
  - @szktty @enm10k
- [FIX] 接続、切断の検知に RTCPeerConnectionState を参照する
  - @enm10k
- [FIX] 接続終了後に MediaChannel のメモリが解放されずに残り続ける事象を修正する
  - @szktty

## 2021.1

- [CHANGE] スポットライトに関する API を変更する
  - Sora のスポットライトレガシー機能を利用するための API を `Sora.useSpotlightLegacy()` に変更
  - `Configuration.activeSpeakerLimit` を非推奨にして、 `Configuration.spotlightNumber` に変更
  - `Configuration.spotlightFocusRid` を追加
  - `Configuration.spotlightUnfocusRid` を追加
  - @enm10k
- [CHANGE] シグナリングに含まれる JSON 型のフィールドを JSONSerialization でデコードする
  - フィールドの型を SignalingMetadata から Any? に変更したため、任意の型にキャストして利用することとなる
  - 対象のフィールド
    - `SignalingNotifyConnection.metadata`
    - `SignalingOffer.metadata`
    - `SignalingPush.data`
  - 修正にともない、 `SignalingClientMetadata` を `SignalingNotifyMetadata` にリネームする
  - @enm10k
- [CHANGES] type: notify のシグナリング・メッセージに対応する struct として SignalingNotify を追加する
  - event_type 毎に定義されていた以下の struct を廃止し、 SignalingNotify に統合する
    - `SignalingNotifyConnection`
    - `SignalingNotifySpotlightChanged`
    - `SignalingNotifyNetworkStatus`
  - @enm10k
- [CHANGE] サイマルキャストのオプションを Sora のアップデートへ追従する
  - `SimulcastQuality` を削除し、 `SimulcastRid` を追加する
  - `Configuration.simulcastQuality` を削除し、 `simulcastRid` を追加する
  - `SignalingConnect.simulcastQuality` を削除し、 `simulcastRid` を追加する
  - @szktty
- [CHANGE] DeviceModel を廃止し、 hw.machine の結果を表示する
  - @enm10k
- [UPDATE] システム条件を変更する
  - Xcode 12.5
  - Swift 5.4
  - CocoaPods 1.10.1
  - @miosakuma
- [UPDATE] サイマルキャストで VP8 / H.264 (ハードウェアアクセラレーション含む) に対応する
  - @szktty @enm10k
- [UPDATE] WebRTC 91.4472.9.1 に上げる
  - @enm10k
- [UPDATE] AV1 に対応する
  - @enm10k
- [ADD] libwebrtc のログレベルを設定する API を追加
  - `Sora.setWebRTCLogLevel(_:)`
  - @szktty
- [FIX] SignalingNotify に漏れていたフィールドを追加する
  - `SignalingNotify.authnMetadata`
  - `SignalingNotify.authzMetadata`
  - `SignalingNotify.data`
  - `SignalingNotify.turnTransportType`
  - @enm10k
- [FIX] サイマルキャストのパラメーター active: false が無効化されてしまう問題を修正する
  - @enm10k
- [FIX] WebSocketChannel 切断時に MediaChannel を切断する処理が漏れていたので追加する
  - @enm10k

## 2020.7.2

- [ADD] VideoView に解像度とフレームレートを表示するデバッグモードを追加する
  - `VideoView.debugMode` を追加
  - @szktty
- [FIX] SignalingConnect に clientId が漏れていたので追加する
  - @enm10k

## 2020.7.1

- [CHANGE] API: スポットライトに関する API
  - `Configuration.Spotlight`: 追加
  - `Configuration.spotlightEnabled`: 型を `Spotlight` に変更
  - @szktty
- [FIX] スポットライトレガシー機能に対応する
  - @szktty

## 2020.7

- [CHANGE] `AudioMode.swift` がターゲット含まれておらずビルドできなかった事象を修正する
  - @szktty
- [UPDATE] WebRTC 86.4240.10.0 に上げる
  - @szktty

## 2020.6

- [CHANGE] API: スポットライトに関する API
  - `Configuration.spotlight`: 非推奨
  - `Configuration.spotlightEnabled`: 追加
  - `Configuration.activeSpeakerLimit`: 追加
  - @szktty
- [CHANGE] API: 音声モードに関する API
  - `Sora.setAudioMode(_:options:)`: 追加
  - `AudioMode`: 追加
  - `AudioOutput`: 追加
  - @szktty
- [UPDATE] システム条件を更新する
  - Xcode 12.0
  - Swift 5.3
  - CocoaPods 1.9.3
  - @szktty
- [UPDATE] WebRTC M86 に対応する
  - @szktty
- [FIX] API: `Sora.connect()`: タイムアウト時にハンドラが実行されない事象を修正する
  - @szktty

## 2020.5

- [CHANGE] シグナリング pong に統計情報を含める
  - @szktty
- [CHANGE] API: 次のイベントハンドラのクラスにコンストラクタを追加する
  - `MediaChannelHandlers`
  - `MediaStreamHandlers`
  - `PeerChannelHandlers`
  - `SignalingChannelHandlers`
  - `SoraHandlers`
  - `VideoCapturerHandlers`
  - `WebSocketChannelHandlers`
  - @itoyama @szktty
- [UPDATE] システム条件を更新する
  - Xcode 11.6
  - Swift 5.2.4
  - WebRTC SFU Sora 2020.1 以降
  - @szktty
- [UPDATE] WebRTC M84 に対応する
  - @szktty
- [FIX] API: `Sora.connect()`: 接続先ホストが存在しない場合にハンドラが実行されない事象を修正する
  - @szktty

## 2020.4.1

- [FIX] 受信したシグナリングの role が `sendonly`, `recvonly`, `sendrecv` の場合にデコードに失敗する事象を修正する
  - @szktty
- [FIX] API: `MediaChannel`: `senderStream`: ストリーム ID が接続時に指定した配信用ストリーム ID と一致するストリームを返すようにする (変更前はカメラのストリームを返した)
  - @szktty
- [FIX] API: `MediaChannel`: `receiverStreams`: `senderStream` 以外のストリームを返すようにする (変更前はカメラ以外のストリームを返した)
  - @szktty

## 2020.4

- [CHANGE] iOS 13 以降の場合に URLSession を使って WebSocket 通信を行うようにする
  - @szktty
- [CHANGE] Plan B に関連する API を削除する
  - @szktty
- [CHANGE] シグナリングで送信する JSON にて、 role を upstream/downstream のどちらかで出力するようにする
  - @szktty
- [CHANGE] シグナリングの offer/update/ping を peer connection の状態に関わらず処理する
  - @szktty
- [CHANGE] 端末情報を追加する (iPhone 11, iPhone 11 Pro, iPhone1 11 Pro Max, iPad 7th)
  - @szktty
- [CHANGE] ログに出力される WebSocket のエラー内容を詳細にする
  - @szktty
- [CHANGE] API: `MediaChannel`: `senderStream` プロパティを追加する
  - @szktty
- [CHANGE] API: `MediaChannel`: `receiverStreams` プロパティを追加する
  - @szktty

## 2020.3

- [FIX] マイクが初期化されない事象を修正する
  - @szktty

## 2020.2

- [CHANGE] 受信時にマイクのパーミッションを要求しないようにする
  - @szktty
- [FIX] `Sora.remove(mediaChannel:)` 実行時に `onRemoveMediaChannel` が呼ばれない事象を修正する
  - @tamiyoshi-naka @szktty

## 2020.1

本バージョンよりバージョン表記を「リリース年.リリース回数」に変更する

- [CHANGE] Carthage の使用を止める
  - @szktty
- [CHANGE] シグナリングに含める各種バージョン情報を変更する
  - @szktty
- [CHANGE] API: SocketRocket の使用を止めて Starscream を採用する
  - @szktty
- [CHANGE] API: イベントハンドラのプロパティ名を短縮する
  - @szktty
- [CHANGE] API: `Configuration`: `init(url:channelId:role:)` を非推奨にする
  - @szktty
- [CHANGE] API: `Configuration`: `init(url:channelId:role:multistreamEnabled:)` を追加する
  - @szktty
- [CHANGE] API: `Configuration`: `webSocketChannelHandlers`: プロパティを追加する
  - @szktty
- [CHANGE] API: `Configuration`: `multistreamEnabled`: プロパティを追加する
  - @szktty
- [CHANGE] API: `Role`: Sora の仕様に合わせて `sendonly`, `recvonly`, `sendrecv` を追加する
  - @szktty
- [CHANGE] API: `Role`: `publisher`, `subscriber`, `group`, `groupSub` を非推奨にする
  - @szktty
- [UPDATE] システム条件を更新する
  - Xcode 11.3
  - CocoaPods 1.8.4 以降
  - WebRTC SFU Sora 19.10.3 以降
  - @szktty
- [UPDATE] WebRTC M79 に対応する
  - @szktty

## 2.6.0

- [UPDATE] システム条件を更新する
  - macOS 10.15 以降
  - Xcode 11.1
  - @szktty
- [UPDATE] WebRTC M78 に対応する
  - @szktty

## 2.5.0

- [UPDATE] システム条件を更新する
  - Xcode 11
  - Swift 5.1
  - @szktty

## 2.4.1

- [CHANGE] 依存するライブラリを変更する (`Cartfile`)
  - sora-webrtc-ios 76.3.1 -> shiguredo-webrtc-ios 76.3.1
  - @szktty
- [CHANGE] 対応アーキテクチャから armv7 を外する
  - @szktty
- [ADD] 対応アーキテクチャに x86_64 を追加する (シミュレーターの動作は未保証)
  - @szktty
- [ADD] シグナリングに SDK と端末の情報を含めるようにする
  - @szktty

## 2.4.0

- [CHANGE] VAD 機能を削除する
  - @szktty
- [CHANGE] API: シグナリングに関する API の名前を変更する
  - `SignalingMessage` -> `Signaling`
  - `SignalingNotificationEventType` -> `SignalingNotifyEventType`
  - `SignalingConnectMessage` -> `SignalingConnect`
  - `SignalingOfferMessage` -> `SignalingOffer`
  - `SignalingOfferMessage.Configuration` -> `SignalingOffer.Configuration`
  - `SignalingPongMessage` -> `SignalingPong`
  - `SignalingPushMessage` -> `SignalingPush`
  - @szktty
- [UPDATE] システム条件を更新する
  - Xcode 10.3
  - @szktty
- [UPDATE] WebRTC M76 に対応する
  - @szktty
- [ADD] サイマルキャスト機能に対応する
  - @szktty
- [ADD] スポットライト機能に対応する
  - @szktty
- [ADD] 音声ビットレートの指定に対応する
  - @szktty
- [ADD] シグナリングのメタデータに対応する
  - @szktty
- [ADD] API: `Configuration`: `audioBitRate` プロパティを追加する
  - @szktty
- [ADD] API: `Configuration`: `maxNumberOfSpeakers` プロパティを削除する
  - @szktty
- [ADD] API: `Configuration`: `simulcastEnabled` プロパティを追加する
  - @szktty
- [ADD] API: `Configuration`: `simulcastQuality` プロパティを追加する
  - @szktty
- [ADD] API: `Configuration`: `spotlight` プロパティを追加する
  - @szktty
- [ADD] API: `SimulcastQuality`: 追加する
  - @szktty
- [ADD] API: `SignalingAnswer`: 追加する
  - @szktty
- [ADD] API: `SignalingCandidate`: 追加する
  - @szktty
- [ADD] API: `SignalingClientMetadata`: 追加する
  - @szktty
- [ADD] API: `SignalingMetadata`: 追加する
  - @szktty
- [ADD] API: `SignalingNotifyConnection`: 追加する
  - @szktty
- [ADD] API: `SignalingNotifyNetworkStatus`: 追加する
  - @szktty
- [ADD] API: `SignalingNotifySpotlightChanged`: 追加する
  - @szktty
- [ADD] API: `SignalingOffer.Encoding`: 追加する
  - @szktty
- [ADD] API: `SignalingUpdate`: 追加する
  - @szktty
- [ADD] API: `Signaling`: 追加する
  - @szktty

## 2.3.2

- [CHANGE] API: `SDPSemantics`: `case default` を削除する
  - @szktty
- [CHANGE] SDP セマンティクスのデフォルトを Unified Plan に変更する
  - @szktty
- [ADD] API: シグナリング "notify" の "connection_id" プロパティに対応する
  - @szktty
- [ADD] API: `SignalingNotifyMessage`: `connectionId` プロパティを追加する
  - @szktty
- [FIX] 接続状態によってシグナリング "notify" が無視される現象を修正する
  - @szktty

## 2.3.1

- [FIX] グループ (マルチストリーム) 時、映像を無効にする状態で接続すると落ちる現象を修正する
  - @szktty

## 2.3.0

- [CHANGE] マルチストリーム時に強制的に Plan B に設定していたのを止めた
  - @szktty
- [CHANGE] 未知のシグナリングメッセージを受信するら例外を発生するように変更する
  - @szktty
- [UPDATE] システム条件を更新する
  - WebRTC SFU Sora 19.04.0 以降
  - macOS 10.14.4 以降
  - Xcode 10.2
  - Swift 5
  - @szktty
- [ADD] シグナリング "notify" の次のイベントに対応する
  - "spotlight.changed"
  - "network.status"
  - @szktty

## 2.2.1

- [UPDATE] システム条件を更新する
  - WebRTC SFU Sora 18.10.0 以降
  - macOS 10.14 以降
  - iOS 10.0
  - Xcode 10.1
  - Swift 4.2.1
  - @szktty
- [ADD] シグナリング "push" に対応する
  - @szktty
- [FIX] シグナリング "notify" に含まれるメタデータが解析されていない現象を修正する
  - @szktty

## 2.2.0

- [UPDATE] システム条件を更新する
  - iOS 12.0
  - Xcode 10.0
  - Swift 4.2
  - @szktty
- [UPDATE] API: `Sora`: `connect(configuration:webRTCConfiguration:handler:)`: 実行中に接続の試行をキャンセル可能にする
  - @szktty
- [ADD] API: `ConnectionTask`: 追加する
  - @szktty

## 2.1.3

- [UPDATE] システム条件を更新する
  - macOS 10.13.6 以降
  - Xcode 9.4
  - Swift 4.1
  - @szktty
- [FIX] MediaChannel: 接続解除後、サーバーにしばらく接続が残る可能性がある現象を修正する
  - @szktty

## 2.1.2

- [UPDATE] WebRTC M66 に対応する
  - @szktty
- [UPDATE] WebRTC SFU Sora 18.04 以降に対応する
  - @szktty

## 2.1.1

- [CHANGE] API: `MediaStream`: `audioVolume` プロパティを非推奨にする
  - @szktty
- [UPDATE] システム条件を更新する
  - macOS 10.13.2 以降
  - Xcode 9.3
  - Swift 4.1
  - Carthage 0.29.0 以降、または CocoaPods 1.4.0 以降
  - WebRTC SFU Sora 18.02 以降
  - @szktty
- [ADD] API: `MediaStream`: `remoteAudioVolume` プロパティを追加する
  - @szktty
- [FIX] API: `MediaStream`: 配信中に `videoEnabled` プロパティまたは `audioEnabled` プロパティで映像か音声を無効にすると、有効に戻しても他のクライアントに配信が再開されない現象を修正する
  - @szktty
- [FIX] API: `WebRTCInfo`: `shortRevision`: 戻り値の文字列が 7 桁でない現象を修正する
  - @szktty

## 2.1.0

- [ADD] 視聴のみのマルチストリームに対応する
  - @szktty
- [ADD] 音声検出による映像の動的切替に対応する
  - @szktty
- [ADD] API: `Role`: `.groupSub` を追加する
  - @szktty
- [ADD] API: `Configuration`: `maxNumberOfSpeakers` プロパティを追加する
  - @szktty
- [ADD] API: `SignalingConnectMessage`: `maxNumberOfSpeakers` プロパティを追加する
  - @szktty

## 2.0.4

- [UPDATE] WebRTC M64 に対応する
  - @szktty

## 2.0.3

- [CHANGE] API: `SoraError`: WebSocket に関するエラーを次の二つに分割する
  - `webSocketClosed(statusCode:reason:)`
  - `webSocketError()`
  - @szktty
- [CHANGE] API: `WebSocketChannelHandlers`: `onFailureHandler` を削除する
  - @szktty
- [CHANGE] API: `SignalingChannelHandlers`: `onFailureHandler` を削除する
  - @szktty
- [CHANGE] API: `PeerChannelHandlers`: `onFailureHandler` を削除する
  - @szktty
- [CHANGE] API: `MediaChannelHandlers`: `onFailureHandler` を削除する
  - @szktty
- [UPDATE] WebRTC M63 に対応する
  - @szktty
- [UPDATE] SDWebImage 4.2.2 に対応する
  - @szktty
- [ADD] API: `WebSocketChannelHandlers`: `onDisconnectHandler` を追加する
  - @szktty
- [ADD] API: `SignalingChannelHandlers`: `onDisconnectHandler` を追加する
  - @szktty
- [ADD] API: `PeerChannelHandlers`: `onDisconnectHandler` を追加する
  - @szktty
- [FIX] API: `MediaChannel`: `PeerChannel` の接続解除時に `MediaChannel` の状態が接続解除にならない現象を修正する
  - @szktty

## 2.0.2

- [ADD] connect シグナリングメッセージに Offer SDP を含めるようにする
  - @szktty
- [ADD] API: MediaStreamAudioVolume: 追加する
  - @szktty
- [ADD] API: MediaStream: audioVolume プロパティを追加する
  - @szktty
- [FIX] API: MediaStream: videoEnabled: 映像をオフにしても VideoView に反映されない現象を修正する
  - @szktty
- [FIX] API: MediaStream: audioEnabled: 音声の可否がサブスクライバーに反映されない現象を修正する
  - @szktty

## 2.0.1

- [UPDATE] Xcode 9.1 に対応する
  - @szktty
- [ADD] API: MediaStream: 接続中に映像と音声の送受信を停止・再開するプロパティを追加する
  - @szktty
- [ADD] API: MediaStreamHandlers: 追加する
  - @szktty

## 2.0.0

設計と API を大きく見直した。

- [CHANGE] 依存するフレームワークから Unbox.framework を削除する
  - @szktty
- [CHANGE] WebRTC のネイティブ API (主にクラスやプロトコル名の接頭辞が `RTC` の API) を非公開にする
  - @szktty
- [CHANGE] 通信を行うオブジェクト (WebSocket 接続、シグナリング接続、ピア接続、メディアストリーム) をプロトコルに変更する (デフォルトの実装は `private`)
  - @szktty
- [CHANGE] 内部で使用する WebSocket の API (SRWebSocket.framework の API) を非公開にする
  - @szktty
- [UPDATE] WebRTC M62 に対応する
  - @szktty
- [UPDATE] アーキテクチャ armv7 に対応する
  - @szktty
- [UPDATE] iOS 11 に対応する
  - @szktty
- [UPDATE] Xcode 9 に対応する
  - @szktty
- [UPDATE] Swift 4 に対応する
  - @szktty
- [UPDATE] クライアントの設定を `Configuration` にまとめる
  - @szktty
- [ADD] ロールについて、 "パブリッシャー (Publisher)" と "サブスクライバー (Subscriber)" に加えて、マルチストリームで通信を行う "グループ (Group)" を追加する
  - @szktty
- [ADD] 任意の映像キャプチャーの使用を可能にする
  - @szktty
- [ADD] `CMSampleBuffer` を映像フレームとして使用可能にする
  - @szktty
- [ADD] 映像フレームの編集を可能にする
  - @szktty

### API

- [CHANGE] 次のクラス、構造体、列挙体、プロトコルを削除する
  - `Attendee`: 同等の機能を `MediaChannel` に実装する
  - `BuildInfo`: 同等の機能を `WebRTCInfo` に実装する
  - `Connection`: パブリッシャーとサブスクライバーをそれぞれ独立させたため削除する
  - `ConnectionController`: 同等の機能を削除する
  - `ConnectionController.Request`
  - `ConnectionController.Role`
  - `ConnectionController.StreamType`
  - `ConnectionError`: 同等の機能を `SoraError` に実装する
  - `Event`: 各イベントをイベントハンドラのみで扱うようにする
  - `Event.EventType`
  - `EventLog`: ロギング機能を削除する
  - `MediaConnection`: 同等の機能を `MediaChannel` に実装する
  - `MediaPublisher`: パブリッシャーを `MediaChannel` で扱うようにするため削除する
  - `MediaSubscriber`: サブスクライバーを `MediaChannel` で扱うようにするため削除する
  - `MediaOption`: 同等の機能を `Configuration` に実装する
  - `Message`: 同等の機能を `SignalingMessage` に実装する
  - `Message.MessageType`
  - `Messagable`
  - `PeerConnection`: 同等の機能を `PeerChannel` に定義する
  - `PeerConnectionEventHandlers`: 同等の機能を `PeerChannelHandlers` に実装する
  - `SignalingEventHandlers`: 同等の機能を `SignalingChannelHandlers` に実装する
  - `SignalingNotify`: 同等の機能を `SignalingNotifyMessage` に実装する
  - `SignalingSnapshot`: 同等の機能を `SignalingSnapshotMessage` に実装する
  - `VideoFrameHandle`: 同等の機能を `VideoFrame` に実装する
  - `WebSocketEventHandlers`: 同等の機能を `WebSocketChannelHandlers` に実装する
  - @szktty
- [CHANGE] `Notification` の使用を中止し、次の関連する構造体と列挙体を削除する
  - `Connection.NotificationKey`
  - `Connection.NotificationKey.UserInfo`
  - `MediaConnection.NotificationKey`
  - `MediaConnection.NotificationKey.UserInfo`
  - `MediaStream.NotificationKey`
  - `MediaStream.NotificationKey.UserInfo`
  - @szktty
- [CHANGE] `AudioCodec`
  - `.Opus` を `.opus` に変更する
  - `.PCMU` を `.pcmu` に変更する
  - @szktty
- [CHANGE] `MediaStream`
  - クラスからプロトコルに変更し、 API を一新する
- [CHANGE] `VideoCodec`
  - `.VP8` を `.vp8` に変更する
  - `.VP9` を `.vp9` に変更する
  - `.H264` を `.h264` に変更する
  - @szktty
- [CHANGE] `VideoFrame`
  - プロトコルから列挙体に変更し、 API を一新する
  - @szktty
- [CHANGE]] `VideoRenderer`
  - `onChangedSize(_:)` を `onChange(size:)` に変更する
  - `renderVideoFrame(_:)` を `render(videoFrame:)` に変更する
  - @szktty
- [ADD] 次のクラスを追加する
  - `CameraVideoCapturer`
  - `CameraVideoCapturer.Settings`
  - `ICECandidate`
  - `ICEServerInfo`
  - `MediaChannel`
  - `MediaChannelHandlers`
  - `PeerChannelHandlers`
  - `SignalingChannelHandlers`
  - `Sora`
  - `SoraHandlers`
  - `VideoCapturerHandlers`
  - `WebSocketChannelHandlers`
  - @szktty
- [ADD] 次の構造体を追加する
  - `Configuration`
  - `MediaConstraints`
  - `SignalingConnectMessage`
  - `SignalingNotifyMessage`
  - `SignalingOfferMessage`
  - `SignalingOfferMessage.Configuration`
  - `SignalingPongMessage`
  - `SignalingSnapshotMessage`
  - `SignalingUpdateOfferMessage`
  - `Snapshot`
  - `WebRTCConfiguration`
  - `WebRTCInfo`
  - @szktty
- [ADD] 次の列挙体を追加する
  - `ConnectionState`
  - `ICETransportPolicy`
  - `LogLevel`
  - `NotificationEvent`
  - `SignalingNotificationEventType`
  - `SignalingMessage`
  - `SignalingRole`
  - `SoraError`
  - `TLSSecurityPolicy`
  - `VideoCapturerDecive`
  - `VideoFrame`
  - `WebSocketMessage`
  - `WebSocketMessageStatusCode`
  - @szktty
- [ADD] 次のプロトコルを追加する
  - `MediaStream`
  - `PeerChannel`
  - `SignalingChannel`
  - `VideoCapturer`
  - `ViderFilter`
  - `WebSocketChannel`
  - @szktty
- [ADD] `Role`
  - `.group` を追加する
  - @szktty

## 1.2.5

- [FIX] CircleCI でのビルドエラーを修正する
  - @szktty

## 1.2.4

- [CHANGE] API: MediaOption を struct に変更する
  - @szktty
- [CHANGE] API: ConnectionController: ロールとストリーム種別の選択制限を削除する
  - @szktty
- [UPDATE] armv7 に対応する
  - @szktty
- [FIX] API: マルチストリーム時、配信者のストリームが二重に生成されてしまう現象を修正する
  - @szktty

## 1.2.3

- [UPDATE] API: VideoView: `contentMode` に応じて映像のサイズを変更するようにする
  - @szktty
- [FIX] API: 残っていたデバッグプリントを削除する
  - @szktty

## 1.2.2

- [UPDATE] API: 一部の静的変数を定数に変更する
  - @szktty
- [FIX] API: VideoView: メモリー解放時に Key-Value Observing に関する例外が発生する現象を修正する
  - @szktty
- [FIX] API: VideoView: メモリー解放時にクラッシュする現象を修正する
  - @szktty

## 1.2.1

- [FIX] API: ConnectionController: 指定する映像・音声コーデックが UI とシグナリングに反映されない現象を修正する
  - @szktty

## 1.2.0

- [CHANGE] API: VideoFrame
  - `var width`: `Int32` -> `Int`
  - `var height`: `Int32` -> `Int`
  - `var timestamp`: `CMTime` -> `CMTime?`
  - @szktty
- [CHANGE] API: VideoFrameHandle: 次のプロパティ名を変更する
  - `case webRTC` -> `case WebRTC`
  - @szktty
- [UPDATE] WebRTC M60 に対応する
  - @szktty
- [UPDATE] Bitcode に対応する
  - @szktty
- [UPDATE] スナップショットに対応する
  - @szktty
- [UPDATE] API: VideoView: スナップショットの描画に対応する
  - @szktty
- [ADD] リンクするフレームワークに SDWebImage.framework を追加する
  - @szktty
- [ADD] API: Event.EventType: 次のケースを追加する
  - `case Snapshot`
  - @szktty
- [ADD] API: MediaOption: 次のプロパティを追加する
  - `var snapshotEnabled`
  - @szktty
- [ADD] API: SignalingEventHandlers: 次のメソッドを追加する
  - `func onSnapshot(handler: (SignalingSnapshot) -> Void)`
  - @szktty
- [ADD] API: SignalingSnapshot: 追加する
  - @szktty
- [ADD] API: Snapshot: 追加する
  - @szktty
- [ADD] API: VideoFrameHandle: 次のプロパティを追加する
  - `case snapshot`
  - @szktty
- [ADD] API: ConnectionController: スナップショットの項目を追加する
  - @szktty

## 1.1.0

- [CHANGE] examples を削除
  - @szktty
- [CHANGE] ディレクトリ構造を変更し、プロジェクトのファイルをトップレベルに移動する
  - @szktty
- [CHANGE] API: PeerConnection: 接続状態に関わらず WebSocket のイベントハンドラを実行するようにする
  - @szktty
- [CHANGE] 次の不要なファイルを削除する
  - `JSON.swift`
  - @szktty
- [CHANGE] API: BuildInfo: 次のプロパティを削除する
  - `var VP9Enabled`
  - @szktty
- [CHANGE] API: Connection: 次のプロパティとメソッドを削除する
  - `var numberOfConnections`
  - `func onChangeNumberOfConnections(handler:)`
  - @szktty
- [CHANGE] API: ConnectionController: Cancel ボタンを Back ボタンに変更する
  - @szktty
- [CHANGE] API: MediaStreamRole: 削除する
  - @szktty
- [CHANGE] API: VideoFrame の型を変更する
  - `var width`: `Int` -> `Int32`
  - `var height`: `Int` -> `Int32`
  - @szktty
- [CHANGE] API: ConnectionController: VP9 の有効・無効を示すセルを削除する
  - @szktty
- [UPDATE] WebRTC M59 に対応する
  - @szktty
- [ADD] CircleCI を利用する自動ビルドを追加
  - @szktty
- [ADD] シグナリング "notify" に対応する
  - @szktty
- [ADD] イベントログに接続エラーの詳細を出力するようにする
  - @szktty
- [ADD] API: Attendee: 追加する
  - @szktty
- [ADD] API: ConnectionError: `var description` を追加する
  - @szktty
- [ADD] API: ConnectionController: ビットレートの設定項目を追加する
  - @szktty
- [ADD] API: ConnectionController: イベントログの画面を追加する
  - @szktty
- [ADD] API: Event.EventType: `ConnectionMonitor` を追加する
  - @szktty
- [ADD] API: MediaConnection: 次のプロパティとメソッドを追加する
  - `var numberOfConnections`
  - `func onAttendeeAdded(handler:)`
  - `func onAttendeeRemoved(handler:)`
  - `func onChangeNumberOfConnections(handler:)`
  - @szktty
- [ADD] API: Role: 追加する
  - @szktty
- [ADD] API: SignalingEventHandlers: `func onNotify(handler:)` を追加する
  - @szktty
- [ADD] API: SignalingEventType: 追加する
  - @szktty
- [ADD] API: SignalingNotify: 追加する
  - @szktty
- [ADD] API: SignalingRole: 追加する
  - @szktty
- [FIX] Sora の URL のプロトコルが ws または wss 以外であればエラーにする
  - @szktty
- [FIX] 接続解除可能な状況でも `connectionBusy` のエラーが発生する現象を修正する
  - @szktty
- [FIX] 接続解除後も内部で接続状態の監視を続ける現象を修正する
  - @szktty
- [FIX] API: ConnectionController: 接続画面外で接続が解除されても接続画面では接続状態である現象を修正する
  - @szktty
- [FIX] API: VideoView のサイズの変化に動画のサイズが追従しない現象を修正する
  - @szktty

## 1.0.1

- [UPDATE] システム条件を更新する
  - Xcode 8.1 以降 -> 8.3.2 以降
  - Swift 3.0.1 -> 3.1
  - Sora 17.02 -> 17.04
  - @szktty
- [UPDATE] SoraApp の Cartfile で利用する shiguredo/sora-ios-sdk を 1.0.1 にアップデートする
  - @szktty

## 1.0.0

- [CHANGE] 対応アーキテクチャを arm64 のみにする
  - @szktty
- [CHANGE] シグナリング: Sora の仕様変更に伴い、 "stats" への対応を廃止する
  - @szktty
- [CHANGE] シグナリング: Sora の仕様変更に伴い、 "connect" の "access_token" パラメーターを "metadata" に変更する
  - @szktty
- [CHANGE] API: ArchiveFinished: 削除する
  - @szktty
- [CHANGE] API: ArchiveFailed: 削除する
  - @szktty
- [CHANGE] API: MediaConnection: 次の変数の型を変更する
  - `webSocketEventHandlers`: `WebSocketEventHandlers?` --> `WebSocketEventHandlers`
  - `signalingEventHandlers`: `SignalingEventHandlers?` --> `SignalingEventHandlers`
  - `peerConnectionEventHandlers`: `PeerConnectionEventHandlers?` --> `PeerConnectionEventHandlers`
  - @szktty
- [CHANGE] API: MediaConnection: `connect(accessToken:timeout:handler:)` メソッドの型を `connect(metadata:timeout:handler:)` に変更する
  - @szktty
- [CHANGE] API: MediaConnection, MediaStream: 次の API を MediaStream に移行する
  - `var videoRenderer`
  - `func startConnectionTimer(timeInterval:handler:)`
  - @szktty
- [CHANGE] API: MediaConnection.State: 削除する
  - @szktty
- [CHANGE] API: MediaOption.AudioCodec: `unspecified` を `default` に変更する
  - @szktty
- [CHANGE] API: MediaOption.VideoCodec: `unspecified` を `default` に変更する
  - @szktty
- [CHANGE] API: MediaStream: RTCPeerConnection のラッパーではなく、 RTCMediaStream のラッパーに変更する
  - @szktty
- [CHANGE] API: MediaStream: `startConnectionTimer(timeInterval:handler:)`: タイマーを起動する瞬間もハンドラーを実行するようにする
  - @szktty
- [CHANGE] API: MediaStream.State: 削除する
  - @szktty
- [CHANGE] API: SignalingConnected: 削除する
  - @szktty
- [CHANGE] API: SignalingCompleted: 削除する
  - @szktty
- [CHANGE] API: SignalingDisconnected: 削除する
  - @szktty
- [CHANGE] API: SignalingFailed: 削除する
  - @szktty
- [CHANGE] API: StatisticsReport: RTCStatsReport の変更 (名前が RTCLegacyStatsReport に変更された) に伴い削除する
  - @szktty
- [UPDATE] WebRTC M57 に対応する
  - @szktty
- [UPDATE] API: MediaCapturer: 同一の RTCPeerConnectionFactory で再利用するようにする
  - @szktty
- [UPDATE] API: MediaCapturer: 映像トラック名と音声トラック名を自動生成するようにする
  - @szktty
- [UPDATE] API: VideoRenderer: 描画処理をメインスレッドで実行するようにする
  - @szktty
- [UPDATE] API: VideoView: UI の設計に Nib ファイルを利用するようにする
  - @szktty
- [UPDATE] API: VideoView: バックグラウンド (ビューがキーウィンドウに表示されていない) では描画処理を中止するようにする
  - @szktty
- [UPDATE] API: VideoView: 映像のアスペクト比を保持するようにする
  - @szktty
- [UPDATE] API: MediaConnection: MediaStream を複数保持するようにする
  - @szktty
- [ADD] マルチストリームに対応する
  - @szktty
- [ADD] シグナリング: "notify" に対応する
  - @szktty
- [ADD] API: MediaConnection: `multistreamEnabled` プロパティを追加する
  - @szktty
- [ADD] API: MediaPublisher: `autofocusEnabled` プロパティを追加する
  - @szktty
- [ADD] API: PeerConnection: RTCPeerConnection のラッパーとして追加する
  - @szktty
- [ADD] API: BuildInfo: 追加する
  - @szktty
- [ADD] API: ConnectionController: 追加する
  - @szktty
- [ADD] API: Connection: 次の API を追加する
  - `var numberOfConnections`
  - `func onChangeNumberOfConnections(handler:)`
  - @szktty
- [ADD] API: Connection, MediaConnection, MediaStream, PeerConnection: 次のイベントで (NotificationCenter による) 通知を行うようにする
  - onConnect
  - onDisconnect
  - onFailure
  - @szktty
- [ADD] API: WebSocketEventHandlers, SignalingEventHandlers, PeerConnectionEventHandlers: イニシャライザーを追加する
  - @szktty
- [FIX] シグナリング: 音声コーデック Opus を指定するためのパラメーターの間違いを修正する
  - @szktty
- [FIX] 接続解除後にイベントログを記録しようとして落ちる現象を修正する
  - @szktty
- [FIX] 接続失敗時にデバイスを初期化しようとして落ちる現象を修正する (接続成功時のみ初期化するようにする)
  - @szktty
- [FIX] 接続試行中にエラーが発生して失敗するにも関わらず、成功と判断されてしまう場合がある現象を修正する
  - @szktty
- [FIX] API: MediaConnection: 接続解除後もタイマーが実行されてしまう場合がある現象を修正する (タイマーに関する API は MediaStream に移動する)
  - @szktty
- [FIX] API: PeerConnection: 接続失敗時でもタイムアウト時のイベントハンドラが呼ばれる現象を修正する
  - @szktty

## 0.1.0

**公開**
