# DataChannel の zlib 解凍経路でメモリ解放の契約違反と切り詰めの見逃しを修正する

- Created: 2026-12-22
- Completed: 2026-12-23
- Branch: feature/fix-data-channel-zlib-unzip-memory-and-truncation
- Polished: 2026-12-23

## 目的

`Sora/DataChannel.swift` の `ZLibUtil.unzip` で、成功経路のメモリ解放が `UnsafeMutablePointer.allocate(capacity:)` の契約に反しており、展開結果が出力バッファを超えたときの切り詰めも正しく検出していない。圧縮を有効にした DataChannel の受信経路で未定義動作を避け、切り詰めたデータを成功として扱わないようにする。

## 現状

- `ZLibUtil.unzip` は `destinationBuffer` を `UnsafeMutablePointer<UInt8>.allocate(capacity:)` で確保しているが、成功経路では `Data(bytesNoCopy:count:deallocator: .free)` に渡して解放している。Swift の `allocate` で確保したメモリは `deallocate()` で解放する契約であり、`.free` はプログラミングエラーで未定義動作になり得る ([UnsafeMutablePointer.allocate(capacity:)](<https://docs.swift.org/main/documentation/swift/unsafemutablepointer/allocate(capacity:)/>))。`zip` は `defer` で `deallocate()` しており、`unzip` の `size == 0` 経路も `deallocate()` を使っているため、成功経路だけが契約から外れている。
- `compression_decode_buffer` は、出力バッファが不足した場合に先頭 `dst_size` バイトを書いて `dst_size` を返す ([compression_decode_buffer](<https://developer.apple.com/documentation/compression/compression_decode_buffer(_:_:_:_:_:_:)>)）。現在の `unzip` は `size == 0` のみを失敗とみなすため、`bufferSize` を超える結果が `size == bufferSize` として成功扱いになる。その後の Adler-32 比較で通常は不一致になるが、一致した場合は切り詰めたデータを返す。直前のコメント「解凍結果が bufferSize を超えると compression_decode_buffer は 0 を返し」も Apple の仕様と異なる。
- 圧縮を有効にした DataChannel の正常系は単体テストと E2E で未カバーであり、既存の圧縮テストは空の `Data` を送ったときの失敗経路だけである。`compress: true` の成功往復と、出力バッファを超える展開結果のテストがない。
- 0212 の差分レビューで確認した既存の問題であり、0212 の strict memory safety 対応で `unsafe` とコメントが追加された箇所である。0003 では zlib の入力長チェックと `size == 0` 経路のリークを修正しているが、解放契約と切り詰め検出は残っている。

## 再現手順

- 解放契約: `compress: true` の DataChannel を開き、圧縮に成功するメッセージを送受信する。`ZLibUtil.unzip` の成功経路で `UnsafeMutablePointer.allocate` のメモリが `.free` に渡る。実行時にクラッシュするかどうかは環境依存で、API 契約上は未定義動作である。
- 切り詰め: `ZLibUtil.unzip` に、展開結果が `bufferSize` を超える圧縮データを渡す。`compression_decode_buffer` は `dst_size` を返し、現在のコードは `size == bufferSize` を成功として処理する。たとえば、先頭 `bufferSize` バイトに 65521 バイトのゼロを続けたデータを圧縮すると、切り詰めたデータの Adler-32 が元データと一致するため、切り詰めたデータが返る。

## 設計方針

- `destinationBuffer` の確保と解放を `allocate` / `deallocate` の組に統一する。成功経路はコピーを避けるため、`Data(bytesNoCopy:count:deallocator:)` の `.custom` deallocator で渡されたポインタを `UInt8` 型に戻して `deallocate()` する。チェックサム不一致や切り詰めで `nil` を返す場合も、解放されずに残るバッファを作らない。
- 解凍結果が `bufferSize` を超えた場合は、切り詰めたデータを成功として返さず失敗とする。decode 用バッファを `bufferSize + 1` バイト確保し、`size > bufferSize` を検出して `nil` を返す。`size == bufferSize` は正当な最大長として成功のまま扱う。`compression_stream` への移行は本 issue では扱わない。
- コメントを Apple の仕様に合わせて修正する。切り詰めの判定と、`size == bufferSize` が正当な結果である場合を区別する。
- テストは実 API のみを使い、モックやスタブを使用しない。`ZLibUtil.unzip` の境界値 (最大長の成功、展開結果が `bufferSize` を超える場合の失敗、空入力や短い入力の失敗) を直接確認するため、`ZLibUtil` を internal にする。`ZLibUtil` を internal にしても公開 API は変わらない。展開結果が `bufferSize` を超えるテストには、切り詰めたデータの Adler-32 が保存チェックサムと一致する入力 (例: 先頭 `bufferSize` バイトに 65521 バイトのゼロを続けたデータ) を含め、現行実装なら切り詰めたデータを返す条件を固定する。`compress: true` の DataChannel については、`SoraTests/PeerChannelMessagingRaceTests.swift` に成功往復と受信失敗時の非配送のテストを追加し、解凍失敗時の error ログに label を含める。

## 完了条件

- `ZLibUtil.unzip` のすべての経路で、`destinationBuffer` が `allocate` と `deallocate` の対応する方法で解放され、`.free` を使用していないこと。
- `bufferSize` を超える展開結果を成功として返さず、失敗として扱うこと。`size == bufferSize` の正当な最大長は成功のまま扱うこと。コメントが Apple の仕様と一致していること。
- `compress: true` の DataChannel の成功往復、展開結果が `bufferSize` を超える圧縮データ (切り詰めたデータのチェックサムが一致する場合を含む)、`ZLibUtil.unzip` の境界値のテストが追加され、既存の `testSendMessageCompressionFailureReturnsError` を含む `SoraTests` が成功すること。
- 公開 API と、範囲内の正常な圧縮データの観測挙動が変わらないこと。

## 変更対象

- `Sora/DataChannel.swift` の `ZLibUtil.unzip`、`ZLibUtil` の internal 化、解凍失敗ログの label 追加
- `SoraTests/PeerChannelMessagingRaceTests.swift` の DataChannel 圧縮往復・受信失敗テスト
- `SoraTests/DataChannelCompressionTests.swift` の `ZLibUtil.unzip` 境界値・zlib 形式テスト (新規ファイル)
- `CHANGES.md` の `## develop` の `[FIX]` エントリ

## 関連 issue

- `0003`: `ZLibUtil.unzip` の入力長チェックと `size == 0` 経路のリークを修正した既存 issue。本 issue は残っている解放契約と切り詰め検出を扱う。
- `0211`: strict memory safety mode 導入前の調査。DataChannel の unsafe 使用を確認している。
- `0212`: strict memory safety mode 導入。本問題は差分レビューで確認した。

## 解決方法

### 1. メモリ解放契約の統一

`ZLibUtil.unzip` の成功経路で、`UnsafeMutablePointer.allocate(capacity:)` により確保した `destinationBuffer` を `Data(bytesNoCopy:count:deallocator:)` の `.custom` deallocator に渡し、`UInt8` 型のポインタへ戻して `deallocate()` するように変更した。失敗経路 (`size == 0` や最大長超過) は `guard` の中で `deallocate()` してから `nil` を返すようにした。`.free` は使用していない。チェックサム不一致で `nil` を返す場合も、生成した `Data` の初期化時または解放時に同じ deallocator がバッファを 1 回だけ解放する。

### 2. 出力バッファ超過 (切り詰め) の検出

decode 用バッファを `bufferSize + 1` バイト確保し、`compression_decode_buffer` の戻り値が `size > bufferSize` の場合は切り詰めたデータを成功として返さず `nil` を返すように変更した。`size == bufferSize` は正当な最大長として成功のまま扱う。`compression_decode_buffer` が出力バッファ不足時に先頭 `dst_size` バイトを書いて `dst_size` を返す仕様に合わせてコメントを修正した。`bufferSize` は `ZLibUtil` の internal な static 定数として zip / unzip / テストで共有した。解凍に失敗したときの error ログに DataChannel の label を追加した。

### 3. テスト追加

- `SoraTests/DataChannelCompressionTests.swift` を新規作成し、`ZLibUtil.unzip` の通常往復、短いデータの往復、`bufferSize` ちょうどの成功、`bufferSize` 超過 (切り詰めたデータの Adler-32 が保存チェックサムと一致する場合を含む)、`bufferSize + 1` ちょうどの境界、チェックサム不一致、空出力、不正な圧縮データ、7 バイト未満と 7 バイトちょうどの入力、非ゼロの startIndex を持つ Data の slice、固定の zlib データと zip 出力のヘッダー・チェックサムを検証するテストを追加した。
- `SoraTests/PeerChannelMessagingRaceTests.swift` に `testSendMessageCompressedRoundTrip` と `testCompressedDataChannelReceiveFailureIsNotDelivered` を追加し、`compress: true` の DataChannel で `MediaChannel.sendMessage` から送信したデータが対向で解凍されて届く成功往復と、壊れた圧縮データを受信した場合に error ログを出してメッセージを配送しないことを検証するようにした。
- `ZLibUtil` を internal にしてテストから直接呼び出せるようにした。公開 API は変更していない。

### 4. 検証

- `xcodebuild build-for-testing -scheme Sora-Package` が成功し、シミュレータで `SoraTests` 全体 726 件 (skip 43) が失敗 0 件で成功した。
- `swift format lint --strict` が違反 0 件で成功した。
- SwiftLint 0.63.2 を直接 `swiftlint lint --strict` で実行し、`.swiftlint.yml` の対象 (Sora と consumer) で違反 0 件だった。`SoraTests` は `.swiftlint.yml` の対象外である。
- `iphoneos27.0` に対して `OTHER_SWIFT_FLAGS='-warnings-as-errors -Wwarning DeprecatedDeclaration -strict-memory-safety'` を指定した device build が成功した。CI は `iphoneos26.5` と `Makefile` の同種のフラグで build する。
