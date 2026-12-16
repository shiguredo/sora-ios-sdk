# カメラ映像変換の内部型の命名と準拠を整理する

- Created: 2026-12-04
- Completed: {YYYY-MM-DD}
- Branch: feature/refactor-camera-video-fit-internal-types
- Polished: 2026-12-17

## 目的

0142 で追加した `CameraVideoFit` の内部型に、同じ意味のフィールド名の揺れ、実体と異なる名前、使われていない準拠が残っている。変換処理の読み手が意味を取り違えないように、内部型の命名と準拠を整理する。公開 API と挙動は変更しない。

## 現状

- `CameraVideoFit.Cover.scaleWidth` / `scaleHeight` と `CameraVideoFit.Contain.bufferWidth` / `bufferHeight` は、どちらも変換後の出力バッファの幅・高さを表しているが、名前が揃っていない。
- `CameraVideoFit.plan` の `inputAspect` / `outputAspect` は縦横比ではなく、入力サイズと出力サイズのクロス積で比較している。
- `CameraVideoFit.Cover` / `Contain` / `Plan` / `Size` は `Equatable, Sendable` に準拠しているが、production とテストのどちらでも型全体の比較や隔離境界での受け渡しをしておらず、現時点では使われていない。
- `CameraSettings.FitMode` は公開 API の `Sendable, Equatable` であり、API baseline に関わるため本 issue の対象外とする。
- `CameraVideoFit` の内部型は `Sora/CameraVideoFit.swift` にあり、`Contain` は `Sora/CameraVideoPixelBuffer.swift` の `makeContainBuffer` / `copy` から参照されている。0203 でファイル分割済みである。

## 設計方針

- `Cover.scaleWidth` / `scaleHeight` と `Contain.bufferWidth` / `bufferHeight` を、共通の `outputWidth` / `outputHeight` に統一する。`Plan` / `Cover` / `Contain` の構造は変更せず、各型のフィールド名の統一だけを行う。
- `plan` の `inputAspect` / `outputAspect` を、クロス積であることが分かる `inputAspectCross` / `outputAspectCross` へ改名する。
- `Cover` / `Contain` / `Plan` / `Size` の未使用の `Equatable` / `Sendable` を削除する。削除前に production / テストで型全体の比較・actor 境界での利用がないことを grep で確認する。
- `CameraVideoFitSettings` / `CameraVideoFitSettingsUpdate` の `Equatable` / `Sendable` は、owner テストの比較と非同期 API の受け渡しで使うため残す。
- `CameraSettings.FitMode` の公開準拠は変更しない。API baseline に差分を出さない。
- 公開 API のシグネチャと挙動は変更しない。

## テスト方針

- 既存の `CameraVideoFitTests` のフィールド参照を新しい名前に更新し、plan と画素変換の期待値が変わらないことを確認する。
- 型全体の比較をしていたテストがないことを確認する。もし `Equatable` の削除でテストが壊れる場合は、比較をフィールド単位へ変更する。
- API baseline が変更されていないことを `make api-check-fresh` または CI で確認する。

## 完了条件

- `CameraVideoFit.Cover` と `CameraVideoFit.Contain` の出力サイズのフィールド名が `outputWidth` / `outputHeight` に統一されていること。
- `CameraVideoFit.plan` のクロス積の変数名が `inputAspectCross` / `outputAspectCross` になっていること。
- `CameraVideoFit.Cover` / `Contain` / `Plan` / `Size` から未使用の `Equatable` / `Sendable` が削除されていること。
- `CameraVideoFitSettings` / `CameraVideoFitSettingsUpdate` の `Equatable` / `Sendable` が維持されていること。
- `CameraSettings.FitMode` の公開準拠と API baseline に変更がなく、`make api-check-fresh` または CI で確認できていること。
- `make fmt-lint` / `make lint` / device build / 全 `SoraTests` / consumer build が成功すること。

## 変更対象ファイル

- `Sora/CameraVideoFit.swift` (`CameraVideoFit.Cover` / `Contain` / `Plan` / `Size` の定義と `CameraVideoFit.plan` / `coverFrame` の参照)
- `Sora/CameraVideoPixelBuffer.swift` (`Contain` の出力サイズのフィールド参照の追従)
- `SoraTests/CameraVideoFitTests.swift` (フィールド名の追従)
