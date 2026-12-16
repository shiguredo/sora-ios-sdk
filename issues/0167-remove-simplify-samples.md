# sora-ios-sdk-samples をビデオチャットアプリ 1 種類に集約する

- Created: 2026-09-23
- Completed: {YYYY-MM-DD}
- Priority: Medium
- Branch: feature/remove-simplify-samples
- Polished: 2026-12-17
- Deps-Open: 0054

## 目的

検証用途の機能を `sora-ios-sdk-devtools` (DevTools) へ移したうえで、`sora-ios-sdk-samples` から VideoChatSample 以外のサンプルを削除し、ビデオチャットアプリ 1 種類 (VideoChatSample) に集約する。samples を「機能を軽く試したり実装の参考にするためのサンプル」としての位置付けに戻す。

## 背景

- `sora-ios-sdk-samples` に検証用の機能を足し続けるのは望ましくない。samples は機能を軽く試したり実装の参考にするためのサンプルであり、検証のためにあるものではない (0054 の方針と同じ)
- 検証用途の機能の DevTools への移設は別 issue (0054) で扱う。0054 は sora-ios-sdk-samples が提供している VideoChatSample / SimulcastSample / SpotlightSample / DataChannelSample / DecoStreamingSample / ScreenCastSample / RPCSample の 7 サンプルをマージして検証ツールを作成するため、本 issue は 0054 の完了後に着手する。移設前に samples から削除すると、0054 のマージ元の実装が失われる
- 変更するのは `sora-ios-sdk-samples` リポジトリで、`sora-ios-sdk` 本体のコードは変更しない。`Branch:` は `sora-ios-sdk-samples` に切るブランチ名である
- CallKitSample は 0018 で 2026-11-27 に追加された。0054 の DevTools のマージ対象は上記の 7 サンプルであり、CallKitSample は含まれていない。本 issue では CallKitSample も DevTools へ移さず削除する

## 現状

- `sora-ios-sdk-samples` は 1 つの SamplesApp に次の 8 サンプルを内包している
  - VideoChatSample (ビデオチャット)
  - SimulcastSample (サイマルキャスト)
  - SpotlightSample (スポットライト)
  - DataChannelSample (メッセージング)
  - DecoStreamingSample (デコ動画配信)
  - ScreenCastSample (スクリーンキャスト)
  - RPCSample (RPC 機能)
  - CallKitSample (CallKit 音声通話)
- `SamplesApp/SamplesApp/MainMenuView.swift` の `MainMenuView` のサンプル一覧は上記 8 サンプルを表示する
- VideoChatSample はコーデック選択、映像ビットレート、カメラ・マイクの初期状態、映像・音声ミュートなどの設定を持つ
- `SamplesApp/SamplesApp/Shared/` 配下の共通部品のうち、`AnyCodable` は RPCSample だけが利用し、`SignalingParser` と `SoraEventLogging` はどのサンプルからも利用されていない

## 設計方針

- 削除対象は SimulcastSample / SpotlightSample / DataChannelSample / DecoStreamingSample / ScreenCastSample / RPCSample / CallKitSample の 7 種類と、VideoChatSample が利用しない共通部品 (`SamplesApp/Shared/` 配下を含む) とする
- 残すのは VideoChatSample と、それが利用する共通部品のみとする。VideoChatSample が持つ設定 (コーデック選択、映像・音声のミュート、ビットレート指定など) は SDK の利用例として維持し、削除しない
- SamplesApp の起動メニュー (`MainMenuView` のサンプル一覧) も VideoChatSample のみの構成へ減らす
- `sora-ios-sdk-samples/README.md` のサンプル紹介から削除対象を除く
- CallKitSample の削除に伴い、CallKitSample に固有の設定・リソース (`SamplesApp/Configs/Info.plist` の `UIBackgroundModes` の `voip` など) も削除する。`audio` は VideoChatSample で引き続き必要な場合だけ残す

## 完了条件

- `sora-ios-sdk-samples` の SamplesApp がビデオチャットアプリ 1 種類 (VideoChatSample) の構成になっていること (`MainMenuView` のサンプル一覧が VideoChatSample のみであることを含む)
- 削除対象の 7 サンプルと、VideoChatSample が利用しない共通部品が `sora-ios-sdk-samples` から削除されていること
- CallKitSample に固有の設定・リソースが `sora-ios-sdk-samples` から削除されていること
- `sora-ios-sdk-samples/README.md` に削除対象のサンプル紹介が残っていないこと
- `sora-ios-sdk-samples/CHANGES.md` の `## develop` に、サンプルを VideoChatSample 1 種類に集約する変更を `[CHANGE]` として記載すること

## 変更対象

- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Features/` 配下の削除対象サンプル
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/Shared/` 配下の削除対象の共通部品
- `sora-ios-sdk-samples/SamplesApp/SamplesApp/MainMenuView.swift`
- `sora-ios-sdk-samples/SamplesApp/Configs/Info.plist`
- `sora-ios-sdk-samples/README.md`
- `sora-ios-sdk-samples/CHANGES.md`
