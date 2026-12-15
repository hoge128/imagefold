import Imanage.PathSafety
import Imanage.Fold

/-!
# プレビューのツリーと実際の移動先は一致するか

* プレビュー（`FolderTreeBuilder.buildDestination`）: `relativeDir`（チップの値を "/" でつないだもの）を
  "/" で区切り、空の要素を除いた列をフォルダとして表示する。
* 実際（`PathCalculator.buildPlan`）: 出力先ルートに各値を `appendingPathComponent` でつなぐ。
  値の中の "/"（`date_b` の `yyyy/MM/dd` など）は階層になり、`FileManager` は "." を無視し
  ".." を親フォルダとして解釈する（PathSafety.lean の `appendComponent`）。

ここではチップの値を "/" で区切った後の要素の列 `comps` で比べる
（"/" でつないでから区切った結果は、各値を区切って並べたものと同じ）。

* **定理 P1**: 要素に "." と ".." がなければ、プレビューと実際の移動先は一致する。
* 反例（decide）: 値が ".." ならプレビューは出力先の中に「..」というフォルダを表示するが、
  実際は出力先の外へ移動する。"." なら「.」フォルダを表示するが、実際は 1 階層浅い。
* 反例（decide、Fold.lean の FS）: メーカー名が大文字小文字だけ違う（ソニーのカメラは `SONY`、
  Xperia は `Sony`）と、プレビューには 2 つのフォルダが並ぶが、macOS の既定の APFS では
  同じフォルダに入る。
* 修正案（PathSafety.lean の `sanitize`）を入れれば P1 の前提が常に成り立つ（**定理 P2**）。
-/

namespace Imanage.Preview

def previewDir (root : Path) (comps : List Name) : Path := root ++ comps.filter (· != "")

def actualDir (root : Path) (comps : List Name) : Path := destDirOf root comps

/-- **定理 P1** -/
theorem preview_eq_actual (root : Path) (comps : List Name)
    (h : ∀ c ∈ comps, c ≠ "." ∧ c ≠ "..") : actualDir root comps = previewDir root comps := by
  unfold actualDir previewDir destDirOf
  induction comps generalizing root with
  | nil => simp
  | cons c cs ih =>
    have hc := h c (by simp)
    have hcs : ∀ c ∈ cs, c ≠ "." ∧ c ≠ ".." := fun x hx => h x (by simp [hx])
    simp only [List.foldl_cons]
    rw [ih _ hcs]
    have h1 : (c == "..") = false := by simpa using hc.2
    have h2 : (c == ".") = false := by simpa using hc.1
    unfold appendComponent
    by_cases he : c = ""
    · subst he; simp
    · have h3 : (c == "") = false := by simpa using he
      have h4 : (c != "") = true := by simpa using he
      simp [h1, h2, h3, h4, List.filter_cons]

/-- 反例: ".." -/
theorem counterexample_dotdot_preview :
    previewDir ["Out"] ["..", "jpg"] = ["Out", "..", "jpg"] ∧ actualDir ["Out"] ["..", "jpg"] = ["jpg"] := by
  decide

/-- 反例: "." -/
theorem counterexample_dot_preview :
    previewDir ["Out"] [".", "jpg"] = ["Out", ".", "jpg"] ∧ actualDir ["Out"] [".", "jpg"] = ["Out", "jpg"] := by
  decide

/-- 小文字化（カーネルで評価できる形） -/
def lower (s : String) : String := String.ofList (s.toList.map Char.toLower)

/-- 反例: SONY と Sony。プレビューでは別のフォルダ、APFS（大文字小文字を同一視）では同じフォルダ -/
theorem counterexample_case_merge :
    previewDir ["Out"] ["SONY", "jpg"] ≠ previewDir ["Out"] ["Sony", "jpg"] ∧
    Fold.key lower (actualDir ["Out"] ["SONY", "jpg"])
      = Fold.key lower (actualDir ["Out"] ["Sony", "jpg"]) := by
  decide +kernel

/-- **定理 P2**: 値を `sanitize` してから区切ると（"/" を含まない値なら区切っても 1 要素）、
プレビューと実際は一致する -/
theorem preview_eq_actual_sanitized (root : Path) (vals : List Name) :
    actualDir root (vals.map sanitize) = previewDir root (vals.map sanitize) := by
  apply preview_eq_actual
  intro c hc
  simp only [List.mem_map] at hc
  obtain ⟨v, _, rfl⟩ := hc
  unfold sanitize
  by_cases h : (v == "" || v == "." || v == "..") = true
  · simp only [h, ite_true]; decide
  · simp only [Bool.not_eq_true] at h
    simp only [h, Bool.false_eq_true, ite_false]
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne] at h
    exact ⟨h.1.2, h.2⟩

end Imanage.Preview
