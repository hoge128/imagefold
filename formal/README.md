# imanage 形式検証（Lean 4）

ファイル移動まわり（振り分け実行・undo・出力先パス・CLI の孤立 RAW 削除）を
Lean 4 でモデル化し、安全性を証明するか反例を示したもの。Mathlib は使っていない。

- 表の ❌ は、見つけたときの動作に対する反例。直した後の動作は「修正版」の行と、
  下の「修正箇所と影響範囲」にある
- ここで「CLI」と書いているのは、以前の Python 版（`src/imanage/`）のこと。
  今の `imanage` コマンド（`app/ImanageCLI/`）はアプリと同じ処理（`app/Imanage/Core/`）を使うので、
  「アプリ」の行が当てはまる。`-d`・`-ooo`・`--xmp` などは今のコマンドには無い

```bash
cd formal
lake build                              # すべての定理と反例を検査
lake env lean Imanage/Axioms.lean       # 依存する公理の確認（sorry が無いこと）
lake env lean Imanage/SearchRun.lean    # 有界モデル検査（約 1 分）
```

## 結果一覧

| 対象 | 性質 | 結果 | ファイル |
|---|---|---|---|
| 振り分け実行 `FileOrganizer.execute` | 写真の欠損・複製がない | ✅ 証明（`execute_photos`） | Execute.lean |
| 同上 | ゴミ箱に何も送らない | ✅ 証明（`execute_trash`） | Execute.lean |
| 同上 | 上書きが起きない（1 パス 1 ファイル） | ✅ 証明（`execute_WF`） | Execute.lean |
| 実行 → undo（途中で何も変更なし） | 元の配置に戻る | ✅ 反例なし（計画 3 手までの総当たり） | Search.lean |
| undo `Journal.executeUndo` / `journal.py` | 写真が消滅しない（ゴミ箱込み） | ✅ 証明（`undo_conserves`） | Undo.lean |
| 同上 | 写真をゴミ箱へ送らない | ❌ 反例 A・B・C | Undo.lean |
| 修正版 undo（空のときだけ mkdir を取り消す） | 写真をゴミ箱へ送らない | ✅ 証明（`undoFixed_never_trashes`） | Undo.lean |
| 出力先パス `PathCalculator.buildPlan` | 出力先ルートの外へ出ない | ❌ 反例（EXIF 値 `..`） | PathSafety.lean |
| 修正版（`.` `..` 空を置換） | 同上 | ✅ 証明（`destDirOf_sanitize_under`） | PathSafety.lean |
| CLI `imanage -d` | 現像済み画像がある RAW を消さない | ❌ 反例（HEIC、ProRAW、darktable サイドカー、`.Jpg`） | OrphanRaw.lean |
| 修正版（直下の HEIC・`.Jpg` も現像済みとみなし、`X.ARW.xmp` を X の組とみなす） | 同上 | ✅ 証明（`jremoveFixed_respects`） | OrphanRaw.lean |
| チップ振り分け `PathCalculator.scanFiles` | RAW/XMP は同じフォルダのペアの EXIF を使う | ❌ 反例（別フォルダの同名 JPG の EXIF を使う。実コードでも再現） | Chips.lean |
| 修正版（キャッシュのキーを フォルダ＋stem に） | 同上 | ✅ 証明（`scanFixed_local`） | Chips.lean |
| 実装した修正版（キーを グループ＋stem に。jpg/・raw/・retouch/ は親フォルダ） | 同じグループの EXIF だけを使う | ✅ 証明（`scanGrouped_local`、グループの決め方によらない） | Chips.lean |
| 計画（プレビュー）と実行結果 | 一致する | ❌ 反例（同名衝突・重複ドロップ。欠損はなし） | Chips.lean |
| 空フォルダ掃除 `cleanupEmptyDirs` | `.DS_Store` 以外のファイルを消さない | ✅ 証明（`cleanup_keeps_photos`） | Cleanup.lean |
| 同上 | パッケージ・隠しフォルダの中に手を付けない | ❌ 反例（写真ライブラリ。実機では `.git` が壊れる） | Cleanup.lean |
| 修正版（パッケージ・隠しフォルダの配下を対象外に） | 同上 | ✅ 証明（`cleanupFixed_respects_packages`） | Cleanup.lean |
| undo の記録（アプリ・CLI 共通の流れ） | undo は最新の未取り消し操作だけを取り消す | ❌ 反例（途中終了・Ctrl-C・保存失敗。CLI で再現） | JournalFlow.lean |
| 修正版（実行前にジャーナルを書く） | 同上 | ✅ 証明（`fixed_spec`、任意の操作列） | JournalFlow.lean |
| CLI `-ooo` | 整理済みのものを再度整理しても変わらない | ❌ 反例（毎回 1 段ずつ入れ子。実機で確認） | CliNesting.lean |
| 修正版（末尾がチップ値と同じなら、その上を基準にする） | 同上 | ✅ 証明（`fixed_idempotent`） | CliNesting.lean |
| CLI `btime_safe_move` | 割り込みが無ければ欠損なし | ✅ 証明 | Race.lean |
| 同上 | 確認と移動の間の割り込みに耐える | ❌ 反例（上書きで消失、ゴミ箱にも残らない） | Race.lean |
| 大文字小文字・Unicode 正規化を同一視する FS | 上の実行・undo の定理がそのまま成り立つ | ✅ 証明（`execute_sim`・`undo_sim` から移植、`fold_*`） | Fold.lean |
| アプリの画面状態 `OrganizeStore` | 「完了」画面の入力はすべて振り分け済み・プレビューは入力と一致 | ❌ 反例（スキャン中に実行できる） | AppFlow.lean |
| 修正版（スキャン中の Task が 0 件のときだけ実行、処理後に作り直す） | 同上 | ✅ 証明（`appFix_spec`、任意の操作列） | AppFlow.lean |
| ジャーナルを共有する別の実行者（CLI・フォルダ監視） | undo は最新の未取り消し操作だけ | ❌ 反例（古い操作を取り消す・同じ操作を 2 回取り消す） | AppFlow.lean, Watcher.lean |
| 修正版（操作ごとの履歴を実行前に書く） | 同上 | ✅ 証明（`hist_spec`、任意の操作列） | AppFlow.lean |
| スキャン `scanFiles` | 結果が読み込み順によらない | ❌ 反例（ペアが分かれる。実コードで再現） | ScanOrder.lean |
| 修正版（キャッシュのキーを フォルダ＋stem に） | 同上 | ✅ 有界検証（1,957 通りの並べ方） | ScanOrder.lean |
| 実装した修正版（グループ＋stem） | 同上 | ✅ 有界検証（`grouped_order_free`、CLI で整理済みのフォルダを含む） | ScanOrder.lean |
| プレビューのツリー `buildDestination` | 実際の移動先と一致 | ✅ 証明（値に `.` `..` がなければ。`preview_eq_actual`） | PreviewTree.lean |
| 同上 | 同上（無条件） | ❌ 反例（`..`・`.`、`SONY` と `Sony` が APFS で同じフォルダ） | PreviewTree.lean |
| CLI の移動の列（2 段階の振り分けを含む） | 写真が消えない | ✅ 証明（`pyMoves_photos`） | CliMove.lean |
| CLI `imagev` | 写真は「移動先フォルダ/ファイル名」へ | ❌ 反例（`retouch/` がないと `retouch` というファイルに改名。実コードで再現、undo でも戻らない） | CliMove.lean |
| 修正版（移動先は既存フォルダに限る） | 同上 | ✅ 証明（`pyMoveStrict_dest`） | CliMove.lean |
| フォルダ監視と手動の振り分けの交互実行 | 写真が消えない | ✅ 証明（`interleave_photos`、何本でも任意の順） | Watcher.lean |
| 出力先が複数ある振り分け（「ドロップ元と同じ場所」に 2 つ以上の入力） | 写真が消えない・上書きしない・取り消せる | ✅ 証明（`executeMulti_photos`・`executeMulti_WF`・`undo_executeMulti_conserves`） | MultiRoot.lean |
| 同上 | 移動先は、その入力自身の出力先の中 | ✅ 証明（`planMulti_under_own_root`） | MultiRoot.lean |
| 同上（`A` と `A/sub` のように重なる入力） | 同じファイルは 1 回しか動かさない | ✅ 証明（`dedup_sources_nodup`） | MultiRoot.lean |
| コピーでの振り分け | 元からあるファイルは変わらず、増えるのは複製だけ・上書きしない | ✅ 証明（`executeCopy_keeps_originals`・`executeCopy_WF`） | Copy.lean |
| コピーの取り消し | どの写真もディスク上から無くならない（コピーの後に元を消していても） | ✅ 証明（`undoCopy_keeps_photos`） | Copy.lean |
| 元の写真を確かめずにコピーを捨てる取り消し | 同上 | ❌ 反例（最後の 1 枚がゴミ箱へ。`counterexample_undo_unchecked`。この方式は採用していない） | Copy.lean |
| Windows 版: Mac 版の無害化のままの行き先 | 出力先ルートの外へ出ない・プレビューと一致 | ❌ 反例（`..\Evil`・`C:\Users`・`nul.txt`・`SONY.`・`...`） | Windows.lean |
| Windows 版 `FolderName.Sanitize` | 同上 | ✅ 証明（`winDestDir_under`・`winDestDir_sanitize`） | Windows.lean |
| 同上 | 2 回通しても変わらない | ✅ 証明（`winSanitize_idempotent`） | Windows.lean |

Windows 版（`winui/Imanage.Core`）は、移動・取り消し・大文字小文字（Fold.lean）などの証明を共用し、パス名だけを足している。

## 実コードでの検証

### 差分テスト（Windows 版、`difftest/windows/run.ps1 <作業フォルダ>`）

C# の実コードを、下の Swift と同じケースで実行し、フォルダ名の無害化 2,665 件も比べる
（作ったフォルダの実際の名前と場所も確かめる）。NTFS での結果（2026-12-24）:

| ケース | 件数 | 不一致 |
|---|---|---|
| 振り分け → 外部の変更 → 取り消し | 4,302 | 0 |
| 大文字小文字だけが違う名前を含むもの | 10,738 | 0 |
| フォルダ名の無害化 | 2,665 | 0 |

### 差分テスト（`difftest/run.sh <作業ディレクトリ> <Python>`）

`lake exe diffgen` が生成した 4,302 ケース（初期状態 42 通り × 計画 0〜1 手のすべて、
外部の変更を含む 2〜3 手の計画 3,000 件）を、使い捨てのディスクイメージ上で実行し、モデルの期待値と比べる。
期待値の undo は修正版 `undoFixed`（修正 1 の後。それ以前は現行の動きを写した `undo`）。
修正 1 で期待値が変わるケースはアプリ側 270 件・CLI 側 41 件あり、どちらも修正後の実装と一致する。

| 実装 | 比較件数 | 不一致 |
|---|---|---|
| アプリ `FileOrganizer.execute` + `Journal.executeUndo` | 4,302 | 0 |
| CLI `journal.execute_undo`（移動元と移動先のファイル名が同じケース） | 1,077 | 0 |

CLI の undo は、ファイル名が違う移動（CLI 自身は作らない）では元のファイル名に戻らない
（`btime_safe_move(dest, src_dir)` が移動先のファイル名を使う）。修正 9 の後はこの記録を戻さずスキップする。

### メタデータ保全（`metacheck/run.sh <作業ディレクトリ> <Python> [pair] -- <imanage の引数>`）

自作素材（exiftool で EXIF・GPS・IPTC・XMP・サムネイル・ICC を付与した JPG、HEIC、偽 RAW、
Lightroom 形式サイドカー）にコマンドを実行し、前後を比べた結果:

| コマンド | JPG 本体 | サイドカー | RAW・HEIC・画素 |
|---|---|---|---|
| `--xmp` `-s` `-m`（`-d` `-R` も同じ処理を通る） | GPS をすべて消失、SubSecTimeOriginal 消失 | GPS・exif:DateTimeOriginal・tiff:Orientation 消失 | 不変 |
| `-RRR` | GPS を丸め、SubSecTimeOriginal 消失。全件「復元エラー」と誤表示 | 不変 | 不変 |

サイドカー書き込み中のディスク容量不足（障害注入）では、サイドカーが 0 バイトになる。

### btime（`metacheck/bt.swift`、ナノ秒で比較）

| 操作 | 結果 |
|---|---|
| アプリ `BTimeUtils.safeMove`（同一ボリューム・別ボリューム・戻し） | 保たれる |
| CLI `btime_safe_move`（同一・別ボリューム）、XMP 書き込み、`-RRR` | 73 ns ずれる（float で扱い、書き戻しで切り捨て）。修正 9 の後は同一ボリュームの移動と既定コマンド・`-o` で不変を確認 |

### EXIF 整形の強制終了（アプリ）

`ExifReader.read` は EXIF の数値を `Int(v)` で整数にする。露出時間が 0 の写真では
`1/0` が無限大になり、`Int(無限大)` でアプリが強制終了する（SIGTRAP。実測）。
シャッター速度のチップを使っていなくても、ドロップしてスキャンした時点で落ちる。
移動前なので写真は失われない。焦点距離・F 値・ISO も、値が無限大や NaN なら同じく落ちる（コード確認のみ）。
CLI は例外を捕まえるので落ちない。

### 大文字小文字を区別しない APFS での差分テスト

`diffgen fold` は、大文字小文字だけが違う名前（`a`/`A`、`x`/`X`）を含むケース 10,738 件を生成し、
Fold モデル（小文字化で同一視）で期待値を計算する。既定の APFS のディスクイメージで実行し、
パスを小文字に揃えて比べた（`cmp.py --fold`）。

| 実装 | 比較件数 | 不一致 |
|---|---|---|
| アプリ | 10,738 | 0 |
| CLI の undo（ファイル名が同じケース） | 1,868 | 0 |
| CLI の undo（ファイル名が同じか、大文字小文字だけ違うケース。上の 1,868 件を含む） | 4,284 | 0 |

### アプリと CLI のジャーナルは別のファイル

配布しているアプリはサンドボックス内で動くため、ジャーナルはコンテナ内
（`~/Library/Containers/com.itotsum.imanage/Data/.local/state/imanage/`）に置かれ、CLI の
`~/.local/state/imanage/` とは共有されない（実機で確認）。undo ボタンの説明
「CLI の imanage --undo と互換」は事実と異なる。

## 修正箇所と影響範囲

修正の単位ごとに、直る問題・変更するファイル・連動して変わること・確かめ方をまとめる。
「確かめ方」の定理は、修正後のコードに合わせてモデルを更新し、`lake build` で再検査する。

| # | 修正 | 直る問題 | 変更するファイル | 連動して変わること・注意 | 確かめ方 |
|---|---|---|---|---|---|
| 1 | **（2026-12-15 実装済み）** undo の mkdir 取り消しを「空（`.DS_Store` のみを含む）のときだけ」にする | undo が写真入りのフォルダをゴミ箱へ送る（反例 A・B・C、監視・CLI との交錯時も同じ仕組み） | `app/Imanage/Core/Journal.swift`、`src/imanage/journal.py` | 外部の変更があった undo ではフォルダが残る（成功件数の表示が変わる）。差分テストの期待値が変わる（ゴミ箱へ送る 270 件 → 0 件）。2 の前提 | `undoFixed_never_trashes`、difftest |
| 2 | **（2026-12-15 実装済み）** ジャーナルを実行前に書き、操作ごとの履歴にする。取り消し済みの印は対応する操作にだけ付ける | 途中終了・Ctrl-C・保存失敗後の undo が別の操作を取り消す、フォルダ監視との上書き | `Journal.swift`、`journal.py`、`OrganizeStore.swift`（execute・undo・canUndo）、`WatcherStore.swift`、`core.py`（main） | ジャーナルの形式が変わる（旧形式の読み込みが必要）。実行途中の記録で undo すると、まだ動かしていない移動は「スキップ」になる。**1 が入っていないと**、途中終了の undo で作りかけのフォルダを中身ごと送る。アプリのスタックは不要になる | `fixed_spec`、`hist_spec`。実装: 履歴は `~/.local/state/imanage/operations.jsonl`（JSON Lines、追記のみ、アプリと CLI で同じ形式）。開始を書けなければ実行しない。移動・フォルダ作成のたびに追記し、書けなくなったらそこで止める（モデルは操作を 1 単位で扱うので、移動した直後・記録する前に落ちた 1 件だけは記録に残らない）。何も記録していない操作は undo で飛ばす。旧形式の `last_operation.json` は最初の実行・undo のときに履歴へ移し、`.migrated` を付けて残す。履歴は新しい 30 操作だけ残す。確認: CLI で「操作 A を完了 → 操作 B を 1 件目の移動の後で Ctrl-C → undo」を実ファイルで行い、修正前は A を取り消し B の写真が jpg/ に残る、修正後は B → A の順に取り消す。履歴を書けないときは 1 件も動かさず終了コード 1。アプリは `JournalFileTests`（8 件）|
| 3 | **（2026-12-15 実装済み）** チップの値から空・`.`・`..` を除く（`Unknown` に置換） | 出力先の外へ出る、プレビューと実際の食い違い | `ExifReader.swift`（normalizeString）、`core.py`（値の整形） | 該当する値の写真だけ行き先が `Unknown` に変わる | `destDirOf_sanitize_under`、`preview_eq_actual_sanitized`、`ImanageTests/ExifSanitizeTests`。CLI の `-o` でメーカー名 `..` の自作 JPG が撮影フォルダの外へ出ることを再現し、修正後は `Unknown/` に入ることを確認 |
| 4 | **（2026-12-15 実装済み）** EXIF キャッシュのキーを「フォルダ＋stem」にする（jpg/・raw/・retouch/ は親フォルダ） | 別フォルダの同名 JPG の EXIF を使う、読み込み順でペアが分かれる | `PathCalculator.swift`（scanFiles） | **CLI で整理済みの `jpg/`・`raw/` に分かれたフォルダ**をドロップすると、RAW が隣の `jpg/` の EXIF を使えなくなる（macOS が未対応の新機種 RAW は `Unknown` 行きになる見込み）。キーのフォルダは「`jpg`・`raw`・`retouch` という名前ならその親」とする必要がある | `scanGrouped_local`、`grouped_order_free`、`ImanageTests/ScanPairingTests`（修正前のコードでは 3 件中 3 件が失敗することを確認） |
| 5 | **（2026-12-15 実装済み）** 実行ボタンをスキャン中（Task が 1 件でも残っている間）は無効にし、処理後に plan を作り直す | スキャン中に実行すると未振り分けの入力が「完了」画面に入る、プレビューの食い違い | `OrganizeStore.swift`（`isScanning` を件数に）、`ActionBarView.swift` | スキャン中は Return キーでも実行できなくなる。取り消しの後もプレビューを作り直す | `appFix_spec`（`stepFix` が修正後の `OrganizeStore` の動き: `activeScans`、`execute` の条件、undo 後の `rebuildPlan`）。画面での確認はしていない（2 回のドロップが重なる状況を手で作りにくい） |
| 6 | **（2026-12-15 実装済み）** 空フォルダ掃除でパッケージ・隠しフォルダの中に入らない | `.git`・写真ライブラリ・`.bundle` の中身を消す | `OrganizeStore.swift`（cleanupEmptyDirs）→ `Core/EmptyDirCleaner.swift` へ移した | 隠しフォルダ内の空フォルダは残る。読めないフォルダは空とみなさない | `cleanupFixed_respects_packages`、`ImanageTests/EmptyDirCleanerTests`（写真ライブラリ・`.git`） |
| 7 | **（2026-12-15 実装済み）** `ExifReader` の数値変換を有限値に限る | 露出時間 0 などで強制終了 | `ExifReader.swift` | 該当写真のシャッター速度などのチップは `Unknown` になる | `ImanageTests/ExifReaderTests`（露出時間 0 の自作 JPEG。修正前のコードでは同じテストで強制終了することを確認） |
| 8 | **（2026-12-15 実装済み、表示だけ直す方式）** プレビューで大文字小文字だけ違うフォルダをまとめる（またはメーカー名を正規化） | `SONY` と `Sony` がプレビューで 2 つ、実際は 1 つ | `FolderTree.swift`（表示だけ直す場合）／`ExifReader.swift`（名前を揃える場合） | 名前を揃える方式は、既存のライブラリと違う名前のフォルダを作りうる。表示だけ直す方式なら移動先は変わらない | `counterexample_case_merge`、Fold.lean。実装: `PreviewFolding.swift`（Core）。出力先のボリュームが大文字小文字を区別しないときだけ、大文字小文字と Unicode の正規化の違いを同一視してまとめる。表示名は出力先に既にあるフォルダの名前、無ければ plan で最初に現れた名前（FileOrganizer が作る名前）。確認: `PreviewFoldingTests`（5 件）、大文字小文字を区別する APFS のディスクイメージでは SONY と Sony を分けたまま表示 |
| 9 | **（2026-12-13 実装済み）** `btime_safe_move` を作り直す: 移動先は既存フォルダに限る、上書きしない原子的な改名、btime をナノ秒で扱う | `retouch` ファイルへの改名、割り込み時の上書き消失、btime の 73 ns のずれ | `src/imanage/btime_utils.py`、呼び出し側（`core.py` の `dir_structure`・`imagev`・`date_organize`） | **CLI のすべての移動と undo、XMP 書き込み時の btime 保持**が通る関数なので、影響は CLI 全体。呼び出し側で移動先フォルダを先に作る（ジャーナルに mkdir を記録）。undo の「ファイル名が違う移動は元の名前に戻らない」も合わせて直せる | `pyMoveStrict_dest`、`pyBtimeSafeMove_ok`、difftest（Python）、metacheck の btime |
| 10 | **（2026-12-15 実装済み）** CLI の孤立 RAW 判定に HEIC を含め、拡張子の大文字小文字とサイドカー名（`X.ARW.xmp`）に対応 | `-d` が HEIC・ProRAW とペアの RAW をゴミ箱へ送る | `core.py`（jremove） | **`-d` だけでなく `-s`・`-R` も** jremove を通るので同時に直る | `jremoveFixed_respects`。実コードの `-d` で反例 4 件（HEIC・ProRAW・darktable サイドカー・`.Jpg`）を再現し、修正後は起きないことを確認。`-d` のプレビューも同じ判定（`_find_orphans`）で数える |
| 11 | **（2026-12-15 実装済み）** CLI の XMP 書き込み: `exif:` 名前空間を消さない、サイドカーは一時ファイル経由で置き換える、`_` の上書きをやめる | GPS・回転情報の消失、サイドカーの 0 バイト化、`-RRR` の誤表示 | `src/imanage/xmp_handler.py` | **`--xmp`・`-s`・`-m`・`-d`・`-R`・`-RRR`** のすべてに影響。既に GPS を失ったファイルは戻らない | metacheck（GPS・Orientation が「不変」になること）。修正後: `--xmp`・`-s`・`-m`・`-RRR` で GPS・SubSecTimeOriginal・サイドカーの GPS/日時/Orientation は残る。読めないサイドカーは上書きせずエラーにする。**残る変化**: exempi が保存時に XMP から EXIF を書き直すため、GPS が約 7 cm 丸まる（緯度 35.658581 → 35.6585817）。`--xmp` 系は xmp:ModifyDate を書くので EXIF の ModifyDate・SubSecTime が実行時刻になる |
| 12 | **（2026-12-15 実装済み）** CLI `-ooo` の出力先を、整理済みの階層の上に作らない | 繰り返すと入れ子になる | `core.py`（find_organize_targets・date_organize） | 既に入れ子になったフォルダは自動では戻らない | `nesting_always` が成り立たなくなること。実装: `core.py` の `_organize_base`（date_organize とプレビューで共通）。対象フォルダのパスの末尾が写真の階層の値と同じなら（大文字小文字・正規化は無視）、その上を基準にする。移動先が今の場所と同じ写真は動かさず、スキップにも数えない。証明は `fixed_idempotent`。確認: 実ファイルで `-ooo` を 3 回。修正前は `SONY/A7/20260601/SONY/A7/20260601/…` と 1 段ずつ深くなり、修正後は 2 回目以降「2 件は既に整理先にあるため移動しません」で配置が変わらない。整理済みフォルダに別の日の写真を入れると、入れ子ではなく隣の `SONY/A7/20260602/jpg/` へ移る |
| 13 | **（2026-12-15 実装済み、外す方式）** undo ボタンの説明から「CLI と互換」を外す（または共有の場所へ移す。移すなら 2 が必須） | 説明と事実の食い違い | `ActionBarView.swift`、ローカライズ | 共有にすると CLI との交錯の反例（2 回取り消し）が現実になる | `counterexample_double_undo` |

依存関係: **2 は 1 の後**（1 なしで 2 だけ入れると、途中終了の undo が作りかけのフォルダを中身ごと送る）。
**13 で共有を選ぶなら 2 が必須**。フォルダ監視を有効にする前に 1・2 が必要（Watcher.lean）。
4 は 4 のキー設計（`jpg`/`raw`/`retouch` の親をまとめる）を誤ると、CLI 整理済みフォルダの RAW の行き先が変わる。
9 と 11 は CLI 全体に効くので、metacheck と difftest（Python）を両方流す。

## モデル化していないもの（＝この検証では保証しない）

- 権限・サンドボックス、ボリュームをまたぐ移動（コピー＋削除）の途中失敗
- `FileManager.moveItem` が「移動先があれば失敗する」ことと、その確認の原子性（仮定として置いた）
- コピーの取り消しで「内容が同じ」とみなす条件。モデルは写真の一致、実コードは大きさと更新日時の一致で判定する
- btime の保全（実測のみ。上の「btime」を参照）
