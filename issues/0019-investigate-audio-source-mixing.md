# 複数音声ソースを mix して送信できるか検討する

- Priority: Low
- Created: 2026-06-03
- Completed:
- Model: Opus 4.8
- Branch: feature/investigate-audio-source-mixing
- Polished: 2026-12-09

## 目的

マイク以外の音声、または複数音声ソースを合成した音声を Sora に送信できるかを調査する。マイク入力とアプリ内の別音声（例: ゲーム音声）を `AVAudioEngine` 等でミックスして送信する経路が技術的に実現可能かを切り分けることが目的である。

## 優先度根拠

- 既存機能の不具合ではなく、新規機能の追加検討であり緊急性は低い。
- 既定の ADM 経路がマイク入力前提で、公開 API からの音声ソース差し替え経路が存在せず、まずは実現方法の調査段階のため Low とする。

## 依存関係

`0038-investigate-stereo-audio-receive.md` は libwebrtc の audio_device 実装（`AudioDeviceModuleIOS`）の構造を調査する issue だったが、2026-09-03 に `0010-add-stereo-audio-output` へ取り込まれて closed になっている。0038 の解決方法には、本 issue が必要とする audio_device の構造情報は `issues/closed/0010-add-stereo-audio-output.md` の「現状」と WebRTC-Build の成果物で代替できると明記されている。本 issue は recording（送信側）を対象とするため、0038 の完了を待たずに `0010` の現状を判断材料として着手できる。

`0070-change-migrate-to-webrtc-c-xcframework.md` は Phase 3〜4 で `NativePeerChannelFactory` / `AudioDeviceModuleWrapper` / `DummyAudioDevice` を webrtc_c へ書き換える予定であり、経路 1 が前提とする `RTCAudioDeviceModule`（`WebRTC.xcframework` の ObjC クラス）は移行後に残らない。0070 は Phase 0 のみを範囲とする親 issue で、2026-12-09 時点で Phase 1〜5 の issue は起票されておらず、`Package.swift` も `WebRTC.xcframework` のままである。本 issue は現行の `WebRTC.xcframework` を前提に調査し、0070 の Phase 3〜4 着手時に経路 1 の結論を再評価する。

## 現状

任意の音声データ（マイク以外、または複数ソースを合成した音声）を送信する公開 API が存在しない。音声トラックは `NativePeerChannelFactory.createNativeAudioTrack` で生成しており、既定では `RTCAudioSource` がデバイスのマイク入力を前提としている。

```swift
// Sora/NativePeerChannelFactory.swift の createNativeAudioTrack
func createNativeAudioTrack(
  trackId: String,
  constraints: RTCMediaConstraints
) -> RTCAudioTrack {
  let audioSource = nativeFactory.audioSource(with: constraints)
  return nativeFactory.audioTrack(with: audioSource, trackId: trackId)
}
```

現在の `AudioDeviceModuleWrapper`（`Sora/AudioDeviceModuleWrapper.swift`）は `RTCAudioDeviceModule` の録音の pause/resume（ハードミュート）をラップするクラスであり、音声データの供給経路は持たない。一方、SDK 内部には `Configuration.audioDevice`（internal プロパティ、`:nodoc:`）から `RTCAudioDevice` 実装を注入する経路が存在する。テストターゲットの `DummyAudioDevice`（`SoraTests/DummyAudioDevice.swift`、`0068-add-dummy-audio-source` で追加）は、`pcmGenerator` が生成した PCM データを `deliverRecordedData` で ADM へ供給している。この経路はテスト用途に限定されているが、`pcmGenerator` に任意の PCM 生成を渡せるため、ミックス済み PCM を供給すること自体は可能である（`SoraTests/DummyStereoAudioLoopbackTests.swift` が実 PeerConnection / Opus / ADM 経由で PCM を流している）。ただし、複数ソースのミキシングを行う仕組み（`AVAudioEngine` の接続や公開 API）は持たない。SDK に `AVAudioEngine` によるミキシングや合成済み音声バッファーを送信トラックへ供給する公開 API は存在しない。調査時点の libwebrtc は `Package.swift` の `libwebrtcVersion` (`m156.8078.5.1`) を前提とする。

## 設計方針

本 issue は調査までを範囲とし、以下の経路が技術的に実現可能かを切り分ける。既存のマイク送信経路は変更しないことを前提とする。SDK 側で対応するか、サンプルで対応するかの方針も調査の中で整理する。

調査すべき実現経路:

1. **`RTCAudioDeviceModule` の差し替え**: `NativePeerChannelFactory.init(bypassVoiceProcessing:audioDevice:)` は、`audioDevice` が nil の場合は `RTCAudioDeviceModule` を生成して `RTCPeerConnectionFactory` の `audioDeviceModule:` 引数に渡し、`audioDevice` が非 nil の場合は `RTCAudioDeviceModule` を生成せず `RTCPeerConnectionFactory` の `audioDevice:` 引数に渡している。`RTCAudioDeviceModule` は ObjC クラスで libwebrtc の C++ `AudioDeviceModule` へのブリッジであるため、独自サブクラスを作成して C++ 仮想関数を経由するカスタム音声入力を供給できるかが不明である。`0068-add-dummy-audio-source` は、0068 時点で `RTCAudioDeviceModule` にサブクラス化や delegate による音声データ注入の API が存在しないことを確認している。調査の起点は WebRTC パッケージ（SPM キャッシュの `WebRTC.xcframework` 内）に含まれるヘッダー（`RTCAudioDeviceModule.h` 等）であり、 ObjC からのサブクラス化または委譲が可能かを確認する。加えて、SDK が既に持つ `RTCAudioDevice` 注入経路（`Configuration.audioDevice` → `NativePeerChannelFactory.init(bypassVoiceProcessing:audioDevice:)` の `audioDevice` 引数）を公開 API 化してミキシングを載せる案が、 `RTCAudioDeviceModule` の差し替えより低コストで実現できないかも比較対象とする。`DummyAudioDevice` がこの経路で PCM 供給の実績を持つことを判断材料にできる。この経路は `MediaChannel` が `AudioSessionUsage.custom` を選ぶことを前提とし、`audioStereoOutputEnabled` との同時利用は `NativePeerChannelFactory.init` が `SoraError.configurationError` で拒否する。`bypassVoiceProcessing` も無視されるため、公開 API 化の検討ではこれらの制約を前提にする。
2. **`RTCAudioCustomProcessing`**: libwebrtc の iOS ヘッダーに `RTCAudioCustomProcessing` プロトコルが存在するかを、パッケージヘッダーを grep して確認する。存在する場合、マイク音声に対して前処理としてミキシングを適用できるかを調査する。
3. **カスタム `AVAudioEngine` からの PCM 注入**: libwebrtc の VoiceProcessingIO は `AVAudioEngine` とは独立した Core Audio `AudioUnit` として動作すると見込まれ、 `AVAudioEngine.installTap` で直接割り込むことはできない（この前提は調査で確認する）。現実的な経路としては、 `AVAudioEngine` で合成した `AVAudioPCMBuffer` を、経路 1 で実現可能と判断した方式（`RTCAudioDeviceModule` の差し替え、または `RTCAudioDevice` の注入）へ渡すことで送信音声として供給できるかを調査する。

調査の結果、 libwebrtc のソース変更が不可避、または C++ レイヤーへの ABI 依存が生じると判断された場合は、本 issue を `issues/pending/` へ移動し、その理由を明記する。

## 完了条件

- 上記の調査すべき実現経路それぞれについて、技術的に可能か不可能かの結論が出ていること。
- SDK レイヤーで対応するか、サンプルで対応するかの方針が決定していること。実現不可の場合は対応しない旨と根拠、外部依存待ちの場合は `issues/pending/` へ移動する判断が示されていること。
- 調査結果と対応方針を本 issue の `## 解決方法` セクションに記載すること。

## 解決方法
