import Imanage.Chips
import Imanage.Search

/-!
# スキャン結果は読み込み順に左右されないか

`scanFiles` は入力を「種類（JPG → RAW → XMP）→ ファイル名」で並べ替えてから処理する。
並べ替えの比較はファイル名（`lastPathComponent`）だけなので、**別のフォルダにある同名ファイル**
どうしは入力順のまま残る（Swift の `sorted` は安定）。入力順はドロップの順番と、
フォルダを列挙した順番で決まる。

* 反例（decide。実コード `PathCalculator` でも再現）: フォルダ A に `X.JPG`（富士フイルム）、
  フォルダ B に `X.JPG` と `X.ARW`（ソニーのペア）。読み込み順によって、B の RAW は
  ソニーのフォルダにも富士フイルムのフォルダにも入る。**ペアの JPG が同じフォルダにあっても**
  ペアが分かれる。
* 修正版（キャッシュのキー = フォルダ＋stem）: 下の範囲（2 フォルダ × JPG・RAW・XMP の 6 ファイルの
  すべての部分集合の、すべての並べ方、1,957 通り）で、結果が並べ方によらないことをカーネルで確認した
  （有界検証）。一般の場合は Chips.lean の `scanFixed_local`（使う EXIF は同じフォルダ・同じ stem の
  ファイル由来）による: 別フォルダのファイルは互いに影響しないので、残る順番の影響は
  同じフォルダ・同じ stem・同じ種類のファイル（`X.JPG` と `X.HEIC` など）の間だけで、
  これは実コードではファイル名の比較で順番が決まる。
-/

namespace Imanage.ScanOrder
open Imanage.Chips

def fA : SFile := ⟨["A"], "X", .jpg, fuji⟩
def jB : SFile := ⟨["B"], "X", .jpg, sony⟩
def rB : SFile := ⟨["B"], "X", .raw, sony⟩

/-- 反例: 入力順 [A/X.JPG, B/X.JPG, B/X.ARW] と [B/X.ARW, B/X.JPG, A/X.JPG]（実コードで確認した 2 通り）で、
B の RAW の行き先が変わる -/
theorem counterexample_order :
    (scanCurrent [fA, jB, rB]).map (destOf ["OUT"] chips0) =
      [["OUT", "FUJIFILM", "20250101", "jpg", "X"], ["OUT", "SONY", "20260601", "jpg", "X"],
       ["OUT", "SONY", "20260601", "raw", "X"]] ∧
    (scanCurrent [rB, jB, fA]).map (destOf ["OUT"] chips0) =
      [["OUT", "SONY", "20260601", "jpg", "X"], ["OUT", "FUJIFILM", "20250101", "jpg", "X"],
       ["OUT", "FUJIFILM", "20250101", "raw", "X"]] := by decide

/-- 修正版では、どちらの順でも B の RAW はソニーのフォルダ -/
example : (scanFixed [rB, jB, fA]).map (destOf ["OUT"] chips0) =
      [["OUT", "SONY", "20260601", "jpg", "X"], ["OUT", "FUJIFILM", "20250101", "jpg", "X"],
       ["OUT", "SONY", "20260601", "raw", "X"]] := by decide

/-! ## 有界検証 -/

def pool : List SFile :=
  [fA, jB, ⟨["A"], "X", .raw, sony⟩, ⟨["B"], "X", .raw, fuji⟩, ⟨["A"], "X", .xmp, ⟨"Unknown", "", false⟩⟩,
   ⟨["B"], "X", .xmp, ⟨"Unknown", "", false⟩⟩]

def perms : List SFile → List (List SFile)
  | [] => [[]]
  | x :: xs => (perms xs).flatMap fun p => (List.range (p.length + 1)).map fun i => p.take i ++ [x] ++ p.drop i

def sameSet (a b : List (SFile × Exif)) : Bool :=
  a.length == b.length && a.all (b.contains ·)

def orderFreeOn (pool : List SFile) (scan : List SFile → List (SFile × Exif)) : Bool :=
  (Imanage.subsets pool).all fun s => (perms s).all fun p => sameSet (scan p) (scan s)

def orderFree := orderFreeOn pool

/-- **定理 B6（有界）**: 修正版のスキャン結果は、上の範囲のどの並べ方でも同じ -/
theorem fixed_order_free : orderFree scanFixed = true := by decide +kernel

/-- 現行版は同じ範囲で並べ方に左右される -/
theorem current_order_dependent : orderFree scanCurrent = false := by decide +kernel

/-- CLI で整理済みのフォルダ（`S/jpg`・`S/raw`）と、同名ファイルのある別フォルダ `T` -/
def poolCli : List SFile :=
  [⟨["S", "jpg"], "X", .jpg, sony⟩, ⟨["S", "raw"], "X", .raw, ⟨"Unknown", "", false⟩⟩,
   ⟨["T"], "X", .jpg, fuji⟩, ⟨["T"], "X", .raw, ⟨"Unknown", "", false⟩⟩,
   ⟨["S", "raw"], "X", .xmp, ⟨"Unknown", "", false⟩⟩]

/-- **定理 B6'（有界）**: 実装した修正版（jpg/・raw/ を親にまとめる）も並べ方によらない。
`pool` と、CLI で整理済みのフォルダを含む `poolCli` の両方で確かめる -/
theorem grouped_order_free :
    orderFree (scanGrouped pairGroup) = true ∧ orderFreeOn poolCli (scanGrouped pairGroup) = true := by
  decide +kernel

/-- 現行版は CLI で整理済みのフォルダでも並べ方に左右される -/
theorem current_order_dependent_cli : orderFreeOn poolCli scanCurrent = false := by decide +kernel

end Imanage.ScanOrder
