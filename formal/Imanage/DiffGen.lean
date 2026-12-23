import Imanage.Undo
import Imanage.Search
import Imanage.Fold
import Imanage.Windows

/-!
# 差分テスト用のケース生成器（`lake exe diffgen`）

モデル上で「実行 → 外部の変更 → undo」を計算し（undo は修正版 undoFixed: mkdir は空のときだけ取り消す）、期待される結果を 1 行 1 ケースで出力する。
実コード（Swift / Python）の検査ドライバが同じケースを実ファイルで実行し、結果を突き合わせる。

行の形式（`|` 区切り）:
`番号|初期ファイル|初期ディレクトリ|計画|外部の変更|実行後ファイル|実行結果|ジャーナル|undo後ファイル|ゴミ箱|undo結果`
-/

namespace Imanage.Diff

instance : Inhabited PlannedMove := ⟨⟨[], []⟩⟩

def showPath (p : Path) : String := "/".intercalate p

def showFiles (fs : List (Path × Photo)) : String :=
  let items := fs.map (fun (p, x) => s!"{showPath p}={x}")
  ";".intercalate (items.toArray.qsort (· < ·)).toList

def showDirs (ds : List Path) : String := ";".intercalate (ds.map showPath)

def showPlan (pl : List PlannedMove) : String :=
  ";".intercalate (pl.map fun m => s!"{showPath m.source}>{showPath m.destination}")

def showAction : Action → String
  | .move s d => s!"move:{showPath s}>{showPath d}"
  | .mkdir p => s!"mkdir:{showPath p}"

/-- 実行後〜undo 前の外部の変更 -/
inductive Env where
  | add (p : Path) (x : Photo)
  | ren (a b : Path)

instance : Inhabited Env := ⟨.add [] 0⟩

def showEnv : Env → String
  | .add p x => s!"add:{showPath p}={x}"
  | .ren a b => s!"ren:{showPath a}>{showPath b}"

/-- 外部の変更の意味（ドライバも同じ規則で実行する） -/
def applyEnv (fs : FS) : Env → FS
  | .add p x =>
    if fs.present p then fs else
    match createDirectory fs p.dropLast with
    | some fs' => { fs' with files := fs'.files ++ [(p, x)] }
    | none => fs
  | .ren a b => (moveItem fs a b).getD fs

def caseLine (n : Nat) (fs : FS) (plan : List PlannedMove) (envs : List Env) : String :=
  let (fs1, j, r) := execute fs ["D"] plan
  let fs2 := envs.foldl applyEnv fs1
  let (fs3, u) := undoFixed fs2 j
  let trash := (fs3.trash.toArray.qsort (· < ·)).toList
  "|".intercalate [toString n, showFiles fs.files, showDirs fs.dirs, showPlan plan,
    ";".intercalate (envs.map showEnv), showFiles fs1.files,
    s!"{r.moved},{r.skipped.length},{r.errors}", ";".intercalate (j.map showAction),
    showFiles fs3.files, ";".intercalate (trash.map toString), s!"{u.success},{u.skipped}"]

/-- 線形合同法による擬似乱数（再現性のため固定シード） -/
def lcg (s : Nat) : Nat := (s * 1103515245 + 12345) % 2147483648

def pick {α} [Inhabited α] (l : List α) (s : Nat) : α := l[s % l.length]!

def envCandidates : List Env :=
  [.add ["S", "a"] 90, .add ["S", "k", "a"] 91, .add ["D", "x", "c"] 92,
   .ren ["D", "x", "a"] ["D", "x", "z"], .ren ["D", "a"] ["D", "z"]]

def generate (randomCount : Nat) : List String := Id.run do
  let states := initStates.toArray
  let moves := allMoves.toArray
  let mut out : Array String := #[]
  let mut n := 0
  -- 1. すべての初期状態 × 0〜1 手の計画（外部の変更なし）
  for fs in states do
    for plan in ([] :: moves.toList.map (fun m => [m])) do
      out := out.push (caseLine n fs plan [])
      n := n + 1
  -- 2. 擬似乱数: 2〜3 手の計画 + 0〜2 個の外部の変更
  let mut s := 42
  for _ in [0:randomCount] do
    s := lcg s; let fs := states[s % states.size]!
    s := lcg s; let len := 2 + s % 2
    let mut plan : List PlannedMove := []
    for _ in [0:len] do
      s := lcg s; plan := plan ++ [moves[s % moves.size]!]
    s := lcg s; let ne := s % 3
    let mut envs : List Env := []
    for _ in [0:ne] do
      s := lcg s; envs := envs ++ [pick envCandidates s]
    out := out.push (caseLine n fs plan envs)
    n := n + 1
  return out.toList

/-! ## 大文字小文字を区別しない FS（Fold.lean）の差分テスト

移動元・移動先・外部の変更に、大文字小文字だけが違う名前（`a` と `A`、`x` と `X`）を混ぜる。
期待値は Fold モデル（f = 小文字化）で計算し、比較のためパスは小文字に揃えて出力する。 -/

def low : Name → Name := String.toLower
def lowPath (p : Path) : String := showPath (Fold.key low p)
def showFilesL (fs : List (Path × Photo)) : String :=
  ";".intercalate ((fs.map (fun e => s!"{lowPath e.1}={e.2}")).toArray.qsort (· < ·)).toList

def foldSlots : List Path :=
  [["S", "a"], ["S", "A"], ["S", "K", "a"], ["S", "k", "b"], ["D", "a"], ["D", "A"],
   ["D", "x", "a"], ["D", "X", "b"], ["D", "x", "B"]]

def eraseDupsBy (k : Path → Path) (ps : List Path) : List Path :=
  ps.foldl (fun acc p => if acc.any (fun q => k q == k p) then acc else acc ++ [p]) []

def foldStates : List FS :=
  (subsets foldSlots).filter (fun ps => ps.length ≤ 3 && (ps.map (Fold.key low)).eraseDups.length == ps.length)
    |>.map fun ps =>
      let files := ps.zipIdx.map (fun (p, i) => (p, i + 1))
      let dirs := [["S"], ["D"]] ++ (ps.map List.dropLast).filter (fun d => d.length > 1)
      { files, dirs := eraseDupsBy (Fold.key low) dirs, trash := [] }

def foldMoves : List PlannedMove :=
  foldSlots.flatMap fun s => foldSlots.filterMap fun d => if s == d then none else some ⟨s, d⟩

def foldApplyEnv (fs : FS) : Env → FS
  | .add p x =>
    if Fold.present low fs p then fs else
    match Fold.createDirectory low fs p.dropLast with
    | some fs' => { fs' with files := fs'.files ++ [(p, x)] }
    | none => fs
  | .ren a b => (Fold.moveItem low fs a b).getD fs

def foldEnvs : List Env :=
  [.add ["S", "A"] 90, .add ["D", "X", "c"] 92, .add ["S", "K", "a"] 91,
   .ren ["D", "x", "a"] ["D", "x", "z"], .ren ["D", "a"] ["D", "Z"]]

def showActionL : Action → String
  | .move s d => s!"move:{lowPath s}>{lowPath d}"
  | .mkdir p => s!"mkdir:{lowPath p}"

def foldCaseLine (n : Nat) (fs : FS) (plan : List PlannedMove) (envs : List Env) : String :=
  let (fs1, j, r) := Fold.execute low fs ["D"] plan
  let fs2 := envs.foldl foldApplyEnv fs1
  let (fs3, u) := Fold.undoFixed low fs2 j
  let trash := (fs3.trash.toArray.qsort (· < ·)).toList
  "|".intercalate [toString n, showFiles fs.files, showDirs fs.dirs, showPlan plan,
    ";".intercalate (envs.map showEnv), showFilesL fs1.files,
    s!"{r.moved},{r.skipped.length},{r.errors}", ";".intercalate (j.map showActionL),
    showFilesL fs3.files, ";".intercalate (trash.map toString), s!"{u.success},{u.skipped}"]

def generateFold (randomCount : Nat) : List String := Id.run do
  let states := foldStates.toArray
  let moves := foldMoves.toArray
  let mut out : Array String := #[]
  let mut n := 0
  for fs in states do
    for plan in ([] :: moves.toList.map (fun m => [m])) do
      out := out.push (foldCaseLine n fs plan [])
      n := n + 1
  let mut s := 7
  for _ in [0:randomCount] do
    s := lcg s; let fs := states[s % states.size]!
    s := lcg s; let len := 2 + s % 2
    let mut plan : List PlannedMove := []
    for _ in [0:len] do
      s := lcg s; plan := plan ++ [moves[s % moves.size]!]
    s := lcg s; let ne := s % 3
    let mut envs : List Env := []
    for _ in [0:ne] do
      s := lcg s; envs := envs ++ [pick foldEnvs s]
    out := out.push (foldCaseLine n fs plan envs)
    n := n + 1
  return out.toList

/-! ## Windows のフォルダ名（Windows.lean の `winSanitize`）の差分テスト

`入力|期待値` を、文字コード（16 進、空白区切り）で出力する。 -/

def hex (s : Win.Chars) : String :=
  " ".intercalate (s.map fun c => String.ofList (Nat.toDigits 16 c.toNat))

/-- 長さ n 以下の、alphabet の文字の列すべて -/
def words (alphabet : Win.Chars) : Nat → List Win.Chars
  | 0 => [[]]
  | n + 1 => [] :: alphabet.flatMap fun c => (words alphabet n).map (c :: ·)

def nameCases : List Win.Chars :=
  let special := words ['.', ' ', '\\', '/', ':', '*', 'a', '\t', '\x00', '\x01', '_', '写'] 3
  let devices := Win.reservedNames ++ ["nul", "Com1", "CONSOLE", "COM10", "LPT", "conin$", "NUL_"].map String.toList
  let around := ["", ".", " ", ".txt", " .txt", "..", ":", "_", "\x00", ". ."].map String.toList
  special ++ devices.flatMap fun d => around.flatMap fun a => [d ++ a, a ++ d]

def generateNames : List String := nameCases.map fun s => s!"{hex s}|{hex (Win.winSanitize s)}"

end Imanage.Diff

def main (args : List String) : IO Unit := do
  if args.head? == some "names" then
    for l in Imanage.Diff.generateNames do IO.println l
    return
  let fold := args.head? == some "fold"
  let args := if fold then args.tail else args
  let k := (args.head? >>= String.toNat?).getD 3000
  for l in (if fold then Imanage.Diff.generateFold k else Imanage.Diff.generate k) do
    IO.println l
