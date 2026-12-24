# Windows 版（WinUI 3）の構成案

> 2026-12-24 にアプリの名前を imanage から Imagefold に改めた。この計画やそれより前の調査結果にある imanage は、同じアプリのこと。

作成: 2026-12-24 / 状態: 段階 1・3・4 を実装済み（ドロップと、チップのドラッグの確認が残る）。段階 2・5 はまだ。基準は Mac 版 0.2.0（`d595cdc`）。

## 1. 決まっていること

- WinUI 3 で作り、Microsoft Store で配信する
- 方式は BridgeLite の Windows 版と同じ。.NET と Windows App SDK のランタイムを同梱し、利用者に別途インストールさせない


## 2. 全体の構成

```
winui/
├── Imanage.Core/         # 処理だけ（net10.0、画面に依存しない）。app/Imanage/Core と Models の移植
├── Imanage/              # 画面（WinUI 3、MSIX）
└── Imanage.Core.Tests/   # Mac 版 ImanageTests の移植
formal/
├── Imanage/Windows.lean  # 追加: Windows のパス名のモデルと証明
└── difftest/windows/     # 追加: C# のコードを Lean の期待値と比べるドライバと実行スクリプト
```

- **ブランチは分けず `main` に置く。** Lean のモデルを Mac 版と共用するため、離れると食い違う
- **処理は C# で書く。** 移植元は Swift なので、Rust などのネイティブ DLL を挟む理由がない
- 以前の Python 版（`src/`）は移植元にしない

| 項目 | 案 | BridgeLite との違い |
|---|---|---|
| .NET | 10（自己完結） | 同じ |
| Windows App SDK | 2.7.2（自己完結） | BridgeLite は 1.8。1.8 のサポートは 2026-09-24 に終了 [1] |
| パッケージ | 単一プロジェクト MSIX、`runFullTrust`、x64、署名は Store | 同じ |
| 文字列 | `.resw`（ja-JP / en-US） | 同じ |
| EXIF の読み取り | MetadataExtractor 2.10.0（Apache-2.0）[2] | BridgeLite は Rust の自作 |

ランタイムを同梱するので、.NET や Windows App SDK の修正は、アプリを更新しないと利用者に届かない。

## 3. 機能の対応

| Mac 版の機能 | Windows 版 | 注意 |
|---|---|---|
| フォルダ・写真のドロップ、解析、ツリーのプレビュー | 移植 | 2 万件で固まらないよう、見える行だけ作る |
| 階層の編集、プリセット、説明カード | 移植 | チップの並べ替えはキーボードでもできるようにする |
| 出力先（元と同じ場所 / 固定 / お気に入り 3 件 / 既定） | 移植 | |
| 移動とコピー、途中で止める、空き容量の確認 | 移植 | NTFS のコピーは中身を共有しないので、必ず容量を数える |
| 取り消し（Ctrl+Z）、履歴 30 件 | 移植 | 履歴の形式は同じ。保存先はアプリのデータ領域で、アンインストールすると消える |
| 空フォルダの掃除 | 移植 | `.DS_Store` の代わりに `desktop.ini`・`Thumbs.db` を無視。隠し・システム属性とリンクのフォルダには入らない |
| 外れたディスクの検出 | 作り直し | `/Volumes` の代わりにボリュームのシリアル番号で見分ける |
| 日英の切り替え、XMP の振り分け先、バージョン情報 | 移植 | Windows の作法に合わせ、設定とバージョン情報を 1 つの画面にまとめる。XMP の行き先は、プレビュー中に変えても反映する |
| ファイルとフォルダを 1 つの画面で選ぶ | ボタンを 2 つに分ける | Windows の選択画面は、ファイル用とフォルダ用に分かれている |
| アクセス許可（`SecurityScope`、`FolderGrantPolicy`） | **不要** | `runFullTrust` のアプリに App Sandbox の制限は無い |
| フォルダ監視 | 入れない | Mac 版でも無効 |
| `imanage` コマンド | 初版には入れない | Core を分けてあるので後から足せる |

## 4. 形式検証（Lean 4）

**Mac 版の証明を共用し、Windows で前提が変わる所だけ足す。** 別のモデルは作らない。

### そのまま使えるもの

ファイルの移動・取り消し・コピー・複数の出力先・画面の状態・履歴・EXIF の組（`Execute`・`Undo`・`Copy`・`MultiRoot`・`AppFlow`・`Chips`・`ScanOrder`）は、OS に依存しないモデルで証明している。
大文字小文字の同一視（`Fold`）は、任意の正規化関数 `f` について証明してあるので、NTFS の規則も `f` の 1 つとして扱える。
ただし NTFS は Unicode の正規化の違い（NFC / NFD）を区別するので、`PreviewFolding` の移植では大文字小文字だけを同一視する。

証明の対象はモデルであり、C# のコードではない。C# が同じ動きをすることは、差分テストで確かめる。

### そのままでは足りないもの: パス名

`PathSafety` の「振り分け先は出力先の外へ出ない」は、危ない値が空・`.`・`..`・`/` だけという前提で成り立つ。
Windows ではこの前提が崩れる。Mac 版と同じ無害化を通った値を、Windows 11・NTFS・.NET で試した結果（2026-12-24）:

| EXIF の値 | 行き先 |
|---|---|
| `..\Evil` | 出力先の 1 つ上の `Evil` |
| `\Windows`、`C:\Users` | `C:\Windows`、`C:\Users` |
| `A:B` | A ドライブ |
| `NUL` | 装置 `\\.\NUL` |
| `SONY.` | `SONY` と同じフォルダ（プレビューと食い違う） |
| `A*B`、`A?B`、`A\|B`、`A"B` | フォルダを作れず失敗 |

対策: 値を 1 つのフォルダ名として安全な形にする。

1. `< > : " / \ | ? *` と制御文字を `-` に置き換える
2. 末尾の `.` と空白を取り除く
3. `CON`・`PRN`・`AUX`・`NUL`・`COM1` などの予約名は、最初の `.` の前に `_` を入れる（`NUL` → `NUL_`、`NUL.txt` → `NUL_.txt`）[3]
4. 空になったら `Unknown`

`Windows.lean` で証明したこと: どんな EXIF の値でも行き先は出力先の中（`winDestDir_under`）、無害化した名前を Windows が別の名前に変えない（`winDestDir_sanitize`。プレビューと一致する）、2 回通しても変わらない（`winSanitize_idempotent`）。Mac 版の無害化では足りないことの反例も残した。

### 差分テスト

`diffgen` の 4,302 件、大文字小文字の 10,738 件、フォルダ名の無害化 2,665 件を C# の Core で実行し、モデルの期待値と比べる（`formal/difftest/windows/run.ps1`）。
2026-12-24 の結果は、3 種類とも不一致 0 件。
ゴミ箱への移動は作業フォルダ内への移動に差し替え、本物のゴミ箱は使わない。

## 5. 写真を守るための Windows 固有の対応

- **作成日時:** 移動の後に毎回、元の値を書き戻して確かめる。NTFS は、直前に空いた名前へ別のファイルを置くと、前のファイルの作成日時を引き継がせる。上と同じ環境で、同じドライブ内の移動でも作成日時が変わることを確認した。コピーでも作成日時は変わる
- **上書きしない:** 移動先があれば失敗する API（.NET の `File.Move`、上書きなし）だけを使う
- **別のドライブへの移動:** Mac 版と同じく、仮の名前で書き切ってから正式な名前に変える
- **ゴミ箱の無い場所（NAS・SD カードなど）:** Windows の標準の削除は、確認なしで完全に消すことがある。ゴミ箱に入らないと分かったら消さずに残し、件数を知らせる
- **ドライブ文字の使い回し:** 別の USB メモリが同じ `E:` になることがある。履歴にディスクの番号も残し、違うディスクなら取り消しを始めない
- **完全削除の禁止:** `File.Delete`・`Directory.Delete` を禁止し、テストで検出する

## 6. Mac 版と結果を揃える確認

Mac は ImageIO、Windows は MetadataExtractor で EXIF を読むため、メーカー名やレンズ名が食い違うと、同じ写真が別のフォルダに入る。
撮影日時の無い写真の日付は、わざと変えている（Mac は作成日時、Windows は作成日時と更新日時の早い方。Windows のコピーは作成日時を現在にするため）。
同じ写真で Mac の `imanage -n --json` の結果を保存し、Windows の結果と比べる。写真は自作素材を使い、手持ちの実写真で比べるときは結果も含めてリポジトリに入れない。

## 7. 進める順番

| 段階 | 内容 | 終わりの条件 |
|---|---|---|
| 1 | Core の移植とテスト。`Windows.lean` と差分テスト | Lean の検査が通り、差分テストの不一致が 0 件 |
| 2 | Mac 版との結果の比較 | 違いが 0 件、または理由を説明できる |
| 3 | 画面（ドロップ → プレビュー → 実行 → 取り消し） | 自作素材で一連の操作が通る。2 万件で固まらない |
| 4 | 階層のプリセット、出力先、設定、日英 | Mac 版の機能表と一致 |
| 5 | MSIX、Store の掲載情報、提出 | WACK に合格 |

画面より先に段階 1 を終える。写真を失う危険は、すべて Core にあるため。

## 8. Store の準備（手作業が要るもの）

提出の手順、掲載文、`runFullTrust` の理由は [`winui/store`](../winui/store/README.md) にある。

- アプリ名は `Imagefold`。`imanage` は Partner Center で使えず、米国に iManage LLC の登録商標（第 9 類）もあるので改めた。2026-12-24 に予約し、払い出された ID をマニフェストに入れた
- サイトは `imagefold.itotsum.com` に移し、`imanage.itotsum.com` からは転送する。設定画面のプライバシーポリシーは新しい方を指すので、提出の前に公開しておく
- 価格は無料
- WACK（2026-12-24、パッケージ 1.2.0.0）: 全体は WARNING で、必須項目の失敗はない
  - 警告: DPIAwarenessValidation。マニフェストには PerMonitorV2 を書いてある
  - 任意項目の失敗 3 件: WinUI の winmd の GUID の重複、別のプログラムを起動する API（エクスプローラーで表示など）、「プラットフォームに適したファイル」（原因は未確定）
- Partner Center では「データを OneDrive に自動バックアップ」を外す。プライバシーポリシーに、データは PC の中にだけ保存すると書いているため
- Store で配信が始まったら、サイトに Windows 版の説明とダウンロードのリンクを足す
- 同梱するライブラリのライセンスは、設定画面の「ライセンス」から開ける（`ThirdPartyNotices.txt`）。同梱するものを増やしたら書き足す
- プライバシーポリシー（`site/privacy.md`）は Windows も含む文に直した。提出の前に、サイトを公開し直す
- リリースのタグは `win/vX.Y.Z`（Mac 版は `mas/vX.Y.Z`）
- 番号は Mac 版に合わせる（いまは 0.2.0）。Store は、パッケージの番号の先頭が 0 だと受け付けない[^version]ので、パッケージの番号だけ先頭に 1 を足す（1.2.0.0）。画面には Mac 版と同じ番号を出す

[^version]: [App package requirements](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements) の「Version numbering」

## 9. まだ確かめていないこと

- エクスプローラーからのドロップ。画面の確認に使った Windows Sandbox は UAC が無効で、アプリが管理者権限で動く。WinUI 3 は管理者権限だとドロップを受け取れないという報告があり（microsoft-ui-xaml #7690）、普段の権限で確かめる必要がある
- 階層のチップのドラッグ（並べ替え・追加・外す）。上と同じ理由で、普段の権限で確かめる必要がある。管理者として動いているときはドラッグを切ってあり、Ctrl+左右・Delete・右クリックのメニューは確認済み
- コピーの取り消しは 1 枚ずつゴミ箱へ送るので遅い（Sandbox で 842 枚に約 30 秒）。まとめて送ると 1 枚あたり約 1/4 になるが、送る直前に内容を確かめる順序が崩れるため、いまは進み具合の表示だけにしている
- `mos` と `crw` の一部は、メーカー名や撮影日時を読めず `Unknown` に入る（`mos` は値が EXIF ではなく XMP にある）。Mac 版での結果は未確認。`x3f`・`srf` などは試していない
- exFAT・SD カード・本物の NAS での動き。別ボリュームへの移動と、ゴミ箱の無い場所で消さないことは、`\\localhost\C$` で確かめた

## 出典

1. [Windows App SDK のリリースチャネル](https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/release-channels)、[自己完結での配置](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/self-contained-deploy/deploy-self-contained-apps)
2. [MetadataExtractor（NuGet）](https://www.nuget.org/packages/MetadataExtractor)、[対応形式](https://github.com/drewnoakes/metadata-extractor-dotnet)
3. [Windows のファイル名の規則](https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file)
