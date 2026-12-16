# 廃止した MediaChannelConfiguration クラスを削除する

- Created: 2026-09-24
- Completed: {YYYY-MM-DD}
- Branch: feature/remove-media-channel-configuration
- Polished: 2026-12-17

## 目的

`@available(*, unavailable)` で既に利用不可にした `MediaChannelConfiguration` クラスと、その定義内だけに残る `// TODO: RTCConfiguration` コメントを削除し、廃止 API の残骸をコードベースから取り除く。

## 現状

- `Sora/MediaChannelConfiguration.swift`（19 行）に `public class MediaChannelConfiguration` が `@available(*, unavailable, message: "このクラスは廃止予定です。廃止後も利用したい場合はこのクラス定義をご自身のソースに組み込んで利用してください。")` 付きで残っている。
- 同ファイル末尾に `// TODO:` と `// TODO: RTCConfiguration` のコメントが残っている。
- クラス本体（`maxBitRate` / `connectionMetadata` / `multistreamEnabled` 等）も全て不要だが、`unavailable` のため削除しても既存利用者にコンパイルエラーは発生しない。
- `Sora/`・`SoraTests/`・`TestConsumers/` に本クラスを参照するコードは無い。参照があるのは `skills/sora-ios-sdk/SKILL.md` の「非推奨 API」表と `CHANGES.md` の変更履歴だけである。

## 設計方針

- `Sora/MediaChannelConfiguration.swift` を削除する。
- `skills/sora-ios-sdk/SKILL.md` の「非推奨 API」表から `MediaChannelConfiguration` の行を削除する。`CHANGES.md` の過去の変更履歴にある `MediaChannelConfiguration` の参照は履歴なので残す。
- `CHANGES.md` の `## develop` の種別順の主リストに `[CHANGE]` エントリを追加し、`MediaChannelConfiguration` を削除することを書く。担当者行はエントリの最後に 2 文字インデントで付ける。
- 公開 API baseline には `MediaChannelConfiguration` が含まれていないため、baseline の再生成は不要。`make api-check-fresh` で差分が無いことを確認する。

## テスト方針

モックやスタブは使用しない。検証は Xcode 26.6 と `iphoneos26.5` の環境で行う。版数は着手時点の `Makefile` の `API_XCODE` / `XCODE_SDK` と baseline の file 名に読み替える。

- 削除後に `git grep -n --untracked MediaChannelConfiguration -- . ':!issues' ':!CHANGES.md'` が 0 件であることを確認する。
- `make build` が成功することを確認する。
- `make api-check-fresh` が成功することを確認する (`MediaChannelConfiguration` は公開 API baseline に含まれていないため、baseline の再生成は不要)。
- `wc -l` で `Sora/` の行数を再計測し、`issues/0070-change-migrate-to-webrtc-c-xcframework.md` の該当箇所を更新したことを確認する。

## 完了条件

- `Sora/MediaChannelConfiguration.swift` が削除され、`git grep -n --untracked MediaChannelConfiguration -- . ':!issues' ':!CHANGES.md'` が 0 件である。
- `skills/sora-ios-sdk/SKILL.md` の「非推奨 API」表に `MediaChannelConfiguration` の参照が残っていない。
- `CHANGES.md` の `## develop` の種別順の主リスト (`### misc` ではない) に `[CHANGE]` エントリが追加され、`MediaChannelConfiguration` を削除することが書かれ、担当者行がエントリの最後に 2 文字インデントで付いている。
- `make build` が成功する。
- `make api-check-fresh` が成功する (公開 API baseline に `MediaChannelConfiguration` は含まれていないため、再生成は不要)。
- `issues/0070-change-migrate-to-webrtc-c-xcframework.md` の `Sora/*.swift` 計、`Sora/` 配下計、12 行目・75 行目・418 行目の `Sora/` 行数の記述が、着手時に `wc -l` で再計測した値と実施日で更新され、12 行目と 75 行目の計測日の注記も更新されていること。行数表に `MediaChannelConfiguration.swift` の行は無い (`import WebRTC` を含まないため) ので、表の行の追加・削除は不要。

## 解決方法

- `Sora/MediaChannelConfiguration.swift` の削除、`skills/sora-ios-sdk/SKILL.md` の「非推奨 API」表の行削除、`CHANGES.md` の `## develop` への `[CHANGE]` の追加を行う。
