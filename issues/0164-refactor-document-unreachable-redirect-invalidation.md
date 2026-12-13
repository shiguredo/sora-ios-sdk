# redirect 処理の旧 transport 無効化が到達しないことを明記する

- Created: 2026-09-18
- Completed:
- Priority: Low
- Branch: feature/refactor-document-unreachable-redirect-invalidation
- Polished: 2026-12-13

## 目的

redirect は Sora の仕様上 `connect` への応答としてのみ送信され、WebRTC 接続確立後にサーバーからクライアントへ送信して別のノードへリダイレクトさせることはできない。redirect の時点では `MediaStream` も DataChannel も RPC もまだ生成されていないため、`PeerChannel` の redirect 受理処理にある旧 transport の無効化は対象が常に空であり、実際には何も無効化しない。この前提のうち、`Sora/CameraVideoCapturer.swift` の `CameraCaptureOwnership` のコメントが redirect で `streams` が空になることに触れている。しかし、redirect が接続確立前にのみ発生することと、それによって無効化の対象 (`streams` / 登録済みの `DataChannel` / `rpcChannel`) が常に空になり `switchedToDataChannel` が常に false になるという前提は、コードにもテストにも書かれていない。そのため redirect が接続後にも起こり得ると読めてしまい、production では発生しない状態を手動で作るテストが残っている。前提を明記し、将来の読み手と、redirect に関わる変更の判断材料にする。

この issue では、無効化コードを残すか削除するかを決めずに、両案と判断材料を残す。

## 現状

`Sora/PeerChannel.swift` の `handleSignalingOverWebSocket` の `.redirect` ケースは、旧 transport の無効化として `invalidateMessagingAfterRedirect()` を呼び、その中で `switchedToDataChannel` を false にし、登録済みの `DataChannel` の参照と `rpcChannel` を取り出す。呼び出し元は取り出した `RPCChannel` を `invalidate(reason:)` し、`transportStorage.streams` の各 `MediaStream` を `terminate()` してから `transportStorage.removeAllStreams()` で配列を空にする。しかし redirect は `connect` への応答として、`didAdd` / `didOpen` より前に届くため、これらの対象は初期状態のままである。

- `streams` へ追加するのは `PeerChannel.add(stream:)` であり、呼び出し元は `initializeSenderStream(mid:)` と `peerConnection(_:didAdd:)` で、どちらも remote offer の受信後にしか実行されない。redirect 時は `streams` が空なので `stream.terminate()` は 1 度も呼ばれず、`redirect: terminated \(streamsToTerminate.count) streams` のログも出力されない (実機の redirect 確認でも出力されず、`streams` が空だった)。
- 登録済みの `DataChannel` は `peerConnection(_:didOpen:)` から `register(dataChannel:rpcChannel:)` で追加され、`switchedToDataChannel` も接続確立後の `switched` 受信で true になるため、redirect 時は登録が空で `switchedToDataChannel` は false のままである。
- `rpcChannel` は `peerConnection(_:didOpen:)` で rpc ラベルの `DataChannel` に対して `RPCChannel(dataChannel:)` が生成されて `register` で設定されるため redirect 時は nil で、`redirect: invalidated rpcChannel` のログも出力されない。

`SoraTests/PeerChannelRedirectInvalidationTests.swift` の 3 テスト (`testRedirectResetsSwitchedToDataChannelAndGeneration` / `testRedirectPreventsSendMessageToOldDataChannel` / `testRedirectReleasesRegisteredDataChannels`) は、`switchedToDataChannel = true` の代入や `register(dataChannel:rpcChannel:)` の直接呼び出しで「リダイレクト前の接続済み状態」を作ってから redirect を入力しており、production では到達しない状態を検証している。`SoraTests/PeerChannelMessagingRaceTests.swift` も `invalidateMessagingAfterRedirect()` を直接呼んで redirect の無効化を再現している。これらの意図がコメントから読み取れない。

`0135` は 2026-10-07 に `PeerChannelMessagingStorage` を導入し、`switchedToDataChannel` / 登録済みの `DataChannel` / `rpcChannel` の読み書きを 1 つの `NSLock` で保護して closed になった。`0127` は 2026-11-02 に、redirect の時点では `nativeChannel` も stats 要求も存在しないとしてコード変更なしで closed になった。どちらも無効化の到達性を変えないため、無効化を残すか削除するかの判断では、`0135` が導入した排他を維持することを前提にする。

## 設計方針

無効化を残すか削除するかは実装時に決める。どちらの案でも、redirect が接続確立前にのみ発生することと、無効化の対象 (`streams` / 登録済みの `DataChannel` / `rpcChannel`) が常に空で `switchedToDataChannel` が常に false であることをコードに明記する。無効化を残す案 (案 1) ではテストにも明記する。

### 案 1: 防御コードとして残し、到達しないことを明記する

- `Sora/PeerChannel.swift` の redirect 受理処理に、redirect が接続確立前にのみ発生すること、無効化の対象 (`streams` / 登録済みの `DataChannel` / `rpcChannel`) が常に空で `switchedToDataChannel` が常に false であること、防御として残す理由 (将来 redirect が別のタイミングで送られる仕様になった場合に旧 transport を確実に無効化する) を書く。
- `SoraTests/PeerChannelRedirectInvalidationTests.swift` と `SoraTests/PeerChannelMessagingRaceTests.swift` に、production では発生しない状態を防御の検証として作っていることを書く。
- 判断材料: 無効化の対象は常に空で `switchedToDataChannel` も常に false だが、`0135` が導入した `PeerChannelMessagingStorage` の排他は、`peerConnection(_:didOpen:)` や `basicDisconnect` などの書き込み経路と `MediaChannel.sendMessage` / `performRPC` の読み取り経路のために引き続き必要である。防御を残す場合も、この排他を維持する。

### 案 2: 到達しない無効化を削除する

- 削除するのは、redirect 受理処理の `invalidateMessagingAfterRedirect()` の呼び出しとそのメソッド自体 (その中の `switchedToDataChannel` の false 化、登録済みの `DataChannel` の取り出し、`rpcChannel` の取り出しと nil 化を含む)、`PeerChannelMessagingStorage` の `takeAllDataChannelsLocked()` (他に呼び出し元が無くなるため)、`invalidatedRPCChannel.invalidate(reason:)`、redirect 受理処理の `streamsToTerminate` の各 `MediaStream` への `terminate()` と、その直後の `transportStorage.removeAllStreams()`、および redirect 受理処理の `redirect: invalidating old transport` / `redirect: terminated N streams` / `redirect: invalidated rpcChannel` のログである。redirect 受理時はいずれも初期状態のままなので、削除しても production の状態と送受信の挙動は変わらない (無効化の開始を示すログは出力されなくなる)。
- 残すのは redirect に必要な `dataChannelGeneration` の更新と `isRedirecting` (`handleConnectionEvent(.redirectReceived)`)、`cancelDisconnectTimer()`、`nativeChannel?.close()`、`signalingChannel.redirect(location:)` とする。
- 無効化を削除すると、`handleSignalingOverWebSocket` の `.redirect` ケースのコメント、`PeerChannelMessagingStorage` の class doc、`switchedToDataChannel` の doc、`register(dataChannel:rpcChannel:)` の doc、`cameraCaptureOwnership` の doc、`MediaChannel.sendMessage(label:data:)` と `MediaChannel.performRPC` のコメントにある「redirect による無効化」を前提とした記述が実装と合わなくなる。これらも、redirect では無効化の対象が空で何も無効化しないことに合わせて更新する。
- `SoraTests/PeerChannelRedirectInvalidationTests.swift` の 3 テストは「リダイレクト前の接続済み状態」を手動で作って到達しない無効化を検証しており、無効化を削除すると成立しなくなるため削除する。redirect 受信時の `dataChannelGeneration` 更新と `isRedirecting` の検証は `SoraTests/ConnectionStateReducerTests.swift` が既に担っている。同じファイルに残る redirect と無関係な `testReAnswerFromReOfferProducesAnswerMatchingOfferMediaSections` は、テストクラス名・ファイル名とクラス doc を実態に合わせるか、適切なテストファイルへ移す (移設後に空になるファイルとクラスは削除する)。
- `SoraTests/PeerChannelMessagingRaceTests.swift` の `invalidateMessagingAfterRedirect()` を直接呼ぶ 4 テスト (`testSendMessageAndRedirectInvalidationRace` / `testSendMessageAfterRedirectInvalidationDoesNotReachOldDataChannel` / `testRPCChannelMessageAndRedirectInvalidationRace` / `testRPCAndRedirectInvalidationRace`) は、無効化を削除すると成立しない。`0135` が導入した排他の検証は `testRPCMessageAndDisconnectRace` など他の経路でも行っているため、これらの 4 テストは削除するか、`didOpen` / `basicDisconnect` の経路へ書き換える。`SoraTests/PeerChannelMessagingRaceTests.swift` のクラス doc も、残す経路に合わせて更新する。`MessagingRaceBox.invalidateMessagingAfterRedirect()` ヘルパーも、呼び出し元が無くなる場合は削除する。
- 判断材料: redirect 経由の書き込みが消えることで、`0135` が解消した競合のうち無効化の書き込み経路は消える。しかし `0135` が導入した `PeerChannelMessagingStorage` の排他は、`peerConnection(_:didOpen:)` や `basicDisconnect` などの書き込み経路と `MediaChannel.sendMessage` / `performRPC` の読み取り経路のために引き続き必要である。`0127` は stats 送信経路の遮断を扱ったが、redirect の時点で stats 要求が存在しないとして 2026-11-02 にコード変更なしで closed になっている。`nativeChannel?.close()` は残す。将来 redirect が接続後に送られる仕様になった場合は旧 stream の終端と旧 DataChannel / RPC の無効化が無いままになるため、その時点で設計し直すことになる。

## 完了条件

- `Sora/PeerChannel.swift` (および案 1 の場合は `SoraTests/PeerChannelRedirectInvalidationTests.swift` と `SoraTests/PeerChannelMessagingRaceTests.swift`) を読むと、redirect が接続確立前にのみ発生することと、無効化の対象 (`streams` / 登録済みの `DataChannel` / `rpcChannel`) が常に空で `switchedToDataChannel` が常に false であることが分かる。
- 案 1 を採る場合は、防御として残す理由がコードに書かれ、`0135` が導入した `PeerChannelMessagingStorage` の排他を維持することが issue に記録されている。
- 案 2 を採る場合は、`0135` が導入した排他を維持することと、`0127` がコード変更なしで closed になっていることが issue に記録されている。
- 案 2 を採る場合は、無効化を前提としていたテスト (`PeerChannelRedirectInvalidationTests.swift` の 3 テストと `PeerChannelMessagingRaceTests.swift` の redirect 無効化を直接呼ぶ 4 テスト) の削除または書き換え、無効化を前提とした既存コメント (`handleSignalingOverWebSocket` の `.redirect` ケース、`PeerChannelMessagingStorage`、`switchedToDataChannel`、`register(dataChannel:rpcChannel:)`、`cameraCaptureOwnership`、`MediaChannel.sendMessage`、`MediaChannel.performRPC`) の更新、および `PeerChannelRedirectInvalidationTests.swift` に残る `testReAnswerFromReOfferProducesAnswerMatchingOfferMediaSections` の移設またはテストクラス名・ファイル名とクラス doc の更新、`PeerChannelMessagingRaceTests.swift` のクラス doc の更新が issue に記録されている。
- 案 2 を採る場合は、不要になった `PeerChannelMessagingStorage.takeAllDataChannelsLocked()` と `MessagingRaceBox.invalidateMessagingAfterRedirect()` が削除されている。

## 解決方法
