import Imanage.Undo

/-!
# 有界モデル検査: 「実行 → （何もしない）→ undo」で元に戻るか

小さなパスの世界で、初期状態・計画（最大 3 手）をすべて列挙し、
`undo (execute fs plan)` が元のファイル配置に戻り、ゴミ箱に何も送らないかを調べる。
（これは証明ではなく、有限の範囲での総当たり検査。`#eval` で実行する。）
-/

namespace Imanage

def sameFiles (a b : List (Path × Photo)) : Bool :=
  a.all (fun e => b.contains e) && b.all (fun e => a.contains e) && a.length == b.length

/-- 移動元・移動先の候補 -/
def slots : List Path :=
  [["S", "a"], ["S", "b"], ["S", "k", "a"], ["D", "a"], ["D", "x", "a"], ["D", "x", "b"]]

def subsets {α} : List α → List (List α)
  | [] => [[]]
  | x :: xs => let r := subsets xs; r ++ r.map (x :: ·)

/-- 初期状態: slots の部分集合（3 個まで）に写真を置く。親ディレクトリは作っておく -/
def initStates : List FS :=
  (subsets slots).filter (·.length ≤ 3) |>.map fun ps =>
    let files := ps.zipIdx.map (fun (p, i) => (p, i + 1))
    let dirs := [["S"], ["D"]] ++ (ps.map List.dropLast).filter (fun d => d.length > 1)
    { files, dirs := dirs.eraseDups, trash := [] }

def allMoves : List PlannedMove :=
  slots.flatMap fun s => slots.filterMap fun d => if s == d then none else some ⟨s, d⟩

def plansUpTo : Nat → List (List PlannedMove)
  | 0 => [[]]
  | n + 1 => [[]] ++ (plansUpTo n).flatMap fun p => allMoves.map (· :: p)

def roundTripOk (u : FS → List Action → FS × UndoResult) (fs : FS) (plan : List PlannedMove) : Bool :=
  let (fs1, j, _) := execute fs ["D"] plan
  let (fs2, _) := u fs1 j
  sameFiles fs2.files fs.files && fs2.trash == fs.trash

def findCounterexamples (u : FS → List Action → FS × UndoResult) (n : Nat) :
    List (FS × List PlannedMove) :=
  initStates.flatMap fun fs => ((plansUpTo n).filter fun p => !roundTripOk u fs p).map (fs, ·)



end Imanage
