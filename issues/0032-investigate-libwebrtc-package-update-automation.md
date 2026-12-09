# libwebrtc の Swift Package 更新を自動化できるか調査する

- Priority: Low
- Created: 2026-06-03
- Completed:
- Model: Opus 4.8
- Branch: feature/add-libwebrtc-update-automation
- Polished: 2026-12-09

## 目的

libwebrtc のバージョン更新時に `Package.swift` のバージョン文字列と checksum を手作業で書き換えており、手順が煩雑でミスが起きやすい。Swift Package 側の更新をどこまで自動化できるかを調査し、方式を決定してスクリプトまたはワークフローを実装する。本 issue は調査だけでなく、決定した方式の実装と検証までを範囲とする。調査の結果、自動化しないと判断した場合は、その根拠を `## 解決方法` に記録して終了する。

## 優先度根拠

- バージョン更新のたびに発生する作業だが頻度は限られ、ユーザー影響のある不具合ではない。
- 自動化方式の選択に設計判断を要するため Low とする。

## 依存関係

`issues/0070-change-migrate-to-webrtc-c-xcframework.md` は `WebRTC.xcframework` から `libwebrtc_c.xcframework` への移行を扱う親 issue で、Phase 0 のみを範囲とする。2026-12-09 時点で Phase 1〜5 の issue は起票されておらず、`Package.swift` も `WebRTC.xcframework` のままである。0070 の「関連 issue」には「本 issue 着手時点で `issues/pending/` に移動し、Phase 0 完了後（移行確定後）に `libwebrtc_c.xcframework` 向けに書き直して再 active 化する」と記載されている。本 issue は現行の `WebRTC.xcframework` を前提に、`Package.swift` の更新自動化を調査・実装する。0070 の Phase 0 が完了して移行が確定した時点で、本 issue の自動化対象を `libwebrtc_c.xcframework` に読み替える必要があるかを再評価する。

## 現状

`Package.swift` の `let libwebrtcVersion` でバージョン文字列を定義し、`targets` 内の `binaryTarget` の `url:` は `libwebrtcVersion` を埋め込んだ URL を組み立て、`checksum:` は固定値を直書きしている。バージョン更新時は以下を手動で行う必要がある。

- `Package.swift` の `let libwebrtcVersion` の書き換え
- `WebRTC.xcframework.zip` をダウンロードして `swift package compute-checksum` で checksum を再計算し `binaryTarget` の `checksum:` を書き換え
- `CHANGES.md` への更新エントリ追記（手動のままとするか自動化するかは本 issue で決定する）

本 issue で自動化する範囲は、`Package.swift` の `libwebrtcVersion` と `checksum:` を必須とし、`CHANGES.md` の更新は手動のままとするか自動化するかを本 issue で決定する。`Sora/PackageInfo.swift` の `WebRTCInfo`、`README.md` の libwebrtc バッジ、`skills/sora-ios-sdk/SKILL.md`、`THIRD_PARTY_LICENSES.md` の更新は、libwebrtc のバージョン更新時に必要になるが本 issue の対象外とし、手動のままとする。

既存の `canary.py` は SDK 自身のバージョン文字列（`Sora/PackageInfo.swift`）を管理するツールであり、`Package.swift` の `libwebrtcVersion` や checksum の更新は対象外。本 issue の自動化対象と重複しない。

## 設計方針

以下の調査を行い、方式を決定した上で実装する。調査の結果、自動化しないと判断した場合は、その根拠を `## 解決方法` に記録して実装しない。

### 調査項目

1. **Package.swift のパース方法の決定**: `let libwebrtcVersion = "..."` と `checksum:` の値は、行番号固定や行単位の sed による置換では将来の改行・コメント挿入で壊れ得る。行番号固定による置換は採用せず、次の候補を比較して決定する。
   - 正規表現で対象を抽出し、`let libwebrtcVersion` と `checksum:` がそれぞれ 1 件だけマッチしたことを検証してから置換する方法
   - SwiftSyntax などの AST を解析し、対象の文字列リテラルだけを書き換える方法（自動化スクリプト側の依存として扱い、SDK の `Package.swift` の依存には追加しない）
   - `swift-package-manager` に manifest を書き換える公開 API があるかも確認する

   いずれの方法でも、書き換え後は `swift package dump-package` で manifest を評価できることを確認する。
2. **セキュリティモデルの確認**: ダウンロードした `WebRTC.xcframework.zip` から `swift package compute-checksum` で計算した値を自動コミットする場合、その値だけでは ZIP の真正性を保証できない。webrtc-build リリースに署名ファイルや `*.sha256` が提供されているか、GitHub API の release asset の `digest` (SHA-256) が取得できるかを確認し、ダウンロードした ZIP の checksum を独立した情報源と照合する方法を決める。案 B（GitHub Actions）で自動 PR を作成する際のサプライチェーンリスクへの対処方針も決める。
3. **webrtc-build リリース規則の確認**: `https://github.com/shiguredo-webrtc-build/webrtc-build/releases` でタグフォーマットが `m<major>.<branch>.<maintenance>.<revision>`（例: `m156.8078.5.1`、`m160.8195.0.1`、`m150.7871.3.5`）で安定しているかを確認し、結果を `## 解決方法` に記録する。末尾の `<revision>` は 0 とは限らないため、`mXXX.YYYY.Z.0` のように末尾を固定した正規表現は使わない。HTTP 404 等の失敗時の処理方針も合わせて決定する。
4. **方式の比較・決定**: 以下の観点で案 A と案 B を比較し、採用方式を決定する。
   - セキュリティ: 外部バイナリを誰の権限で取得するか（ローカル vs CI 環境）
   - 運用コスト: メンテナンス負担・runner コスト・失敗時のロールバック手順
   - CI との統合: 既存 `build.yml` / `consumer-test.yml` / `e2e-test.yml` は `push` で起動する。`GITHUB_TOKEN` で push して作成した自動 PR では `push` イベントの workflow が起動しないため、既存 CI が実行されない。PR の CI を実行する方法（GitHub App / PAT を使う、PR 作成後に `workflow_dispatch` で実行する、CI なしで手動確認する）も比較する。
   - トリガー: 手動実行のみか、webrtc-build のリリースイベント連動か
   - 案 A と案 B の併用の可否

  - **案 A**: `bin/` 配下のスクリプト（シェルまたは Python）として用意し、引数でバージョンを受け取る。`bin/` ディレクトリは現時点で存在しないため新設する。Python を選ぶ場合は `shiguredo-python` の規約に従う方法を、シェルを選ぶ場合はそのテスト方法を決定する。
  - **案 B**: GitHub Actions ワークフロー（`workflow_dispatch` でバージョン入力）として用意し、更新内容を PR として提出する。
    - `contents: write` と `pull-requests: write` の権限、PR の作成方法（`gh pr create` など）、リポジトリ設定で GitHub Actions による PR 作成が許可されているかを確認する。
    - `GITHUB_TOKEN` で作成した PR では既存 CI (`push` 起動) が実行されないため、CI を実行する方法（GitHub App / PAT、PR 作成後の `workflow_dispatch`、手動確認）も決める。
    - runner は `swift package compute-checksum` を実行できる環境（既存 `build.yml` と同じ `macos-26` など）を選ぶ。
    - PR のブランチ名とコミットメッセージは `shiguredo-git` の規約に従う（例: ブランチ名 `feature/update-libwebrtc-<version>`、コミットメッセージ `libwebrtc を <version> に更新する`）。

### 実装

決定した方式に従ってスクリプトまたはワークフローを実装する。案 A の場合は実装言語（シェル / Python）と、その言語の規約への適合方針を決定する。案 B の場合は `workflow_dispatch` の入力、`permissions`、PR の作成方法、CI を実行する方法を決定する。`CHANGES.md` の更新は手動作業として残すか自動化するかも決定し、自動化する場合は追記するエントリの形式と担当者の指定方法を決める。

## テスト方針

モック・スタブは使用しない。

- 実装したスクリプト / ワークフローを実際に実行し、`Package.swift` のバージョン文字列と checksum が正しく書き換えられることを確認する。
- ダウンロードした `WebRTC.xcframework.zip` のローカルパスに対する `swift package compute-checksum` の出力と、書き換え後の `checksum:` の値が一致することを確認する。
- 書き換え後に `build.yml` に準じたコマンドでビルドが通ることを確認する。
- `CHANGES.md` の更新を自動化する場合、`## develop` の `[UPDATE]` の位置に `[UPDATE] libwebrtc を <version> に更新する` の形式のエントリと担当者行が 1 件だけ追記されることを確認する。手動のままとする場合はこの確認を対象外とする。
- 案 B を採用する場合、`workflow_dispatch` はワークフローが既定ブランチにないと実行できないため、マージ前に実行する方法（`act` を使う、ワークフローから呼ぶスクリプトをローカルで実行する、テスト用のリポジトリで `workflow_dispatch` を実行するなど）を決める。テストで作成した PR を残さないよう、`dry_run` 入力を用意するか、テスト用のブランチ / リポジトリで実行する。

## 完了条件

- 調査の結果、自動化しないと判断した場合は、その根拠と代替の運用（手動手順の維持・改善）を `## 解決方法` に記録し、以下の実装・テスト・`CHANGES.md` の追記は行わない。
- Package.swift のパース・書き換え方法が決定され、`## 解決方法` に記録されていること。
- セキュリティモデル（checksum 信頼性確保の方針）が `## 解決方法` に記録されていること。
- webrtc-build のタグフォーマットの安定性確認結果とエラー処理方針が `## 解決方法` に記録されていること。
- 案 A / 案 B の比較結果と採用方式の根拠が `## 解決方法` に記録されていること。
- 採用した方式の実装言語・実行方法・必要な権限が `## 解決方法` に記録されていること。案 B の場合は CI を実行する方法も記録されていること。
- `CHANGES.md` のバージョン更新エントリを自動化するか手動のままにするかが決定され、`## 解決方法` に記録されていること。自動化する場合は、`## develop` の `[UPDATE]` の位置に `[UPDATE] libwebrtc を <version> に更新する` の形式で追記し、担当者の指定方法も記録されていること。
- 決定した方式に従ってスクリプトまたはワークフローが実装されていること。
- テスト方針に記載した確認がすべて完了していること。
- `CHANGES.md` の `## develop` セクションの `### misc` に以下を追記すること（`### misc` セクションが存在しない場合は新設すること）:
  ```
  - [ADD] libwebrtc Swift Package 更新の自動化を追加する
    - @voluntas
  ```

## 解決方法
