# SwiftPM の Sora を Objective-C から import する経路を調査する

- Priority: Low
- Created: 2026-12-12
- Completed:
- Branch: feature/investigate-objc-import-path
- Polished: {YYYY-MM-DD}

## 目的

Objective-C から Sora iOS SDK を利用するには、SwiftPM の Swift ライブラリターゲットを Objective-C のコンパイル単位から import できることと、そのためのヘッダー (生成ヘッダーまたは framework / XCFramework のヘッダー) を配布できることが必要である。本 issue は、`0062` の実装前に、Xcode 26.6 / iphoneos26.5 で取り込み経路を検証し、`0062` の配布形態と `SoraObjC` の構成を確定する。

## 現状

- `Package.swift` は `Sora` を Swift の `.target` として定義し、`WebRTC` を `.binaryTarget` として定義している。`Sora` target には `publicHeadersPath` がなく、`Sora/Sora.h` は公開ヘッダーとして宣言されていない。
- `Sora/Sora.h` は `#import <UIKit/UIKit.h>` と `SoraVersionNumber` / `SoraVersionString` の宣言だけを持つ ObjC umbrella header だが、現在の `Package.swift` の `Sora` target では公開ヘッダーとして扱われていない。
- SDK の配布は SwiftPM のみで、CocoaPods は 2025.2.0 で廃止済みである (`CHANGES.md` の `## 2025.2.0`)。
- `README.md` のシステム条件は Xcode 26.6 以降、iOS 14 以降、Swift 6 言語モードである。
- `TestConsumers/Swift6Consumer` は Swift の consumer であり、Objective-C の consumer は存在しない。
- `0062` は `SoraObjC` ラッパーを追加する方針だが、Objective-C から `SoraObjC` を import する経路と、`Sora` / `SoraObjC` のヘッダーをどう配布するかが未確定である。

## 調査項目

- SwiftPM の Swift ライブラリターゲットが `-Swift.h` (生成ヘッダー) を生成するか、生成される場合の出力先と `Package.swift` からの参照方法を確認する。
- Objective-C の consumer target を SwiftPM のターゲットとして追加し、`Sora` または `SoraObjC` を import して compile できるかを確認する。SwiftPM のターゲット構成で不可能な場合は、Xcode の framework target または XCFramework で確認する。
- `Sora/Sora.h` を公開ヘッダーとして使う場合の `module.modulemap` と `publicHeadersPath` の構成を確認する。
- `WebRTC` の `.binaryTarget` と `Sora` / `SoraObjC` のヘッダーを同時に import したときに、シンボルの衝突や module 名の衝突が起きないかを確認する。
- `TestConsumers` に Objective-C の consumer を追加する場合の最小構成 (SwiftPM か Xcode project か) と、CI で検証できるかを確認する。
- framework / XCFramework を配布する場合のバイナリサイズ、ビルド時間、SwiftPM の `.binaryTarget` との共存方法を確認する。

## 検証方法

- Xcode 26.6 / iphoneos26.5 の実環境で、最小の SwiftPM package と Objective-C consumer を作り、Swift の `import Sora` / Objective-C の `#import <Sora/Sora-Swift.h>` / `@import Sora;` の各経路を試す。PoC はリポジトリ外の一時ディレクトリに作り、リポジトリには残さない。
- `Sora` package のコピーをリポジトリ外の一時ディレクトリに置き、そこに `SoraObjC` の最小の `@objc` クラスを追加し、Objective-C の `.m` ファイルからそのクラスを呼ぶ compile を通す。
- `swift build` と `xcodebuild` の両方で、生成されるヘッダーの有無と出力先を `find` / `ls` で確認する。
- 失敗した経路は、エラーメッセージと実行コマンドを記録する。
- モックやスタブは使用しない。実際の SwiftPM / Xcode のビルドで確認する。

## 完了条件

- Xcode 26.6 / iphoneos26.5 で、Objective-C から `Sora` または `SoraObjC` を import して compile できる経路が 1 つ以上確定していること。
- その経路を `0062` の `SoraObjC` と `TestConsumers` にどう適用するかが、ファイルパスと `Package.swift` の設定まで含めて記述されていること。
- SwiftPM のままでは不可能な場合、framework / XCFramework のどちらを選ぶかと、その理由、バイナリサイズ・ビルド時間・CI への影響が記録されていること。
- 検証に使ったコマンド、Xcode / SDK のバージョン、生成物のパス、失敗した経路のエラーが issue に記録されていること。
- 調査結果をもとに `0062` の「確認事項」と「前提となる issue」を更新できる状態になっていること。

## 根拠

`0062` の完了条件は「0206 で確定した経路で `SoraObjC` を Objective-C から import し、上記の主要フローを実行できる」ことだが、現行の `Package.swift` は `Sora` を Swift の `.target` として定義し、`publicHeadersPath` を持たない。`Sora/Sora.h` は存在するが公開ヘッダーとして宣言されていない。SwiftPM の Swift ライブラリターゲットの生成ヘッダーに依存できるかは Xcode / SwiftPM のバージョンに依存するため、実装前に実環境で確認する必要がある。
