# Imagefold（imanage の Windows 版、WinUI 3）

`imanage` は Microsoft Store で使えなかったので、Windows 版は `Imagefold` として出す。フォルダとコードの中の名前は `Imanage` のまま。

開発中。Mac 版の機能は、フォルダ監視と `imanage` コマンドを除いて揃っている。Store への提出はまだ。全体の計画は [`docs/windows-plan.md`](../docs/windows-plan.md)。

| 場所 | 内容 |
|---|---|
| `Imanage` | 画面。`Model` は WinUI に依存せず、`Imanage.Core.Tests` から直接テストする |
| `Imanage.Core` | 画面を持たない処理 |
| `tools/make-icons.ps1` | `site/public/icon-512.png` からアイコンを作り直す |
| `tools/store-package.ps1` | Microsoft Store へ出す `.msixupload` を作る |
| `store` | 提出の手順と、日英の掲載文 |

```powershell
winapp run winui/Imanage/Imanage.csproj -p Platform=x64      # ビルドして起動（開発者モードが要る。--on sandbox で Windows Sandbox の中）
dotnet test winui/Imanage.Core.Tests                          # 単体テスト
$env:IMANAGE_REAL_SYSTEM = 1; dotnet test winui/Imanage.Core.Tests   # 本物のゴミ箱と \\localhost\C$ も使う
pwsh formal/difftest/windows/run.ps1 <作業フォルダ>           # Lean のモデルとの差分テスト
```

`Imanage.Core` は `app/Imanage/Core`（Swift）の移植。Windows で前提が違うため、次の所は作り直している。

| 所 | 違い |
|---|---|
| `FolderName` | `\`・`:`・予約名・末尾の `.` も安全な形にする（証明は `formal/Imanage/Windows.lean`） |
| `SafeFile` | 同じドライブの中の移動でも作成日時を戻す。書き込み禁止で元を消せないときは、移動できたことにしない |
| `RecycleBin` | ゴミ箱に入らない場所では、消さずに例外にする |
| `ConnectedVolumes` | ドライブ文字は使い回されるので、履歴にディスクの番号も残し、別のディスクへ取り消さない |
| `EmptyFolders` | 読み取り専用・システム属性のフォルダ（「ピクチャ」など）とリンクは残す |
| `ExifReader` | 撮影日時が無いときは、作成日時と更新日時の早い方を使う（Windows のコピーは作成日時を現在にするため） |
| `CopySpace` | 同じドライブの中のコピーでも容量を数える |
