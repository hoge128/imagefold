import Imanage.Undo
import Imanage.Execute

/-!
# CLI の移動（`btime_safe_move`）と 2 段階の振り分け

`btime_safe_move(src, dst)` は Python の `shutil.move` と同じく、`dst` が **既存のフォルダなら
その中へ**、そうでなければ **`dst` という名前への改名** として動く:

```python
final = os.path.join(dst, os.path.basename(src)) if os.path.isdir(dst) else dst
if os.path.exists(final): return False
shutil.move(src, dst)
```

CLI の呼び出し側（`imagev`、`dir_structure`）は `dst` にフォルダのパスを渡し、ジャーナルには
`dst/ファイル名` を記録する。

* **定理 C1**（`pyMoves_photos`）: どんな移動の列でも写真は消えない（改名だけ）。
  CLI の 2 段階の振り分け（`dir_structure`/`imagev` → `date_organize`）も、この移動の列なので欠損はない。
* 反例（decide。実コードでも再現）: `jpg/` と `raw/` はあるが `retouch/` がないフォルダ
  （アプリで振り分けたフォルダは通常この形）で、現像済みの JPG を含めて `imanage` を実行すると、
  `dir_structure` は `retouch/` を作らない（`jpg/` と `raw/` が揃っていれば何もしない）ため、
  1 枚目は拡張子のない **`retouch` というファイルに改名** され、2 枚目以降は「移動先に同名ファイル」で
  スキップされる。ジャーナルは実在しない `retouch/EDIT1.JPG` を記録するので、undo でも戻らない。
* 修正案: 移動先は既存のフォルダに限る（なければ作ってから呼ぶ。`btime_safe_move` 側でも
  フォルダでなければ移動しない）。このとき移動した写真は必ず `dst/ファイル名` にあり（**定理 C2**）、
  ジャーナルの記録と一致する。
-/

namespace Imanage.Cli

def baseName (p : Path) : Name := p.getLast?.getD ""

/-- `btime_safe_move`。移動したら最終的なパスを返す（`shutil.move` の例外は「移動しない」として扱う） -/
def pyMove (fs : FS) (src dst : Path) : FS × Option Path :=
  let final := if fs.isDir dst then dst ++ [baseName src] else dst
  if fs.present final then (fs, none)
  else match moveItem fs src final with
    | some fs' => (fs', some final)
    | none => (fs, none)

/-- 修正案: 移動先がフォルダでなければ移動しない -/
def pyMoveStrict (fs : FS) (src dst : Path) : FS × Option Path :=
  if fs.isDir dst then pyMove fs src dst else (fs, none)

def pyMoves (mv : FS → Path → Path → FS × Option Path) (fs : FS) (l : List (Path × Path)) : FS :=
  l.foldl (fun fs sd => (mv fs sd.1 sd.2).1) fs

theorem moveTo_photos (fs : FS) (s final : Path) :
    let r : FS × Option Path := if fs.present final then (fs, none)
      else match moveItem fs s final with
        | some fs' => (fs', some final)
        | none => (fs, none)
    r.1.photos = fs.photos ∧ r.1.trash = fs.trash := by
  intro r
  simp only [r]
  split
  · exact ⟨rfl, rfl⟩
  · split
    · rename_i fs' h; exact moveItem_photos h
    · exact ⟨rfl, rfl⟩

theorem pyMove_photos (fs : FS) (s d : Path) :
    (pyMove fs s d).1.photos = fs.photos ∧ (pyMove fs s d).1.trash = fs.trash :=
  moveTo_photos fs s _

theorem pyMoveStrict_photos (fs : FS) (s d : Path) :
    (pyMoveStrict fs s d).1.photos = fs.photos ∧ (pyMoveStrict fs s d).1.trash = fs.trash := by
  unfold pyMoveStrict
  split
  · exact pyMove_photos fs s d
  · exact ⟨rfl, rfl⟩

/-- **定理 C1**: CLI の移動をどう並べても、写真の一覧とゴミ箱は変わらない -/
theorem pyMoves_photos (fs : FS) (l : List (Path × Path)) :
    (pyMoves pyMove fs l).photos = fs.photos ∧ (pyMoves pyMove fs l).trash = fs.trash := by
  unfold pyMoves
  induction l generalizing fs with
  | nil => exact ⟨rfl, rfl⟩
  | cons sd l ih =>
    simp only [List.foldl_cons]
    obtain ⟨h1, h2⟩ := ih (pyMove fs sd.1 sd.2).1
    obtain ⟨h3, h4⟩ := pyMove_photos fs sd.1 sd.2
    exact ⟨h1.trans h3, h2.trans h4⟩

/-- **定理 C2**: 修正案では、移動した写真の行き先は必ず「移動先フォルダ/ファイル名」 -/
theorem pyMoveStrict_dest (fs : FS) (s d f : Path) (h : (pyMoveStrict fs s d).2 = some f) :
    f = d ++ [baseName s] := by
  unfold pyMoveStrict at h
  split at h
  · rename_i hd
    unfold pyMove at h
    simp only [hd, ite_true] at h
    split at h
    · cases h
    · split at h
      · cases h; rfl
      · cases h
  · cases h

/-! ## 反例: retouch/ がないフォルダ -/

def shoot : FS :=
  { files := [(["shoot", "EDIT1.JPG"], 1), (["shoot", "EDIT2.JPG"], 2), (["shoot", "jpg", "DSC1.JPG"], 3)]
    dirs := [["shoot"], ["shoot", "jpg"], ["shoot", "raw"]]
    trash := [] }

/-- `imagev` が現像済みの 2 枚を `shoot/retouch` へ送る -/
def imagevMoves : List (Path × Path) :=
  [(["shoot", "EDIT1.JPG"], ["shoot", "retouch"]), (["shoot", "EDIT2.JPG"], ["shoot", "retouch"])]

/-- CLI が書くジャーナル（移動できた分だけ、`dst/ファイル名` を記録） -/
def cliJournal (fs : FS) : List (Path × Path) → List Action
  | [] => []
  | (s, d) :: rest =>
    match (pyMove fs s d).2 with
    | some _ => .move s (d ++ [baseName s]) :: cliJournal (pyMove fs s d).1 rest
    | none => cliJournal fs rest

theorem counterexample_retouch :
    let after := pyMoves pyMove shoot imagevMoves
    let j := cliJournal shoot imagevMoves
    -- 1 枚目は「retouch」というファイルに、2 枚目はスキップ
    after.files = [(["shoot", "retouch"], 1), (["shoot", "EDIT2.JPG"], 2), (["shoot", "jpg", "DSC1.JPG"], 3)] ∧
    -- ジャーナルは実在しないパスを記録
    j = [.move ["shoot", "EDIT1.JPG"] ["shoot", "retouch", "EDIT1.JPG"]] ∧
    -- undo しても戻らない（スキップ 1 件）
    (undo after j).1.files = after.files ∧ (undo after j).2.skipped = 1 := by
  decide

/-- 修正案では移動せず（フォルダを作ってから呼ぶべきことが分かる）、写真の名前は変わらない -/
example : (pyMoves pyMoveStrict shoot imagevMoves).files = shoot.files := by decide

end Imanage.Cli
