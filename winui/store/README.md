# Microsoft Store への提出

`ja-JP` と `en-US` に、掲載ページへ貼る文を置く（`description` は説明、`short-description` は短い説明、`features` は機能を 1 行に 1 つ、`keywords` は検索語を 1 行に 1 つ）。文は Mac 版の `fastlane/metadata` が元。

## 手順

1. <https://storedeveloper.microsoft.com> から個人の開発者として登録する（本人確認に身分証と顔写真が要る）[^new]
2. Partner Center で名前を予約する。`Imagefold` を 2026-12-24 に予約した（[9N9NPGXFV29C](https://apps.microsoft.com/detail/9N9NPGXFV29C)）。3 か月以内に提出しないと取り消される[^name]
3. 製品 ID の画面にある `Package/Identity/Name`・`Package/Identity/Publisher`・`PublisherDisplayName` を、`winui/Imanage/Package.appxmanifest` に写す（済み）
4. 番号を Mac 版に揃える（`Imanage.csproj`）。Store は 0 で始まる番号を受け付けないので[^version]、`Package.appxmanifest` には先頭に 1 を足した番号を書く（0.2.0 → 1.2.0.0）
5. `pwsh winui/tools/store-package.ps1` で `.msixupload` を作る。署名は Store がする
6. 作った `.msix` を Windows App Certification Kit で調べる（管理者として実行する）
7. 提出の画面を埋めて「Submit for certification」。審査は 3 営業日まで[^cert]

## 提出の画面に書くこと

| 項目 | 内容 |
|---|---|
| カテゴリ | 写真とビデオ |
| プライバシーポリシー | <https://imagefold.itotsum.com/privacy>（英語は `/en/privacy`）。先に、直した文を公開しておく |
| サポート | <https://github.com/hoge128/imagefold> |
| `runFullTrust` の理由（英語で書く） | Imagefold is a packaged WinUI 3 desktop app. It needs full trust to move and copy the photos that the user chose, on any drive, to preserve their file times, and to send files to the Recycle Bin. It does not run elevated and makes no network connections. |
| スクリーンショット | 1366×768 以上の PNG。1 枚は必須で、4 枚以上を勧められている[^shots] |

[^new]: [What's new for individual developers](https://learn.microsoft.com/en-us/windows/apps/publish/whats-new-individual-developer)
[^name]: [Reserve your app's name](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/reserve-your-apps-name)
[^version]: [App package requirements](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements)
[^cert]: [The app certification process](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-certification-process)
[^shots]: [Screenshots and images](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/screenshots-and-images)
