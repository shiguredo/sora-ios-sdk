# DeviceInfo の currentMachineName() で sysctl 失敗時に未初期化メモリを読まないようにする

- Created: 2026-12-22
- Completed: {YYYY-MM-DD}
- Branch: feature/fix-device-info-sysctl-failure
- Polished: 2026-12-23

## 目的

`Sora/DeviceInfo.swift` の `currentMachineName()` は、`hw.machine` を取得する 2 回の `sysctlbyname` 呼び出しの戻り値を確認していない。失敗時に長さ 0 のバッファや未初期化のバッファを `String(cString:)` へ渡す可能性があり、未定義動作を避けるために戻り値と長さを検証する。

## 現状

- `currentMachineName()` は、1 回目の `sysctlbyname` で必要なバッファ長を取得し、その値で `machineNamePtr` を確保して 2 回目の `sysctlbyname` を呼んでいる。両方の戻り値を無視している。
- 1 回目が失敗した場合、`machineNameLen` は 0 のままとなり、容量 0 の `machineNamePtr` を確保して 2 回目を呼ぶ。2 回目も失敗した場合に `String(cString:)` を呼ぶ経路があり、未初期化または範囲外のメモリを読む可能性がある。
- 追加されたコメントは「`machineNameLen` バイトの範囲へ書き込み、NUL 終端の文字列を読む」と成功を前提にしている。0212 の strict memory safety 対応で `unsafe` とコメントが追加された箇所だが、元のエラー処理不足は 0212 以前からある。
- `currentMachineName()` は `DeviceInfo.makeSnapshot()` から呼ばれ、`DeviceInfo.machineName` に反映される。通常の成功環境では問題が表面化しないため、既存のテストで失敗経路は確認されていない。

## 再現手順

- `sysctlbyname("hw.machine", ...)` が失敗する状況で `currentMachineName()` を呼ぶ。失敗時は `machineNameLen` が 0 のまま、または 2 回目の呼び出し後も無効なバッファのまま `String(cString:)` に到達する。通常の成功環境では再現しない。

## 設計方針

- 1 回目と 2 回目の `sysctlbyname` の戻り値が `0` であることを確認し、成功した場合だけ得られた長さを使用する。`machineNameLen > 0` を確認し、失敗時は空文字を返す。
- 確保した `machineKeyPtr` と `machineNamePtr` は `defer` で確実に `deallocate()` する。エラー時の早期 return でもリークしないようにする。
- `String(cString:)` は、2 回目の `sysctlbyname` が成功した後に、`machineNameLen > 0` かつ `machineNameLen <= machineNamePtr.count` であり、`machineNamePtr[machineNameLen - 1] == 0` で NUL 終端されていることを確認してから呼ぶ。コメントを成功時・失敗時の挙動に合わせて修正する。
- 失敗経路のテストは、モックやスタブを使わずに実 `sysctlbyname` で検証する。`Sora/DeviceInfo.swift` に sysctl key を引数に取る internal な helper を追加し、`currentMachineName()` は `"hw.machine"` を渡す。テストは存在しない key を helper に渡して失敗経路を確認する。

## 完了条件

- 2 回の `sysctlbyname` の戻り値が `0` であることと `machineNameLen > 0`、`machineNameLen <= machineNamePtr.count`、`machineNamePtr[machineNameLen - 1] == 0` が確認され、失敗時に未初期化または範囲外のメモリを `String(cString:)` で読まないこと。
- 失敗時に空文字が返り、成功時の `machineName` の取得結果が変わらないこと。
- sysctl key を引数に取る internal な helper と、存在しない key を渡す実 API のテストで、モックやスタブを使わずに失敗経路が確認されていること。
- `machineKeyPtr` と `machineNamePtr` がすべての経路で解放されること。
- 既存の `DeviceInfoTests` が成功すること。

## 変更対象

- `Sora/DeviceInfo.swift` の `currentMachineName()` と sysctl key を引数に取る internal な helper
- `SoraTests/DeviceInfoTests.swift`

## 関連 issue

- `0211`: strict memory safety mode 導入前の調査。`DeviceInfo.swift` の unsafe 使用を確認している。
- `0212`: strict memory safety mode 導入。本問題は差分レビューで確認した。
