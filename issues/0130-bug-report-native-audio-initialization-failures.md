# ネイティブ音声の初期化失敗を対象の接続へ通知する

- Created: 2026-09-07
- Completed: {YYYY-MM-DD}
- Branch: feature/fix-notify-native-audio-initialization-failure
- Polished: 2026-12-01
- Refreshed: 2026-12-01

## 目的

ネイティブ音声の初期化に失敗した際、SDK 利用者が失敗した接続と原因を識別できるようにする。

## 現状

当初の調査対象は PR #381 のコミット `16cba6346931d9d631e7061cb5632d193c1a2cb8` と libwebrtc `m150.7871.3.2` だが、PR #381 は 2026-09-08 に develop へマージ済み (squash コミット `003bb738`、リリース 2026.3.0 に含まれる) であり、`16cba634` は develop の履歴に存在しない。現行 develop は libwebrtc `m156.8078.5.1` (SDK 2026.5.1) で、以下は 2026-12-01 時点の現行コードと依存ビルドで再確認した所見である。webrtc-build リポジトリの issue 0011 は 2026-12-01 時点も `issues/0011-bug-propagate-ios-audio-initialization-errors.md` として open だが、`m156.8078.5.1` の `ios_stereo_audio_output.patch` には `AudioDeviceIOS::InitPlayOrRecord` が初期化失敗時に false を返す実装が含まれる。

- `NativePeerChannelFactory` は stereo 設定を `RTCAudioDeviceModule(bypassVoiceProcessing:stereoPlayoutEnabled:)` の生成時引数で渡す (m154 で `setStereoPlayoutEnabled` は廃止された)。この指定は stereo 設定を渡すだけで、後で行う AudioUnit の初期化成功を保証しない。SDK は ADM の初期化結果を直接観測する API を持たない。
- webrtc-build の `AudioDeviceIOS::InitPlayOrRecord` は `AudioUnitInterface::Initialize` と `InitializeInput` の戻り値を確認し、失敗時は `ShutdownPlayOrRecord()` を呼んで false を返す。AVAudioSession が再生・録音可能でない、または割り込み中の場合は AudioUnit を初期化しないまま `audio_is_initialized_ = true` にして true を返す経路が残る。
- `RTCAudioSession.initializeInput` は共有インスタンスの単一スロットで、ADM の識別子を受け取らない。`_isInputInited` または `_waitsInputInit` が真のときの要求は、実際の初期化失敗と同じ `kRTCAudioSessionErrorInputInitialization` を即時に返す。`PeerChannel` はこの error をデバッグログに出すだけで、`onConnect` / `onDisconnect` / `SoraEvent` へ伝えない。
- `initializeInput` は送信側の `initializeSenderStream` からだけ呼ばれるため、受信専用と音声無効の接続は入力初期化の完了通知を受け取らない。
- `SoraRTCAudioSessionDelegateAdapter` は経路変更だけを中継する。`RTCAudioSessionDelegate` の `audioSession(_:audioUnitStartFailedWithError:)` は中継していない。この通知は AudioUnit の start 失敗であり、初期化失敗ではない。
- 現在のソフトウェア経路のテストだけでは、実機の AudioUnit 初期化失敗を検証できない。

無音になる特定の端末条件は未検証であり、ADM と対応付いた初期化失敗を SDK が受け取れず、対象の接続へ通知できないことを根拠とする issue である。

## 設計方針

- ADM と対応付いた初期化失敗の通知を webrtc-build issue 0011 の残りの対応から受け取り、ADM を生成した接続へ対応付けて通知する。`initializeInput` の完了ハンドラは共有入力の重複要求でも同じエラーを返すため、接続の失敗判定には使わない。
- 音声初期化失敗を表す `SoraError.audioInitializationError(reason:)` を追加し、失敗段階 (入力 / 再生) と原因を `reason` に含める。公開 enum に case を追加するため、`CHANGES.md` と公開 API baseline の更新を同じ変更に含める。
- 接続完了前に検知した失敗は接続処理の失敗として扱う。`MediaChannel.internalDisconnect(error:reason:)` 経由で接続試行を seal し、`onConnect` に 1 回、`onDisconnect` に 1 回、`SoraEvent` の `.connectFailed` と `.disconnected` に 1 回ずつ通知する。
- 接続完了後に検知した失敗は `onDisconnect` に 1 回、`SoraEvent` の `.disconnected` に 1 回通知し、`onConnect` は呼ばない。
- 失敗と切断が競合した場合は、先に受理された切断要求を優先する。利用者の切断が先に受理された場合は初期化失敗の通知を重ねない。
- 解放は既存の `PeerChannel.basicDisconnect` の経路を使い、PeerConnection の close 後に `releaseAudioSessionRequirement()` を呼んでから利用者へ通知する。音声の callback から直接 `AudioSessionRequirement.release()` を呼ばない。
- `Configuration.disconnectCleanupTimeout` と競合した場合は 0126 の契約に従い、強制切断のエラーに初期化失敗を `original` として保持する。
- 共有 AudioSession の通知から、失敗と対応付かない MediaChannel を一律に切断しない。`initializeInput` の重複要求を失敗として扱わない。
- 一般的な AudioSession イベントの公開を扱う既存 issue 0035 とは目的を分ける。0130 は 0035 が公開するハンドラを接続の失敗判定に使わず、`SoraRTCAudioSessionDelegateAdapter` の変更は 0035 側の実装に合わせる。
- 音声接続の競合判定を扱う open の issue 0132 とは独立に実装する。現行の `AudioSessionCoordinator` の排他 (stereo は排他、voiceProcessing は複数可) を前提とし、0132 で許可範囲が変わった場合は失敗の対応付けを見直す。

### 失敗経路と通知の対応

| 失敗経路 | 受信する API | 接続との対応付け | 0130 の扱い |
| --- | --- | --- | --- |
| AudioUnit の生成失敗 (`CreateAudioUnit` 失敗) | webrtc-build issue 0011 が追加する ADM 対応の通知 | ADM を生成した接続 | 通知する |
| ADM の入力初期化失敗 (`InitializeInput` 失敗) | 同上 | 同上 | 通知する |
| ADM の再生初期化失敗 (`Initialize` 失敗) | 同上 | 同上 | 通知する |
| AudioSession の設定・`beginWebRTCSession` 失敗 | 同上 | 同上 | 通知する |
| `canPlayOrRecord == false` または割り込み中で初期化を延期 | 通知なし (AudioUnit 未初期化のまま true を返す) | 通知が発生しない | 対象外。割り込み復帰後の再初期化に任せる |
| 初期化済みまたは初期化待ちの重複した `initializeInput` | `initializeInput` の完了ハンドラ | 呼び出した接続 | 失敗として扱わない |
| AudioUnit の start 失敗 | `audioSession(_:audioUnitStartFailedWithError:)` | 接続 ID なし | 0130 では切断しない。0035 の公開ハンドラに委ねる |
| 受信専用 (recvonly) | 入力初期化は呼ばない。再生初期化の失敗は ADM の通知で受け取る | ADM を生成した接続 | 0133 の挙動を維持する |
| 音声無効 | 通知なし | 通知が発生しない | 対象外 |

## 対応ブランチと依存関係

ユーザー指定の例外として PR #381 の `feature/add-stereo-audio-output` に含める予定だったが、PR #381 は 2026-09-08 に develop へマージ済みのため含められない。現行 develop (SDK 2026.5.1、libwebrtc `m156.8078.5.1`) を基点とした `feature/fix-notify-native-audio-initialization-failure` で対応する。
webrtc-build の issue 0011 のうち、`InitPlayOrRecord` の戻り値検査と `initializeInput` の完了通知は `m156.8078.5.1` に含まれるが、ADM と対応付いた失敗通知は含まれない。0130 は issue 0011 の残りの対応 (失敗した ADM と失敗段階を識別できる通知) を前提とし、その成果物を取り込んでから実装する。
取り込み時には `Package.swift` のバージョンと checksum、`WebRTCInfo` の情報を揃える。

## テスト方針

既存の接続・切断テストと実際の ADM を使い、通知の回数、接続状態、解放後の再接続を確認する。
ADM の初期化失敗を実機で決定的に発生させられない場合は、自動テストから internal な失敗通知の入口を直接呼び、通知の回数と状態遷移を確認する。
実機ではマイク権限の拒否、接続中の AVAudioSession 割り込み、`canPlayOrRecord` が偽になる状態を試し、端末、OS、依存ビルド、出力経路、手順、期待する通知回数を記録する。再現できなかった条件は未検証として残し、完了扱いにしない。
モックやスタブは使用しない。

## 完了条件

- ネイティブ音声の初期化失敗を、失敗した接続の利用者が検知できる。失敗段階 (入力 / 再生) と原因をエラーから識別できる。
- 接続完了前の失敗では `onConnect` 1 回、`onDisconnect` 1 回、`.connectFailed` 1 回、`.disconnected` 1 回を通知し、接続完了後の失敗では `onDisconnect` 1 回、`.disconnected` 1 回だけを通知する。
- 失敗と切断が競合した場合、先に受理された切断要求の通知だけが届く。
- 失敗した接続の後で、新しい接続を開始できる。
- 失敗と無関係な接続を誤って切断しない。`initializeInput` の重複要求を失敗として扱わない。
- 正常な mono / stereo 接続の動作を維持し、受信専用で `initializeInput` を呼ばない (0133 の挙動を維持する)。
- 依存ビルドと検証結果、および未検証の条件が記録されている。

## 解決方法
