import Imanage.Model

/-!
# チップ（階層フィールド）による振り分け

`PathCalculator.scanFiles` は、RAW・XMP が同名 JPG の EXIF を引き継げるよう、
EXIF を **stem（拡張子を除いたファイル名）だけをキー** にキャッシュしている。
フォルダをドロップするとサブフォルダまで再帰的に集めるため、別フォルダ・別撮影の
同名ファイル（`DSC00001` はカメラの連番が一周するたびに、機種が違っても現れる）の
EXIF を RAW が引き継ぐ。結果として RAW が別の機種・別の日付のフォルダへ振り分けられ、
JPG とのペアも離れる。メーカー・機種・日付・評価など、EXIF 由来のチップすべてに影響する。

* `counterexample_cross_folder`（decide）: 実機の再現と同じ状況の反例。
* `scanWith_local`（証明済み）: キャッシュのキーを「フォルダ＋stem」にすれば、
  どの入力でも、各ファイルが使う EXIF は **同じフォルダの同じ stem のファイル** に由来する。
* 移動先の衝突・重複ドロップ: プレビューと結果が食い違う例（decide）。
  ただし欠損は起きない（Execute.lean の定理は任意の計画について成り立つため、
  チップの組み合わせ・階層なし・ペアリングチップなしでも同じ）。
-/

namespace Imanage.Chips

inductive Kind where
  | jpg | raw | xmp
deriving Repr, DecidableEq

structure Exif where
  maker : String
  date : String
  camera : Bool      -- hasCameraExif
deriving Repr, DecidableEq

structure SFile where
  dir : Path
  stem : String
  kind : Kind
  exif : Exif        -- そのファイル自身から読める EXIF
deriving Repr, DecidableEq

/-- キャッシュ付きスキャン（`scanFiles` の本体）。`key` がキャッシュのキー。
入力は JPG → RAW → XMP の順に並べ替え済みとする。出力は (ファイル, 使う EXIF)。 -/
def scanStep {K : Type} [BEq K] (key : SFile → K) :
    List (K × Exif) × List (SFile × Exif) → SFile → List (K × Exif) × List (SFile × Exif)
  | (cache, out), f =>
    let cached := (cache.find? (fun kv => kv.1 == key f)).map Prod.snd
    match f.kind with
    | .jpg => if f.exif.camera then ((key f, f.exif) :: cache, out ++ [(f, f.exif)]) else (cache, out)
    | .raw =>
      let e := cached.getD f.exif
      (if cached.isNone then (key f, e) :: cache else cache, out ++ [(f, e)])
    | .xmp =>
      let e := cached.getD f.exif
      if e.camera then (cache, out ++ [(f, e)]) else (cache, out)

def sortByKind (fs : List SFile) : List SFile :=
  fs.filter (·.kind == .jpg) ++ fs.filter (·.kind == .raw) ++ fs.filter (·.kind == .xmp)

def scanWith {K : Type} [BEq K] (key : SFile → K) (fs : List SFile) : List (SFile × Exif) :=
  ((sortByKind fs).foldl (scanStep key) ([], [])).2

/-- 現行: stem だけがキー -/
def scanCurrent := scanWith (fun f => f.stem)
/-- 修正案: フォルダ＋stem がキー -/
def scanFixed := scanWith (fun f => (f.dir, f.stem))

/-- チップ。`pairing` は jpg/raw（ここでは種類名）を値にする -/
inductive Chip where
  | maker | date | pairing
deriving Repr, DecidableEq

def chipValue (f : SFile) (e : Exif) : Chip → String
  | .maker => e.maker
  | .date => e.date
  | .pairing => match f.kind with | .jpg => "jpg" | .raw => "raw" | .xmp => "raw"

def destOf (root : Path) (chips : List Chip) (fe : SFile × Exif) : Path :=
  root ++ chips.map (chipValue fe.1 fe.2) ++ [fe.1.stem]

/-! ## 反例: 別フォルダの同名 JPG の EXIF を RAW が引き継ぐ -/

def fuji : Exif := ⟨"FUJIFILM", "20250101", true⟩
def sony : Exif := ⟨"SONY", "20260601", true⟩
/-- フォルダ A: 2025 年に富士フイルムで撮った JPG だけ。フォルダ B: 2026 年にソニーで撮った RAW だけ -/
def dropAB : List SFile :=
  [⟨["Pics", "A"], "DSC00001", .jpg, fuji⟩, ⟨["Pics", "B"], "DSC00001", .raw, sony⟩]
def chips0 : List Chip := [.maker, .date, .pairing]

theorem counterexample_cross_folder :
    (scanCurrent dropAB).map (destOf ["OUT"] chips0) =
      [["OUT", "FUJIFILM", "20250101", "jpg", "DSC00001"],
       ["OUT", "FUJIFILM", "20250101", "raw", "DSC00001"]] := by decide

/-- 修正版ではソニーの RAW は SONY/20260601 へ -/
example : (scanFixed dropAB).map (destOf ["OUT"] chips0) =
      [["OUT", "FUJIFILM", "20250101", "jpg", "DSC00001"],
       ["OUT", "SONY", "20260601", "raw", "DSC00001"]] := by decide

/-- 同じフォルダの JPG + RAW のペアは、修正版でも従来どおり JPG の EXIF で揃う -/
example : (scanFixed [⟨["A"], "X", .raw, sony⟩, ⟨["A"], "X", .jpg, fuji⟩]).map (destOf ["OUT"] chips0) =
      [["OUT", "FUJIFILM", "20250101", "jpg", "X"], ["OUT", "FUJIFILM", "20250101", "raw", "X"]] := by
  decide

/-! ## 証明: 使う EXIF は、同じキーを持つ入力ファイルに由来する -/

/-- スキャン状態の不変条件 -/
def Inv {K : Type} (key : SFile → K) (input : List SFile)
    (st : List (K × Exif) × List (SFile × Exif)) : Prop :=
  (∀ kv ∈ st.1, ∃ g ∈ input, key g = kv.1 ∧ g.exif = kv.2) ∧
  (∀ fe ∈ st.2, fe.1 ∈ input ∧ ∃ g ∈ input, key g = key fe.1 ∧ g.exif = fe.2)

theorem cached_spec {K : Type} [BEq K] [LawfulBEq K] (key : SFile → K) (input : List SFile)
    (cache : List (K × Exif)) (f : SFile) (hf : f ∈ input)
    (hc : ∀ kv ∈ cache, ∃ g ∈ input, key g = kv.1 ∧ g.exif = kv.2) :
    ∃ g ∈ input, key g = key f ∧
      g.exif = ((cache.find? (fun kv => kv.1 == key f)).map Prod.snd).getD f.exif := by
  cases h : cache.find? (fun kv => kv.1 == key f) with
  | none => exact ⟨f, hf, rfl, rfl⟩
  | some kv =>
    have hmem := List.mem_of_find?_eq_some h
    have hk : (kv.1 == key f) = true := List.find?_some (p := fun (kv : K × Exif) => kv.1 == key f) h
    obtain ⟨g, hg, hgk, hge⟩ := hc kv hmem
    refine ⟨g, hg, ?_, ?_⟩
    · rw [hgk]; exact beq_iff_eq.mp hk
    · simpa using hge

theorem scanStep_inv {K : Type} [BEq K] [LawfulBEq K] (key : SFile → K) (input : List SFile)
    (st : List (K × Exif) × List (SFile × Exif)) (f : SFile) (hf : f ∈ input)
    (hI : Inv key input st) : Inv key input (scanStep key st f) := by
  obtain ⟨cache, out⟩ := st
  obtain ⟨hc, ho⟩ := hI
  have hcs := cached_spec key input cache f hf hc
  simp only [scanStep]
  -- 出力に 1 件足すときの共通補題
  have addOut : ∀ (e : Exif), (∃ g ∈ input, key g = key f ∧ g.exif = e) →
      ∀ fe ∈ out ++ [(f, e)], fe.1 ∈ input ∧ ∃ g ∈ input, key g = key fe.1 ∧ g.exif = fe.2 := by
    intro e he fe hfe
    rcases List.mem_append.mp hfe with h | h
    · exact ho fe h
    · simp only [List.mem_singleton] at h; subst h; exact ⟨hf, he⟩
  cases hk : f.kind with
  | jpg =>
    simp only
    split
    · refine ⟨?_, addOut f.exif ⟨f, hf, rfl, rfl⟩⟩
      intro kv hkv
      rcases List.mem_cons.mp hkv with h | h
      · subst h; exact ⟨f, hf, rfl, rfl⟩
      · exact hc kv h
    · exact ⟨hc, ho⟩
  | raw =>
    simp only
    refine ⟨?_, addOut _ hcs⟩
    split
    · intro kv hkv
      rcases List.mem_cons.mp hkv with h | h
      · subst h; exact hcs
      · exact hc kv h
    · exact hc
  | xmp =>
    simp only
    split
    · exact ⟨hc, addOut _ hcs⟩
    · exact ⟨hc, ho⟩

theorem scan_inv_aux {K : Type} [BEq K] [LawfulBEq K] (key : SFile → K) (input : List SFile) :
    ∀ (l : List SFile) (st : List (K × Exif) × List (SFile × Exif)),
      (∀ x ∈ l, x ∈ input) → Inv key input st → Inv key input (l.foldl (scanStep key) st)
  | [], _, _, h => h
  | f :: fs, st, hl, h => by
    simp only [List.foldl_cons]
    exact scan_inv_aux key input fs _ (fun x hx => hl x (List.mem_cons_of_mem _ hx))
      (scanStep_inv key input st f (hl f List.mem_cons_self) h)

/-- 一般形: どんなキーでも、使う EXIF は「同じキーを持つ入力ファイル」のもの -/
theorem scanWith_spec {K : Type} [BEq K] [LawfulBEq K] (key : SFile → K) (fs : List SFile) :
    ∀ fe ∈ scanWith key fs, fe.1 ∈ fs ∧ ∃ g ∈ fs, key g = key fe.1 ∧ g.exif = fe.2 := by
  have hsub : ∀ x ∈ sortByKind fs, x ∈ fs := by
    intro x hx
    simp only [sortByKind, List.mem_append, List.mem_filter] at hx
    rcases hx with (h | h) | h <;> exact h.1
  exact (scan_inv_aux key fs (sortByKind fs) ([], []) hsub ⟨by simp, by simp⟩).2

/-- **定理 7**: 修正版では、各ファイルが使う EXIF は必ず **同じフォルダの同じ stem** のファイル
（自分自身か、ペアの JPG/RAW）に由来する。ほかのフォルダの写真の EXIF は混ざらない。 -/
theorem scanFixed_local (fs : List SFile) :
    ∀ fe ∈ scanFixed fs, ∃ g ∈ fs, g.dir = fe.1.dir ∧ g.stem = fe.1.stem ∧ g.exif = fe.2 := by
  intro fe hfe
  obtain ⟨_, g, hg, hk, he⟩ := scanWith_spec (fun f => (f.dir, f.stem)) fs fe hfe
  simp only [Prod.mk.injEq] at hk
  exact ⟨g, hg, hk.1, hk.2, he⟩

/-! ## 実装した修正版（修正 4）: jpg/・raw/・retouch/ は親フォルダにまとめる

CLI で整理済みの `撮影/jpg/X.JPG` と `撮影/raw/X.ARW` をペアのまま扱うため、実装のキーは
「フォルダ」ではなく「グループ」（jpg/・raw/・retouch/ ならその親）と stem にした
（`PathCalculator.exifCacheKey`）。`group` を任意の関数として一般に証明する。 -/

def scanGrouped (group : Path → Path) := scanWith (fun f => (group f.dir, f.stem))

/-- **定理 7'**: グループ版では、各ファイルが使う EXIF は必ず **同じグループの同じ stem** のファイルに由来する -/
theorem scanGrouped_local (group : Path → Path) (fs : List SFile) :
    ∀ fe ∈ scanGrouped group fs,
      ∃ g ∈ fs, group g.dir = group fe.1.dir ∧ g.stem = fe.1.stem ∧ g.exif = fe.2 := by
  intro fe hfe
  obtain ⟨_, g, hg, hk, he⟩ := scanWith_spec (fun f => (group f.dir, f.stem)) fs fe hfe
  simp only [Prod.mk.injEq] at hk
  exact ⟨g, hg, hk.1, hk.2, he⟩

/-- 実装のグループ（設定の既定値 jpg・raw・retouch。実装は大文字小文字を区別しない） -/
def pairGroup (d : Path) : Path :=
  if ["jpg", "raw", "retouch"].any (fun n => d.getLast? == some n) then d.dropLast else d

/-- CLI で整理済みのペアは、別フォルダに同名の JPG があってもペアのまま -/
example : (scanGrouped pairGroup [⟨["T"], "X", .jpg, fuji⟩, ⟨["S", "jpg"], "X", .jpg, sony⟩,
    ⟨["S", "raw"], "X", .raw, ⟨"Unknown", "", false⟩⟩]).map (·.2.maker)
    = ["FUJIFILM", "SONY", "SONY"] := by decide +kernel

/-! ## プレビューと結果の食い違い（欠損はない） -/

/-- 別フォルダの同名・同チップ値の JPG 2 枚: 計画（プレビュー）では 2 件とも移動するが、
2 件目は「移動先に同名ファイル」でスキップされ、元の場所に残る -/
def fsCol : FS :=
  { files := [(["P", "A", "DSC1.JPG"], 1), (["P", "B", "DSC1.JPG"], 2)],
    dirs := [["P"], ["P", "A"], ["P", "B"], ["OUT"]], trash := [] }
def planCol : List PlannedMove :=
  [⟨["P", "A", "DSC1.JPG"], ["OUT", "20260601", "DSC1.JPG"]⟩,
   ⟨["P", "B", "DSC1.JPG"], ["OUT", "20260601", "DSC1.JPG"]⟩]
example : (execute fsCol ["OUT"] planCol).2.2.moved = 1 ∧
    (execute fsCol ["OUT"] planCol).2.2.skipped = [["P", "B", "DSC1.JPG"]] ∧
    (execute fsCol ["OUT"] planCol).1.fileAt ["P", "B", "DSC1.JPG"] = some 2 := by decide

/-- フォルダ P と、その中のサブフォルダ P/A を別々にドロップすると、同じファイルが計画に 2 回入る。
2 回目は「移動先に同名ファイル」として数えられる（実際には自分自身） -/
def planDup : List PlannedMove :=
  [⟨["P", "A", "DSC1.JPG"], ["OUT", "DSC1.JPG"]⟩, ⟨["P", "A", "DSC1.JPG"], ["OUT", "DSC1.JPG"]⟩]
example : (execute fsCol ["OUT"] planDup).2.2.moved = 1 ∧
    (execute fsCol ["OUT"] planDup).2.2.skipped = [["P", "A", "DSC1.JPG"]] := by decide

end Imanage.Chips
