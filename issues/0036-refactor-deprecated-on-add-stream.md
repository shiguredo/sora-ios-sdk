# deprecated な onAddStream への対応を行う

- Priority: Low
- Created: 2026-06-03
- Completed:
- Model: Opus 4.8
- Branch: feature/refactor-deprecated-on-add-stream
- Polished: 2026-12-09
- Deps-Open: 0045

## 目的

libwebrtc の `RTCPeerConnectionDelegate` における `peerConnection(_:didAdd stream:)` / `peerConnection(_:didRemove stream:)` の通知処理への依存を解消し、track ベースの `peerConnection(_:didAdd:streams:)` / `peerConnection(_:didRemove:)` へ移行する。

現在の `Package.swift` の `libwebrtcVersion` は `m156.8078.5.1`（branch-heads/8078 相当）である。m156 では `didAdd stream:` / `didRemove stream:` は `RTCPeerConnectionDelegate` の必須メソッドだが、m160.8195.0.1 では `@optional` になる（`issues/0205-update-libwebrtc-m160.md` で更新予定）。また、ObjC adapter の `OnAddStream` / `OnRemoveStream` は `RTC_ALLOW_PLAN_B_DEPRECATION_BEGIN/END` で囲まれたレガシー経路であり、`RTCConfiguration.h` の `sdpSemantics` でも Plan B の廃止が予告されている。将来 libwebrtc から削除される可能性があるため、内部実装を track ベースへ移行しておく。

m156 の Unified Plan でも `OnAddStream` / `OnRemoveStream` は呼ばれる。`OnRemoveStream` は track 単位ではなく、ストリームが空になったとき（最後の track が削除されたとき）に 1 回呼ばれる。このため移行後もストリーム単位の通知回数を維持するには、receiver の登録状況を使った判定が必要になる。

## 優先度根拠

- 純粋な内部リファクタリングであり、現状の stream ベース実装でも動作に問題は出ていない。
- 単独で急いで進める性質ではないため Low とする。

## 現状

`Sora/PeerChannel.swift` の `RTCPeerConnectionDelegate` 実装である `PeerChannel` の `peerConnection(_:didAdd stream:)` と `peerConnection(_:didRemove stream:)` で stream ベースのコールバックを使用している。

`didAdd stream:` では以下の処理を行っている。
- 同一 `streamId` の stream が既に `PeerChannel.streams` 配列に存在する場合は早期 return する重複チェック
- multistream 時に `stream.streamId == clientId` の場合（自ストリーム）を除外するフィルタ
- 受信音声のボリューム設定（`stream.audioTracks.first?.source.volume = MediaStreamAudioVolume.max`）
- `BasicMediaStream` を生成して `add(stream:)` へ渡す処理

`add(stream:)` / `remove(streamId:)` は `PeerChannelInternalHandlers` の `onAddStream` / `onRemoveStream`（`Sora/PeerChannel.swift`、いずれも internal）を経由し、`Sora/MediaChannel.swift` の接続セットアップ処理で利用者向けの公開クロージャ `MediaChannelHandlers.onAddStream` / `MediaChannelHandlers.onRemoveStream`（`Sora/MediaChannel.swift`、いずれも `public`）へ伝播する。

`PeerChannel.streams` は `PeerChannelTransportStorage` の `NSLock` で保護されており、`add(stream:)` は送信ストリームの `initializeSenderStream` からも呼ばれる。このため `onAddStream` は受信ストリームだけでなく送信ストリームでも 1 回呼ばれる。`remove(streamId:)` は現在 `didRemove stream:` からのみ呼ばれる。

`RTCPeerConnectionDelegate` には track ベースの `peerConnection(_:didAdd:streams:)` / `peerConnection(_:didRemove:)` が用意されており、`streams` 引数として `[RTCMediaStream]` が渡されるため stream ID（msid）の取得が可能である。Swift での宣言は次のとおり。
- `func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream])`
- `func peerConnection(_ peerConnection: RTCPeerConnection, didRemove rtpReceiver: RTCRtpReceiver)`

## 設計方針

- 内部では `peerConnection(_:didAdd:streams:)` / `peerConnection(_:didRemove:)` を用い、外部へ公開するイベントは既存の `onAddStream` / `onRemoveStream` を維持する。`onAddStream` は送信ストリームの `initializeSenderStream` からの `add(stream:)` 経路と、受信ストリームの `didAdd:streams:` 経路の両方から呼ばれる。本 issue は受信側の経路だけを track ベースへ移行し、送信側の `add(stream:)` は変えない。受信ストリームの `onAddStream` は最初の track の到着時、`onRemoveStream` は最後の track の削除時に呼ぶ。公開 API の引数型（`MediaStream`）と呼び出し回数（受信ストリームは追加 1 回・削除 1 回、送信ストリームは追加 1 回）を変えない。libwebrtc のコールバック順序そのものは変わる。
- **m156 の protocol 必須要件**: m156 の `RTCPeerConnectionDelegate` では `didAdd stream:` / `didRemove stream:` が必須メソッドであるため、これらは空実装として残す。通知処理は行わず、受信ストリームの `onAddStream` / `onRemoveStream` は `didAdd:streams:` / `didRemove:` からのみ呼ぶ。m160 で `@optional` になった後の空実装の削除は本 issue の必須条件にしない。
- **track 到着タイミングと stream ID 取得**: `didAdd:streams:` は track ごと（receiver ごと）に呼ばれる。`streams` が空の場合はログを出してスキップする（stream に関連付けられていない track は SDK では扱わない）。`streams` の各要素から `streamId`（msid）と `RTCMediaStream` を取得し、以下の順序で処理する。
  1. 自ストリームフィルタ: `snapshot.isMultistream` かつ `streamId == clientId` の stream はスキップする（`clientId` が nil のときは false 判定となりスキップしない。現行コードと同等の挙動）。この stream は追加も receiver マッピングへの登録も行わない。
  2. 音声ボリューム設定: `receiver.track` を `RTCAudioTrack` にキャストできる場合のみ `source.volume = MediaStreamAudioVolume.max` を設定する（キャスト失敗は video track または track なしであるためスキップする）。重複チェックより前に行い、同じ stream の後続の音声 receiver でも設定する。
  3. receiver マッピングへの登録と重複チェック: `receiver.receiverId` をキーとして、その receiver が関連付くすべての `streamId` を登録する。同じ `streamId` の `MediaStream` が既に `self.streams` に存在する場合でも登録する（削除時に最後の receiver を判定するため）。`BasicMediaStream(peerChannel:nativeStream:)` は storage の追加メソッドに渡す前に lock の外で生成する。storage の追加メソッドは `PeerChannelTransportStorage` の同じ `NSLock` 区間で重複チェック・`streams` への追加・マッピング更新を行い、追加した場合だけ true を返す。呼び出し側は true のときに lock の外で `internalHandlers.onAddStream` を呼ぶ（既存の `add(stream:)` の通知経路と同じログと呼び出しを行う）。重複と判定された場合は生成した `BasicMediaStream` を破棄する。
- **remove 側の stream ID 取得**: `RTCRtpReceiver` には `streamIds: [String]` プロパティは存在しない（m156.8078.5.1 の `RTCRtpReceiver.h` で確認済み。プロパティは `receiverId` / `parameters` / `track` / `sources` / `delegate`）。そのため `didAdd:streams:` 時に receiver → streamId のマッピングを `PeerChannel` 内に保持するフォールバック方式を採用する。
  - `didAdd:streams:` と `didRemove:` では `RTCRtpReceiver` のインスタンスがそれぞれ新規に生成されて渡されるため、`===` ではマッピングを引けない。receiver ごとに一意な `receiver.receiverId`（libwebrtc の `RtpReceiverInterface::id()`）をキーとして保持する。
  - マッピングは `receiverId -> Set<streamId>` と `streamId -> Set<receiverId>` の両方を持つ。`streams` が空でない receiver をすべて登録する（重複チェックでスキップされた receiver も登録する。どの receiver の削除通知でも、その stream の最後の receiver を判定できるようにするため）。
  - `didRemove:` では該当 `receiverId` のエントリを探し、その receiver が登録されている各 `streamId` の `Set<receiverId>` から `receiverId` を除く。storage の削除メソッドは、`Set` が空になった各 `streamId` の `MediaStream` を `streams` から取り除いて配列で返す（1 つの receiver が複数の stream に関連付く場合があるため）。呼び出し側は lock の外で各 `MediaStream` について `internalHandlers.onRemoveStream` を呼ぶ（既存の `remove(streamId:)` の通知経路と同じログと呼び出しを行う）。`receiverId` のエントリは最後に除去する。エントリが見つからない場合は何もしない（現行の `remove(streamId:)` で対象が見つからない場合と同等の動作）。
  - リダイレクトや切断で `PeerChannelTransportStorage.removeAllStreams()` が呼ばれる箇所では、`streams` と同時に receiver マッピングもクリアする。古い `RTCPeerConnection` の receiver が残らないようにする。
  - 既存の receiver の stream 関連付けが re-offer / update で変わらないことを前提とする。この前提は Sora の re-offer / update が既存 receiver の msid を変更しない場合にだけ成立する。実装時に re-offer で msid が変わらないことを確認し、変わる場合は mapping を更新する方法を別途設計する。
- **スレッド安全性**: `RTCPeerConnectionDelegate` のコールバックは libwebrtc のシグナリングスレッドから呼ばれる。現行の `streams` は `PeerChannelTransportStorage` の `NSLock` で保護されているため、receiver マッピングも同じ storage に置き、`streams` の追加・削除と同じ lock 区間で更新する。`initializeSenderStream` からの送信ストリームの `add(stream:)` は receiver マッピングの対象外とし、既存の `add(stream:)` の経路を変えない。lock を保持したまま `internalHandlers.onAddStream` / `onRemoveStream` や libwebrtc の呼び出しを行わない。
- 公開 API の `onAddStream` / `onRemoveStream` の引数型（`MediaStream`）と呼び出し回数を変えない。内部実装のみを track ベースへ切り替える。

## 追加調査

libwebrtc m156.8078.5.1 のヘッダーとソース、および m160.8195.0.1 のヘッダーを確認した結果を反映する。

- `RTCRtpReceiver` が持つのは `receiverId` / `parameters` / `track` / `sources` / `delegate` で、stream ID を返す API は無い。add 側は `RTCPeerConnectionDelegate` の `peerConnection(_:didAdd:streams:)` の `streams` 引数から stream ID を取得できるが、remove 側の `peerConnection(_:didRemove:)` は receiver のみのため、設計方針どおり `receiverId` をキーとしたマッピングが必要となる。
- Swift の実セレクタ名は次のとおり（m156 のヘッダーと Swift の Objective-C 取り込み規則から確認）。
  - `func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream])`
  - `func peerConnection(_ peerConnection: RTCPeerConnection, didRemove rtpReceiver: RTCRtpReceiver)`
- m156 の Unified Plan 経路 `ApplyRemoteDescriptionUpdateTransceiverState` は `OnTrack` -> `OnAddTrack` -> `OnAddStream` の順で発火する。`SetAssociatedRemoteStreams` が `receiver->SetStreams(...)` を呼び、`AudioRtpReceiver::SetStreams` / `VideoRtpReceiver::SetStreams` が `stream->AddTrack(...)` するため、`RTCMediaStream.audioTracks` / `videoTracks` は Unified Plan でも populate される。
- 同じ経路で、`OnRemoveTrack` は削除された receiver ごとに呼ばれ、`OnRemoveStream` は `RemoveRemoteStreamsIfEmpty` によりストリームが空になったときだけ呼ばれる。したがって、`didRemove:` で即座に `remove(streamId:)` を呼ぶと、音声と映像の片方だけが削除された時点で `onRemoveStream` が早く呼ばれてしまう。設計方針の `streamId -> Set<receiverId>` による最後の receiver 判定が必要である。
- `BasicMediaStream.nativeVideoTrack` / `nativeAudioTrack` は `nativeStream.videoTracks.first` / `audioTracks.first` を都度読むため、track が後から届いても既存の `BasicMediaStream` の native track 参照には反映される。一方、`storedVideoEnabled` / `storedAudioEnabled` は `BasicMediaStream.init` で初期化されたままで、後から追加された track の `isEnabled` は反映されない。単一の SDP 内では `SetAssociatedRemoteStreams` が全 track を追加してから `didAdd:streams:` が呼ばれるため、初期化時点で全 track が揃う。既存 stream へ後から track が追加される再ネゴシエーションは現行実装でも flags を更新しないため、本 issue の範囲外とする。
- m156 の `RTCPeerConnection.h` では `didAddStream:` / `didRemoveStream:` は必須メソッドで、`didAddReceiver:streams:` / `didRemoveReceiver:` は `@optional` に置かれている。m160.8195.0.1 では `didAddStream:` / `didRemoveStream:` も `@optional` になる。ObjC adapter の `OnAddStream` / `OnRemoveStream` は `RTC_ALLOW_PLAN_B_DEPRECATION_BEGIN/END` で囲まれているが、Unified Plan でも呼ばれる。したがって「Unified Plan では stream ベースのコールバックが呼ばれない」という前提は誤りであり、移行の根拠は m160 での optional 化と Plan B 廃止の予告によるものである。

## テスト方針

- sendrecv 接続でリモートストリームの追加・削除が正しく通知されることを実機で確認する。
- multistream 接続で複数のリモートストリームが正しく追加・削除されることを実機で確認する。
- 映像と音声の両方を受信している状態で片方の track だけを削除し、`onRemoveStream` が呼ばれず、残った track の `MediaStream` が `PeerChannel.streams` に残ることを、実機または実 `RTCPeerConnection` を使ったテストで確認する。
- Sora の publisher 切断時に `m=audio 0` / `m=video 0` を含む re-offer が届く構成で、片方の track だけが削除された場合も、最後の receiver が削除されるまで `onRemoveStream` が呼ばれないことを確認する。
- 受信ストリームの `onAddStream` / `onRemoveStream` が stream ごとに 1 回だけ呼ばれ、引数が `MediaStream` であることを確認する。映像 track と音声 track の到着順を入れ替えても同じ結果になることを確認する。
- リダイレクト後に旧接続の receiver 削除通知が届いても、新接続の `streams` と `onRemoveStream` に影響しないことを確認する。
- re-offer / update で既存 receiver の msid が変わらないことを確認する。msid が変わる場合は mapping の更新方法を別途設計する。

## 完了条件

- `Sora/PeerChannel.swift` の `peerConnection(_:didAdd stream:)` / `peerConnection(_:didRemove stream:)` の通知処理が削除され、m156 の必須要件を満たす空実装だけが残っていること。受信ストリームの `onAddStream` は `peerConnection(_:didAdd:streams:)` から、`onRemoveStream` は `peerConnection(_:didRemove:)` から呼ばれること。送信ストリームの `onAddStream` は既存の `initializeSenderStream` からの `add(stream:)` 経路のままであること。
- `peerConnection(_:didAdd:streams:)`（`func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream])`）が実装されており、以下の既存処理がすべて維持されていること:
  - 重複チェック（同一 `streamId` の stream が既存の場合は `MediaStream` を追加しない）
  - 自ストリームフィルタリング（`snapshot.isMultistream` かつ `streamId == clientId` の場合はスキップ）
  - audio track の `source.volume = MediaStreamAudioVolume.max` の設定（映像 track が先に到着し stream が既に追加済みの場合でも、後続の音声 receiver に設定されること）
- `peerConnection(_:didRemove:)`（`func peerConnection(_ peerConnection: RTCPeerConnection, didRemove rtpReceiver: RTCRtpReceiver)`）が実装されており、`receiverId` のマッピングから stream ID を特定し、その stream の最後の receiver が削除されたときだけ `onRemoveStream` が呼ばれること。
- 受信した音声と映像の片方だけが削除された場合に `onRemoveStream` が呼ばれず、残った track の `MediaStream` が `PeerChannel.streams` に残ること。
- リダイレクトおよび切断で `streams` をクリアする経路（`PeerChannelTransportStorage.removeAllStreams()`）で receiver マッピングもクリアされること。
- 公開 API の `onAddStream` / `onRemoveStream` の引数型が `MediaStream` のままで、受信ストリームは追加 1 回・削除 1 回、送信ストリームは追加 1 回呼ばれること。複数 stream の同時追加・削除時の相対順序は libwebrtc のコールバック順序に依存するため、厳密な順序の一致は求めない。
- リモートストリームが同一 `streamId` につき、ストリームの存続期間中に 1 回だけ追加・削除されること（映像 track と音声 track の到着順に依存しない）。
- re-offer / update で既存 receiver の msid が変わらないことを確認していること。変わる場合は mapping の更新方法が別途設計されていること。
- ログメッセージは英語、コメントは日本語で記述されていること。
- 既存のテストと本 issue で追加するテストがすべて通ること。
- `CHANGES.md` の `## develop` セクションの `### misc` に以下を追記すること（`### misc` が存在しない場合は新設すること）:
  ```
  - [UPDATE] リモートストリームの追加・削除通知を track ベースへ移行する
    - @voluntas
  ```
