# stereo 設定維持用の未接続 PeerConnection を削除する

- Created: 2026-09-07
- Completed: 2026-12-01
- Branch: feature/refactor-remove-stereo-media-engine-anchor
- Polished: 2026-11-30

## 目的

stereo 設定を維持するためだけに保持している PeerConnection を不要にし、ネイティブ音声の生成と解放を簡潔にする。

## 現状

当初の調査対象は PR #381 のコミット `16cba6346931d9d631e7061cb5632d193c1a2cb8` と libwebrtc `m150.7871.3.2` だが、PR #381 は 2026-09-08 に develop へマージ済み (squash コミット `003bb73`、リリース 2026.3.0 に含まれる) であり、`16cba634` は develop の履歴に存在しない。以下は 2026-11-30 時点の現行コードで再確認した所見である。

- 現行 develop の libwebrtc は `m156.8078.5.1`、SDK は `2026.5.1` である。`m150.7871.3.5` は 2026.3.0 の依存であり、現行ではない。
- `NativePeerChannelFactory` は stereo の場合に `stereoMediaEngineAnchor` として未接続の PeerConnection を保持する。このコードのコメントは「再 Init ではステレオ設定を失うため」としているが、この前提は現行ビルドには当てはまらない。
- m150.7871.3.3 (2026-09-07) 以降のビルドは、ADM の stereo 設定を保持し、`Init()` のたびに適用する。webrtc-build の issue 0020 (Completed: 2026-09-11) でこの設定は構築時設定に整理され、現行の `m156.8078.5.1` でも同じ経路で適用される。webrtc-build の `ios_stereo_audio_output.patch` の `RTCStereoAudioOutputTests` は、`Terminate` の後の `Init` でも `StereoPlayout` が要求値のままであることを検証している。webrtc-build の issue 0012 は issue ファイル上は open のままだが、SDK が前提とする挙動は既に取り込まれている。
- 現在はこの anchor の生成失敗も処理する必要があり、終了時は anchor を閉じてから AudioSession の利用要求を解放する。
- 同じ ADM で MediaEngine の利用数が 0 になり、その後に再初期化が起きるのは、送信側の初回接続で `createClientOfferSDP` の一時 PeerConnection が解放された後、実接続の PeerConnection を生成するまでの間だけである。redirect は旧 PeerConnection の参照が新しい PeerConnection の代入まで `PeerChannelTransportStorage.native` に残るため 0 にならず、通常の切断は同じ factory で ADM を再初期化しない。
- `SoraTests/StereoAudioOutputTests.swift` の旧 `testClientOfferKeepsStereoPlayoutForNextPeerConnection` は、実装前は `audioDeviceModule` が非 nil であることだけを確認しており、ADM の stereo 設定を観測していなかった。m154 で `RTCAudioDeviceModule` の `stereoPlayoutEnabled()` が削除されたため、SDK から ADM の stereo 設定を直接観測する API はない。実装時にテストを `testClientOfferReleasesTemporaryPeerConnectionBeforeNextConnection` に改名した。

## 設計方針

- `stereoMediaEngineAnchor` と、そのためだけの生成・失敗・解放処理を削除する。現行の `m156.8078.5.1` を前提とし、libwebrtc の更新は行わない。
- MediaEngine の利用数が 0 になる遷移をコード上で特定し、その遷移の後に ADM が再初期化されても stereo 設定が維持されることを確認する。0 になるのは送信側の初回接続の一時 PeerConnection だけで、redirect と通常の切断は 0 にならない。
- PeerConnection を閉じてから AudioSession の利用要求を解放し、その後に利用者へ完了を通知する順序を維持する。
- `testClientOfferReleasesTemporaryPeerConnectionBeforeNextConnection` は、anchor の保持を検証するテストではないため、次のように役割を分ける。SDK の単体テストでは、一時 PeerConnection が実際に解放されてから後続の PeerConnection を生成できること、ADM と factory が有効なままであることを確認する。stereo 設定が再初期化後も維持されることは、webrtc-build の `RTCStereoAudioOutputTests` と、0134 の手順による実機の左右再生で確認する。

## 対応ブランチと依存関係

- develop (2026.5.1) を基点とした `feature/refactor-remove-stereo-media-engine-anchor` で対応する。
- libwebrtc の更新は不要である。`Package.swift` の `m156.8078.5.1` と checksum、`Sora/PackageInfo.swift` の `WebRTCInfo` は現行のまま変更しない。
- 以前の前提だった webrtc-build の `feature/m150.7871` の issue 0012 と、ビルド取り込みでの issue 0130 との調整は不要である。issue 0130 は音声初期化失敗の通知を扱う別の課題であり、本 issue の依存ではない。

## テスト方針

- 実際の ADM、PeerConnectionFactory、PeerConnection を使い、モックやスタブを使用しない。
- 一時 PeerConnection の解放は、Debug 構成の `lastClientOfferPeerConnectionForTesting` が nil になるまで待つなどして確認する。Offer の完了 block が呼ばれただけでは、一時 PeerConnection の解放は保証されない。
- 一時 PeerConnection の解放後に PeerConnection を生成し、ADM が存在し続けること、factory から PC を生成できることを確認する。`audioDeviceModule` が非 nil であることを stereo 設定の維持とみなさない。
- stereo 設定が ADM の再初期化後も維持されることは、webrtc-build の `RTCStereoAudioOutputTests` で検証されている。SDK 側で同等のことを直接観測する API は m154 以降の ObjC API にはない。
- 実機の左右の再生確認は、closed 済みの issue 0134 で整備した手順に従い、anchor 削除の後にも再確認する。通常の mono と stereo の両方を含める。

## 完了条件

- `stereoMediaEngineAnchor` と、それだけのために存在する処理 (生成失敗の throw、deinit と `releaseAudioSessionRequirement` での close) が削除されている。
- anchor 削除後も、送信側の初回接続で一時 PeerConnection が解放された後に実接続の PeerConnection を生成して stereo 出力が維持されることを、実機の左右再生で確認している。ADM の再初期化後の保持は webrtc-build の `RTCStereoAudioOutputTests` が検証している。
- one-time offer を経た接続で stereo 出力が維持される。redirect は MediaEngine の利用数が 0 にならず ADM の再初期化を伴わないため、実機確認を省略し、コード分析と既存の redirect テストで確認した。
- 接続失敗、通常の切断、再接続で AudioSession の利用要求が残らない。接続開始前の disconnect は、既存の契約どおり `MediaChannel` の解放まで要求を保持する。
- 通常の mono 接続と、切断後の通知・解放の順序を維持する。
- `testClientOfferReleasesTemporaryPeerConnectionBeforeNextConnection` の名前とコメントが、実際に検証している内容と一致している。

## 解決方法

`stereoMediaEngineAnchor` と、その生成失敗の throw、`releaseAudioSessionRequirement()` での `close()` を削除した。`releaseAudioSessionRequirement()` は AudioSession の利用要求を解放するだけになり、native PeerConnection の close、利用要求の解放、利用者への通知の順序は維持している。

`SoraTests/StereoAudioOutputTests.swift` のテストを `testClientOfferReleasesTemporaryPeerConnectionBeforeNextConnection` に改名し、一時 PeerConnection が解放されてから次の PeerConnection を生成できること、ADM と factory が有効なままであることを確認する内容にした。ADM の stereo 設定は m154 以降の ObjC API から直接観測できないため、再初期化後の維持は webrtc-build の `RTCStereoAudioOutputTests` を根拠とする。

実機 (iPhone 14) では、Sora JavaScript SDK の `fake_stereo_audio` を送信側に使用し、送信側の初回接続 (one-time offer)、再接続、mono 接続、接続失敗後の再試行を確認した。接続失敗後も同一プロセスで再接続でき、AudioSession の利用要求が残らないことを確認した。redirect は MediaEngine の利用数が 0 にならず ADM の再初期化を伴わないため、実機確認を省略し、コード分析と既存の redirect テストで確認した。

SoraTests 650 件 (40 件スキップ、失敗 0 件)、Release build、swift format lint、SwiftLint が成功している。
