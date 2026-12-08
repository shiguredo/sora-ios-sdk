# カメラ映像変換の内部型の命名と準拠を整理する

- Created: 2026-12-04
- Completed: {YYYY-MM-DD}
- Branch: feature/refactor-camera-video-fit-internal-types
- Polished: {YYYY-MM-DD}

## 目的

0142 で追加した `CameraVideoFit` の内部型に、同じ意味のフィールド名の揺れ、実体と異なる名前、使われていない準拠が残っている。変換処理の読み手が意味を取り違えないように、内部型の命名と準拠を整理する。公開 API と挙動は変更しない。

## 現状

- `CameraVideoFit.Cover.scaleWidth` / `scaleHeight` と `CameraVideoFit.Contain.bufferWidth` / `bufferHeight` は、どちらも変換後の出力バッファの幅・高さを表しているが、名前が揃っていない。
- `CameraVideoFit.plan` の `inputAspect` / `outputAspect` は縦横比ではなく、入力サイズと出力サイズのクロス積で比較している。
- `CameraVideoFit.Cover` / `Contain` / `Plan` / `Size` は `Equatable, Sendable` に準拠しているが、production とテストのどちらでも型全体の比較や隔離境界での受け渡しをしておらず、現時点では使われていない。
- `CameraSettings.FitMode` は公開 API の `Sendable, Equatable` であり、API baseline に関わるため本 issue の対象外とする。

## 設計方針

- `Cover.scaleWidth` / `scaleHeight` と `Contain.bufferWidth` / `bufferHeight` を、共通の `outputWidth` / `outputHeight` に統一する。必要なら `Plan` に共通の出力サイズを持たせる。
- `plan` の `inputAspect` / `outputAspect` を、クロス積であることが分かる `inputAspectCross` / `outputAspectCross` などへ改名する。またはクロス積を返す小さなヘルパーに切り出す。
- `Cover` / `Contain` / `Plan` / `Size` の未使用の `Equatable` / `Sendable` を削除する。削除前に production / テストで型全体の比較・actor 境界での利用がないことを grep で確認する。
- `CameraVideoFitSettings` / `CameraVideoFitSettingsUpdate` の `Equatable` / `Sendable` は、owner テストの比較と非同期 API の受け渡しで使うため残す。
- `CameraSettings.FitMode` の公開準拠は変更しない。API baseline に差分を出さない。
- 公開 API のシグネチャと挙動は変更しない。

## テスト方針

- 既存の `CameraVideoFitTests` のフィールド参照を新しい名前に更新し、plan と画素変換の期待値が変わらないことを確認する。
- 型全体の比較をしていたテストがないことを確認する。もし `Equatable` の削除でテストが壊れる場合は、比較をフィールド単位へ変更する。
- API baseline が変更されていないことを `make api-check-fresh` または CI で確認する。

## 完了条件

- cover / contain の出力サイズのフィールド名が統一されていること。
- クロス積の変数名またはヘルパーが実体を表していること。
- 未使用の `Equatable` / `Sendable` が内部型から削除されていること。
- `CameraSettings.FitMode` の公開準拠と API baseline に変更がないこと。
- `make fmt-lint` / `make lint` / device build / 全 `SoraTests` / consumer build が成功すること。

## 変更対象ファイル

- `Sora/CameraVideoCapturer.swift` (`CameraVideoFit` の内部型)
- `SoraTests/CameraVideoFitTests.swift` (フィールド名の追従)
- 分割後のファイル構成になっている場合は、`CameraVideoFit` を定義するファイル
