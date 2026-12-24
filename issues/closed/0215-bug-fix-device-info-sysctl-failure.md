# DeviceInfo の currentMachineName() で sysctl 失敗時の未初期化・範囲外のメモリ読み取りを防ぐ

- Created: 2026-12-22
- Completed: 2026-12-24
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
- 実 API の失敗経路は、存在しない sysctl name を `currentSysctlString(sysctlName:)` に渡して確認する。2 回目の呼び出しが成功しても末尾が NUL でない値を返す sysctl name (例: `hw.cputype`) を渡した場合は空文字を返す。

## 設計方針

- 1 回目と 2 回目の `sysctlbyname` の戻り値が `0` であることを確認し、成功した場合だけ得られた長さを使用する。`valueLen > 0` を確認し、失敗時は空文字を返す。
- 確保した `sysctlNamePtr` と `valuePtr` は `defer` で確実に `deallocate()` する。エラー時の早期 return でもリークしないようにする。
- `String(cString:)` は、2 回目の `sysctlbyname` が成功した後に、`valueLen > 0` かつ `valueLen <= valuePtr.count` であり、`valuePtr[valueLen - 1] == 0` で NUL 終端されていることを確認してから呼ぶ。コメントを成功時・失敗時の挙動に合わせて修正する。
- 値が NUL 終端された文字列である sysctl name だけを受け取る契約を doc comment に明記する。埋め込み NUL を含む name は受け付けない。
- `Sora/DeviceInfo.swift` に sysctl name を引数に取る internal な `currentSysctlString(sysctlName:)` を追加し、`currentMachineName()` は `"hw.machine"` を渡す。
- 戻り値、長さ、容量の判定は副作用のない internal な `isUsableSysctlLength` に分け、境界値をテストする。
- 失敗経路のテストは、モックやスタブを使わずに実 `sysctlbyname` で検証する。存在しない sysctl name、NUL 終端されない値を返す `hw.cputype`、埋め込み NUL を含む name を渡すテストを追加する。
- 失敗時は空文字を返し、原因を追えるよう `Logger.warn(type: .sora, message:)` で警告ログを出力する。

## 完了条件

- 2 回の `sysctlbyname` の戻り値が `0` であることと `valueLen > 0`、`valueLen <= valuePtr.count`、`valuePtr[valueLen - 1] == 0` が確認され、失敗時に未初期化または範囲外のメモリを `String(cString:)` で読まないこと。
- 失敗時に空文字が返り、成功時の `machineName` の取得結果が変わらないこと。
- 失敗時に警告ログが出力されること。
- sysctl name を引数に取る internal な helper と、存在しない sysctl name を渡す実 API のテストで、モックやスタブを使わずに失敗経路が確認されていること。
- 戻り値、長さ、容量の各判定が境界値のテストで確認され、末尾 NUL の判定が `hw.cputype` を渡す実 API のテストで確認されていること。
- 埋め込み NUL を含む sysctl name を渡すと空文字が返ること。
- `sysctlNamePtr` と `valuePtr` がすべての経路で解放されること。
- 既存の `DeviceInfoTests` が成功すること。

## 変更対象

- `Sora/DeviceInfo.swift` の `currentMachineName()`、`currentSysctlString(sysctlName:)`、`isUsableSysctlLength(result:length:)`、`isUsableSysctlLength(result:length:capacity:)`
- `SoraTests/DeviceInfoTests.swift`
- `CHANGES.md` の `## develop` の `[FIX]` エントリ

## 関連 issue

- `0211`: strict memory safety mode 導入前の調査。`DeviceInfo.swift` の unsafe 使用を確認している。
- `0212`: strict memory safety mode 導入。本問題は差分レビューで確認した。

## 解決方法

### 1. sysctl の戻り値と長さの検証

`Sora/DeviceInfo.swift` に sysctl name を引数に取る internal helper `currentSysctlString(sysctlName:)` を追加し、`currentMachineName()` は `"hw.machine"` を渡すようにした。1 回目で必要なバッファ長を取得し、2 回目で確保したバッファへ値を書き込む 2 段階の呼び出しは元実装から変更していない。

1 回目の戻り値と長さは `isUsableSysctlLength(result:length:)` で確認し、2 回目の戻り値と長さは確保したバッファの容量を含めて `isUsableSysctlLength(result:length:capacity:)` で確認する。

2 回目の成功後に `valueLen > 0`、`valueLen <= valuePtr.count`、`valuePtr[valueLen - 1] == 0` を確認してから `String(cString:)` を呼ぶようにした。失敗時は空文字を返す。確保した `sysctlNamePtr` と `valuePtr` は `defer` で全経路で解放する。sysctl name に埋め込み NUL がある場合も受け付けない。

### 2. テストとログ

`SoraTests/DeviceInfoTests.swift` に、存在しない sysctl name、埋め込み NUL、NUL 終端されない値を返す `hw.cputype` の失敗経路のテストを追加した。`isUsableSysctlLength` の戻り値、長さ、容量の境界値テストも追加した。実 `sysctlbyname` のみを使い、モックやスタブは使用していない。

失敗時は原因を追えるよう `Logger.warn(type: .sora, message:)` で警告ログを出力する。対象は埋め込み NUL を含む name、1 回目の `sysctlbyname` の失敗、2 回目の失敗、末尾が NUL でない場合の 4 経路である。失敗時に警告ログが出力されることは `LoggerCapture` を使ったテストで確認する。`CHANGES.md` の `## develop` に `[FIX]` エントリを追加した。

### 3. 検証

- Xcode 27.0 / `iphoneos27.0` で `XCODE_SDK=iphoneos27.0 make build` が成功し、`StrictMemorySafety` / `UnnecessaryUnsafe` の診断は 0 件だった。
- `xcodebuild build-for-testing -scheme Sora-Package` が成功し、シミュレータで `DeviceInfoTests` 18 件、`SoraTests` 全体 731 件 (skip 43) が失敗 0 件で成功した。
- `make fmt-lint` が成功し、SwiftLint `--strict` は 73 ファイルで違反 0 件だった。
- 公開 API は変更していない。
- ローカルの入れ子 sandbox では Swift の `_SwiftifyImport` マクロを読み込めないため、device build と実 `sysctlbyname` を含むテストビルドは danger-full-access で実行した。
