import Imanage.Model

/-!
# CLI `-ooo`（その場で再帰的に整理）を繰り返したときのフォルダの入れ子

`find_organize_targets` は `jpg/` と `raw/` を両方持つディレクトリを整理対象にする。
整理済みの撮影フォルダ（例: `SONY/ILCE-7M4/20230807/`）もこの条件を満たすため、
次の `-ooo` でそこが対象になり、そのフォルダ自身を基準に
`SONY/ILCE-7M4/20230807/SONY/ILCE-7M4/20230807/jpg/` へ移される。
実行のたびに 1 段ずつ深くなる（実機で 3 回実行して確認済み）。

期待される性質（冪等性）: 整理済みのものをもう一度整理しても配置は変わらない。
-/

namespace Imanage

/-- その場整理: 対象ディレクトリ `target` を基準に、チップ値 `parts` と `jpg`/`raw` の下へ -/
def inPlaceDest (target : Path) (parts : List Name) (kind name : Name) : Path :=
  target ++ parts ++ [kind, name]

/-- 整理後に `jpg/`・`raw/` を持つディレクトリ（＝次回の整理対象） -/
def nextTarget (target : Path) (parts : List Name) : Path := target ++ parts

/-- 反例: 2 回目の整理で配置が変わる（入れ子になる） -/
theorem counterexample_nesting :
    inPlaceDest (nextTarget ["Pics"] ["SONY", "20230807"]) ["SONY", "20230807"] "jpg" "a.jpg"
      = ["Pics", "SONY", "20230807", "SONY", "20230807", "jpg", "a.jpg"] ∧
    inPlaceDest (nextTarget ["Pics"] ["SONY", "20230807"]) ["SONY", "20230807"] "jpg" "a.jpg"
      ≠ inPlaceDest ["Pics"] ["SONY", "20230807"] "jpg" "a.jpg" := by decide

/-- 一般に、チップ値が 1 つでもあれば 2 回目で必ず配置が変わる -/
theorem nesting_always (target parts : List Name) (kind name : Name) (h : parts ≠ []) :
    inPlaceDest (nextTarget target parts) parts kind name ≠ inPlaceDest target parts kind name := by
  intro heq
  have := congrArg List.length heq
  simp [inPlaceDest, nextTarget] at this
  exact h this

/-! 修正（`core.py` の `_organize_base`）: 対象ディレクトリのパスの末尾がチップ値と同じなら、
整理済みとみなして、その分だけ上のディレクトリを基準にする。

（当初の案は「cwd を基準にする」だったが、`-ooo` は cwd の下の撮影フォルダごとに
その場で整理する機能なので、撮影フォルダの外へ出してしまう。末尾の一致で判断する方式にした。
実装では名前を大文字小文字・Unicode の正規化を無視して比べ、末尾以外に 1 つ以上の要素が残る場合に限る。） -/

def organizeBase (target parts : List Name) : List Name :=
  if parts.isSuffixOf target then target.take (target.length - parts.length) else target

def fixedDest (target parts : List Name) (kind name : Name) : Path :=
  organizeBase target parts ++ parts ++ [kind, name]

/-- 修正後に `jpg/`・`raw/` を持つディレクトリ（＝次回の整理対象） -/
def fixedNext (target parts : List Name) : Path := organizeBase target parts ++ parts

theorem organizeBase_append (b parts : List Name) : organizeBase (b ++ parts) parts = b := by
  have hs : parts.isSuffixOf (b ++ parts) = true := by
    simp [List.isSuffixOf_iff_suffix]
  simp [organizeBase, hs]

/-- **冪等性**: 修正後は、整理した結果をもう一度整理しても配置は変わらない（何回繰り返しても同じ） -/
theorem fixed_idempotent (target parts : List Name) (kind name : Name) :
    fixedDest (fixedNext target parts) parts kind name = fixedDest target parts kind name := by
  simp [fixedDest, fixedNext, organizeBase_append]

/-- 反例だった場合: 2 回目以降も同じ場所 -/
example : fixedDest (fixedNext ["Pics"] ["SONY", "20230807"]) ["SONY", "20230807"] "jpg" "a.jpg"
    = ["Pics", "SONY", "20230807", "jpg", "a.jpg"] := by decide

end Imanage
