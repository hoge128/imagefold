/-!
# imanage のファイル操作モデル

macOS アプリ版（`app/Imanage/Core/FileOrganizer.swift`, `BTimeUtils.swift`,
`Journal.swift`）の「移動」「ディレクトリ作成」「undo」を、
有限なファイルシステムの状態遷移として書き下したもの。

## モデル化の方針
* パスは「/ で区切った要素のリスト」。`[]` がルート `/`。
* 写真の中身（バイト列）は `Photo`（自然数の ID）で表す。
  同じ ID が 2 か所に現れれば「複製」、どこにも現れなければ「欠損」。
* `files` は (パス, 写真) の連想リスト。パスの重複がないこと（`WF`）が
  実際のファイルシステムに対応する条件。重複が生じたら、それは
  「上書きで片方が消えた」ことを意味する。
* ゴミ箱は `trash`（写真 ID のリスト）。ゴミ箱は復元できるので欠損とは区別する。
* btime・権限・大文字小文字の同一視・Unicode 正規化はモデル化していない。
-/

namespace Imanage

abbrev Name := String
abbrev Path := List Name
abbrev Photo := Nat

structure FS where
  files : List (Path × Photo)
  dirs  : List Path
  trash : List Photo
deriving Repr, DecidableEq, Inhabited

namespace FS

/-- 通常ファイルとして存在するか -/
def isFile (fs : FS) (p : Path) : Bool := fs.files.any (fun e => e.1 == p)

/-- ディレクトリとして存在するか（ルートは常に存在） -/
def isDir (fs : FS) (p : Path) : Bool := p.isEmpty || fs.dirs.contains p

/-- `FileManager.fileExists(atPath:)` に相当 -/
def present (fs : FS) (p : Path) : Bool := fs.isFile p || fs.isDir p

/-- パス `p` にある写真 -/
def fileAt (fs : FS) (p : Path) : Option Photo :=
  (fs.files.find? (fun e => e.1 == p)).map Prod.snd

/-- ファイルシステム上（ゴミ箱以外）にある写真の一覧（重複込み） -/
def photos (fs : FS) : List Photo := fs.files.map Prod.snd

/-- 整合性: 1 つのパスには高々 1 つのファイル -/
def WF (fs : FS) : Prop := (fs.files.map Prod.fst).Nodup

/-- 写真 `x` がファイルシステム上かゴミ箱のどこかに残っているか -/
def retains (fs : FS) (x : Photo) : Bool := fs.photos.contains x || fs.trash.contains x

end FS

/-- `p` が `root` 自身かその配下か -/
def isUnder (root p : Path) : Bool := root.isPrefixOf p

/-- パスの付け替え（rename(2) の効果） -/
def rename (src dst : Path) (e : Path × Photo) : Path × Photo :=
  if e.1 == src then (dst, e.2) else e

/-- `FileManager.moveItem(at:to:)`。
移動元がファイルでない、移動先が既に存在する、移動先の親がない、のいずれかで失敗する。
（Apple のドキュメント上、移動先が存在する場合は上書きせずエラーになる。
  この確認と rename が不可分であることは仮定として置く。） -/
def moveItem (fs : FS) (src dst : Path) : Option FS :=
  if fs.isFile src && !fs.present dst && fs.isDir dst.dropLast then
    some { fs with files := fs.files.map (rename src dst) }
  else none

inductive MoveOutcome where
  | moved (fs : FS)
  | skipped
  | failed
deriving Repr

/-- `BTimeUtils.safeMove`: 移動先に何かあればスキップ、なければ moveItem -/
def safeMove (fs : FS) (src dst : Path) : MoveOutcome :=
  if fs.present dst then .skipped
  else match moveItem fs src dst with
    | some fs' => .moved fs'
    | none => .failed

/-- `d` の祖先（自身を含む、ルートを除く）を親→子の順に -/
def prefixes (d : Path) : List Path := (List.range d.length).map (fun i => d.take (i + 1))

/-- `createDirectory(at:withIntermediateDirectories: true)` -/
def createDirectory (fs : FS) (d : Path) : Option FS :=
  if (prefixes d).any fs.isFile then none
  else some { fs with dirs := fs.dirs ++ (prefixes d).filter (fun q => !fs.isDir q) }

/-- `FileOrganizer.uncreatedAncestors`: `cur` から `root` まで遡り、まだ無いものを親→子の順で -/
def uncreatedAncestors (fs : FS) (root : Path) : Nat → Path → List Path
  | 0, _ => []
  | n + 1, cur =>
    if fs.present cur then []
    else if cur == root || cur.isEmpty then [cur]
    else uncreatedAncestors fs root n cur.dropLast ++ [cur]

/-- ジャーナルの 1 行 -/
inductive Action where
  | move (src dst : Path)
  | mkdir (path : Path)
deriving Repr, DecidableEq

structure PlannedMove where
  source : Path
  destination : Path
deriving Repr

structure ExecResult where
  moved : Nat := 0
  skipped : List Path := []
  errors : Nat := 0
deriving Repr

/-- `FileOrganizer.execute` のループ本体 1 回分 -/
def execStep (root : Path) : FS × List Action × ExecResult → PlannedMove → FS × List Action × ExecResult
  | (fs, j, r), m =>
    let destDir := m.destination.dropLast
    let newDirs := uncreatedAncestors fs root (destDir.length + 1) destDir
    match createDirectory fs destDir with
    | none => (fs, j, { r with errors := r.errors + 1 })
    | some fs1 =>
      let j1 := j ++ newDirs.map Action.mkdir
      match safeMove fs1 m.source m.destination with
      | .moved fs2 => (fs2, j1 ++ [.move m.source m.destination], { r with moved := r.moved + 1 })
      | .skipped => (fs1, j1, { r with skipped := r.skipped ++ [m.source] })
      | .failed => (fs1, j1, { r with errors := r.errors + 1 })

/-- `FileOrganizer.execute(plan:)` -/
def execute (fs : FS) (root : Path) (plan : List PlannedMove) : FS × List Action × ExecResult :=
  plan.foldl (execStep root) (fs, [], {})

/-- `trashItem(at:)`: `p` 以下をまるごとゴミ箱へ -/
def trashItem (fs : FS) (p : Path) : FS :=
  { files := fs.files.filter (fun e => !isUnder p e.1)
    dirs  := fs.dirs.filter (fun q => !isUnder p q)
    trash := fs.trash ++ (fs.files.filter (fun e => isUnder p e.1)).map Prod.snd }

structure UndoResult where
  success : Nat := 0
  skipped : Nat := 0
deriving Repr, DecidableEq

/-- `Journal.executeUndo` のループ本体 1 回分（Swift 版・Python 版とも同じ判定） -/
def undoStep : FS × UndoResult → Action → FS × UndoResult
  | (fs, r), .move src dst =>
    if !fs.present dst then (fs, { r with skipped := r.skipped + 1 })
    else if fs.present src then (fs, { r with skipped := r.skipped + 1 })
    else
      let fs1 := (createDirectory fs src.dropLast).getD fs
      match safeMove fs1 dst src with
      | .moved fs2 => (fs2, { r with success := r.success + 1 })
      | _ => (fs1, { r with skipped := r.skipped + 1 })
  | (fs, r), .mkdir p =>
    -- 現行コード: 存在すれば中身の有無を確認せずゴミ箱へ
    if fs.present p then (trashItem fs p, r) else (fs, r)

/-- `Journal.executeUndo`: ジャーナルを逆順に適用 -/
def undo (fs : FS) (j : List Action) : FS × UndoResult :=
  j.reverse.foldl undoStep (fs, {})

end Imanage
