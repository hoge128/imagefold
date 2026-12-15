import Imanage.Model

/-!
# 出力先パスが出力先ルートの外へ出ないか

`PathCalculator.buildPlan` は EXIF 由来の値を `appendingPathComponent` で
そのままつなぐ。`ExifReader.normalizeString`（CLI の `get_exif_fields` も同じ）は
`/` → `-`、空白 → `_`、`\0` 除去を行うが、`.` と `..` は残す。
カーネルは `..` を親ディレクトリとして解決するため、`..` という値の EXIF
（撮影者名 Artist はカメラ本体で自由に入力できる）があると、
振り分け先が出力先ルートの外になる。
-/

namespace Imanage

/-- パス要素を 1 つ足す（カーネルの解決と同じく `..` は 1 つ上、`.` と空は何もしない） -/
def appendComponent (p : Path) (c : Name) : Path :=
  if c == ".." then p.dropLast else if c == "." || c == "" then p else p ++ [c]

def destDirOf (root : Path) (parts : List Name) : Path := parts.foldl appendComponent root

/-- `ExifReader.normalizeString` の文字置換部分（前後の空白除去は省略） -/
def normalizeChars (s : List Char) : List Char :=
  (s.filter (· != '\x00')).map (fun c => if c == '/' then '-' else if c == ' ' then '_' else c)

def normalizeString (s : String) : String :=
  let r := String.ofList (normalizeChars s.toList)
  if r.isEmpty then "Unknown" else r

/-- 反例: 撮影者名が ".."、階層が [撮影者, ペアリング(jpg)] のとき、
出力先 `/Users/u/Out` の外側 `/Users/u/jpg` へ振り分けられる -/
theorem counterexample_dotdot :
    normalizeString ".." = ".." ∧
    destDirOf ["Users", "u", "Out"] [normalizeString "..", "jpg"] = ["Users", "u", "jpg"] ∧
    isUnder ["Users", "u", "Out"] (destDirOf ["Users", "u", "Out"] [normalizeString "..", "jpg"]) = false := by
  decide

/-- 修正案: 空・"."・".." を Unknown に置き換える -/
def sanitize (c : Name) : Name := if c == "" || c == "." || c == ".." then "Unknown" else c

theorem appendComponent_sanitize (p : Path) (c : Name) :
    appendComponent p (sanitize c) = p ++ [sanitize c] := by
  unfold appendComponent sanitize
  by_cases h : (c == "" || c == "." || c == "..") = true
  · have e1 : ("Unknown" == "..") = false := by decide
    have e2 : ("Unknown" == "." || "Unknown" == "") = false := by decide
    simp only [h, ite_true, e1, e2, ite_false, Bool.false_eq_true]
  · simp only [h, ite_false, Bool.false_eq_true]
    simp only [Bool.or_eq_true, beq_iff_eq, not_or] at h
    obtain ⟨⟨h1, h2⟩, h3⟩ := h
    simp [h1, h2, h3]

theorem destDirOf_sanitize_aux :
    ∀ (parts : List Name) (root s : Path),
      ∃ s', (parts.map sanitize).foldl appendComponent (root ++ s) = root ++ s'
  | [], root, s => ⟨s, rfl⟩
  | c :: cs, root, s => by
    simp only [List.map_cons, List.foldl_cons, appendComponent_sanitize, List.append_assoc]
    exact destDirOf_sanitize_aux cs root (s ++ [sanitize c])

/-- **定理 6**: 修正版では、EXIF がどんな値でも振り分け先は出力先ルートの配下に収まる -/
theorem destDirOf_sanitize_under (root : Path) (parts : List Name) :
    isUnder root (destDirOf root (parts.map sanitize)) = true := by
  obtain ⟨s', h⟩ := destDirOf_sanitize_aux parts root []
  simp only [List.append_nil] at h
  unfold destDirOf isUnder
  rw [h, List.isPrefixOf_iff_prefix]
  exact List.prefix_append root s'

end Imanage
