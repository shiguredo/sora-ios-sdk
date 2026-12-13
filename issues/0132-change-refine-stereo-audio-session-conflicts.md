# stereo 音声接続の競合判定をネイティブ側の保証範囲に合わせる

- Created: 2026-09-07
- Completed: {YYYY-MM-DD}
- Branch: feature/change-refine-stereo-audio-session-conflicts
- Polished: 2026-09-16

## pending にした理由

2026-12-13 時点で、本 issue が前提とする webrtc-build リポジトリの issue 0013 (`issues/0013-refactor-isolate-ios-audio-session-configuration.md`) は open のままで、対象は `feature/m150.7871` / `m150.7871.3.2` から更新されていない。現行の sora-ios-sdk は libwebrtc `m156.8078.5.1` を利用しており、`m156.8078.5.1` の `ios_stereo_audio_output.patch` の `ConfigureAudioSession` / `ConfigureAudioSessionLocked` も、`webRTCConfig.mode` を一時的に `AVAudioSessionModeDefault` へ差し替えて戻す実装のままである。0013 の成果物が現在の libwebrtc に取り込まれていないため、本 issue の目的である競合判定の緩和を安全に実装・検証できない。

0013 が実装着手時点の libwebrtc に追随して完了し、その成果物を取り込める状態になった時点で reopened にする。再開時は `Package.swift` の `libwebrtcVersion` と checksum、`Sora/PackageInfo.swift` の `WebRTCInfo` を、取り込むビルドに合わせる。

## 目的

ネイティブ側の共有設定の改善を取り込み、安全に動作できる音声接続まで一律に拒否しないようにする。

## 現状

当初の調査対象は PR #381 のコミット `16cba6346931d9d631e7061cb5632d193c1a2cb8` と libwebrtc `m150.7871.3.2` だが、PR #381 は 2026-09-08 に develop へマージ済み (squash コミット `003bb73`、リリース 2026.3.0 に含まれる) であり、`16cba634` は develop の履歴に存在しない。現行 develop は libwebrtc `m156.8078.5.1` で、最新リリースは SDK 2026.5.1 である。以下は 2026-12-13 時点の現行コードと依存ビルドで再確認した所見である。webrtc-build リポジトリの issue 0013 (`issues/0013-refactor-isolate-ios-audio-session-configuration.md`) は 2026-12-13 時点も open で、対象は `feature/m150.7871` / `m150.7871.3.2` のままである。`m156.8078.5.1` の `ios_stereo_audio_output.patch` にも 0013 の変更は含まれていない。

- `AudioSessionCoordinator` は Sora インスタンス間で AudioSession の利用プロファイルを管理する。
- `.stereoRemoteIO` は他の stereo、VoiceProcessingIO、カスタム音声デバイスによる音声接続と排他になっている。
- webrtc-build の stereo 実装は、`ios_stereo_audio_output.patch` の `ConfigureAudioSession` / `ConfigureAudioSessionLocked` が設定適用時に共有設定の mode を一時変更する。SDK 内の排他では、ホストアプリや他の SDK による変更は制御できない。
- 一時変更をなくしても、AVAudioSession の mode や category がプロセスで共有されることと、複数 AudioUnit の動作制約は残る。
- `AudioSessionCoordinator.release(id:)` は、最後の利用要求が解放されたときに global template を再設定せず、SDK が保持する `installedConfiguration` の category だけを元へ戻す。ホストが `RTCAudioSessionConfiguration.setWebRTC(_:)` で別の template に置き換えた場合、その template を上書きしないことは `SoraTests/StereoAudioOutputTests.swift` の `testAudioSessionCoordinatorKeepsExternallyReplacedTemplate` で確認されている。
- `SoraTests/StereoAudioOutputTests.swift` の `testAudioSessionCoordinatorExcludesStereoFromOtherAudioProfiles` は、stereo と他の profile の同時利用が `SoraError.connectionBusy` になる現在の排他を前提にしている。`testStereoCategoryFollowsSenderRole` は stereo profile の排他が維持されている前提で、送受信方向ごとの `requiresPlayAndRecord` を確認している。
- `MediaChannel.validate(snapshot:)` と `NativePeerChannelFactory.init` は、`audioStereoOutputEnabled` とカスタム音声デバイスの同時指定を `SoraError.configurationError` で拒否する。`SoraTests/StereoAudioOutputTests.swift` の `testRejectsStereoWithCustomAudioDevice` が `MediaChannel.validate(snapshot:)` の拒否を確認している。

## 設計方針

- webrtc-build リポジトリの issue 0013 の成果を取り込み、mono / stereo / カスタム音声デバイスと送受信方向の組み合わせについて、許可条件と拒否理由を整理する。0013 が実装着手時点の libwebrtc に追随して完了していることを前提とする。
- 同時動作を実機で確認できた組み合わせに限って制限を緩和する。共有設定をコピーする変更だけを根拠に排他やロックを削除しない。
- 同じ stereo プロファイル同士も、複数 ADM と AudioUnit の同時動作を確認してから判断する。
- カスタム音声デバイスは、ホストの AudioSession 利用に関する契約が明確な範囲で判断する。
- ホストが共有設定を置換した場合や最後の利用者が終了した場合に、外部の変更を古い値で上書きしない。現在の `release(id:)` の復元方法は維持し、global template の再設定で外部の置換を上書きしない。
- 安全性を確認できない組み合わせは拒否を維持し、制約と理由を公開設定の説明へ反映する。

## 対応ブランチと依存関係

ユーザー指定の例外として PR #381 の `feature/add-stereo-audio-output` に含める予定だったが、PR #381 は 2026-09-08 に develop へマージ済みのため含められない。実装着手時点の develop を基点とした `feature/change-refine-stereo-audio-session-conflicts` で対応する。2026-12-13 時点の develop は libwebrtc `m156.8078.5.1` で、最新リリースは SDK 2026.5.1 である。
webrtc-build リポジトリの issue 0013 (`issues/0013-refactor-isolate-ios-audio-session-configuration.md`) を先に完了させ、その成果物を取り込んでから実装する。0013 の現在の対象は `feature/m150.7871` / `m150.7871.3.2` であり、現行の `m156.8078.5.1` とは一致しないため、再開時には 0013 を実装着手時点の libwebrtc に追随させる。取り込み時は `Package.swift` の `libwebrtcVersion` と checksum、`Sora/PackageInfo.swift` の `WebRTCInfo` を揃える。
受信専用プロファイルは closed 済みの issue 0133 (Completed: 2026-09-09) で対応されており、`AudioSessionUsage.stereoRemoteIO` の `requiresPlayAndRecord` は `snapshot.isSender` に従って揃えられている。本 issue ではこの分類を維持したまま、組み合わせごとの許可・拒否を整理する。
closed 済みの issue 0111 (Completed: 2026-11-20) が扱った Sora 共有状態の整理へ範囲を広げない。

## テスト方針

利用要求の取得・解放と競合判定を検証し、許可する組み合わせは実際の ADM と実機で同時再生・送受信を確認する。
開始順と終了順の入れ替え、失敗後の解放、外部設定の置換を含める。
`SoraTests/StereoAudioOutputTests.swift` の `testAudioSessionCoordinatorExcludesStereoFromOtherAudioProfiles`、`testStereoCategoryFollowsSenderRole`、`testRejectsStereoWithCustomAudioDevice` は現在の排他または設定拒否を前提にしているため、確定した許可・拒否に合わせて期待値とテスト名を見直す。
モックやスタブは使用しない。

## 変更対象

- `Sora/AudioSessionCoordinator.swift`: `AudioSessionProfile` / `AudioSessionUsage` と `acquire(profile:requiresPlayAndRecord:)` の競合判定。`release(id:)` の復元処理は現在の方法を維持する。`acquire(profile:requiresPlayAndRecord:)` の doc comment にある `WebRTC-Build m150.7871.3.2` を前提とする記述も、取り込むビルドに合わせて更新する。
- `Sora/NativePeerChannelFactory.swift` / `Sora/MediaChannel.swift`: `AudioSessionUsage` から profile と `requiresPlayAndRecord` を渡す経路。許可条件の判定に必要な情報が増える場合は、`AudioSessionCoordinator.acquire` の引数と合わせて更新する。カスタム音声デバイスとの組み合わせを変更する場合は、`MediaChannel.validate(snapshot:)` と `NativePeerChannelFactory.init` の `audioStereoOutputEnabled` とカスタム音声デバイスの拒否条件も更新する。
- `SoraTests/StereoAudioOutputTests.swift`: 利用要求の取得・解放、競合判定、許可する組み合わせのテスト。
- `Sora/Configuration.swift` の `audioStereoOutputEnabled` の doc comment、`requiresStereoAudioSDP` のコメント、`skills/sora-ios-sdk/SKILL.md` の「ステレオ音声出力」節: 許可・拒否の条件と制約の説明。
- `Package.swift` / `Sora/PackageInfo.swift`: 0013 の成果物を取り込むビルドに合わせて `libwebrtcVersion`、checksum、`WebRTCInfo` を更新する。`README.md` の libwebrtc バッジと `skills/sora-ios-sdk/SKILL.md` の参照バージョンも、既存の libwebrtc 更新手順に従って揃える。
- `CHANGES.md` の `## develop`: 変更内容に応じた `[CHANGE]` エントリ。

## 完了条件

- プロファイルの組み合わせごとに許可・拒否と根拠が記録されている。
- 安全性を確認できた組み合わせが許可され、確認できない組み合わせの拒否は維持される。
- 緩和できる組み合わせがなかった場合も、確認した条件と制約を記録し、根拠なく排他を削除しない。
- 開始・終了順や失敗によって利用要求が残らず、外部で変更した共有設定を壊さない。
- `SoraTests/StereoAudioOutputTests.swift` の既存の排他または設定拒否を前提とするテストが、確定した許可・拒否と矛盾しない状態になっている。
- `Sora/Configuration.swift` の `audioStereoOutputEnabled` の doc comment と `requiresStereoAudioSDP` のコメント、`skills/sora-ios-sdk/SKILL.md` の「ステレオ音声出力」節の説明が、実装・検証結果と一致する。
- 0013 の成果物を取り込んだ場合、`Package.swift` の `libwebrtcVersion` と checksum、`Sora/PackageInfo.swift` の `WebRTCInfo` が同じビルドを指している。
- `README.md` の libwebrtc バッジと `skills/sora-ios-sdk/SKILL.md` の参照バージョンも、取り込んだビルドと一致している。
- `CHANGES.md` の `## develop` に、変更内容に応じた `[CHANGE]` エントリが追加されている。

## 解決方法
