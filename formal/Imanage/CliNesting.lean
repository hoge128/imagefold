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

/-! 修正案: 移動先の基準を、ファイルが今いるディレクトリではなく「コマンドを実行した
ディレクトリ（cwd）」に固定する。そうすれば移動先はファイルの位置によらずチップ値だけで決まり、
正しい場所にあるファイルの移動先は自分自身になって移動されない。
（自明なので定理にはしていない。） -/

end Imanage
