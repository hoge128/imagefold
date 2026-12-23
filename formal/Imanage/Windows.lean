import Imanage.PathSafety

/-!
# Windows のパス名（`winui/Imanage.Core/FolderName.cs`）

PathSafety.lean の「振り分け先は出力先の外へ出ない」は、危ない名前が空・"."・".."・"/" だけという
macOS の前提で成り立つ。Windows では次のことが起き、Mac 版の `sanitize` では足りない
（Windows 11・NTFS・.NET で確かめた。反例は `counterexample_*`）。

* "\\" は区切り、":" はドライブや代替データストリーム。`Path.Combine` でつなぐと出力先の外を指しうる。
* `NUL`・`COM1` などは、拡張子が付いていても装置を指すことがある。
* 末尾の "." と空白は取り除かれ、別の名前になる（"SONY." は "SONY" と同じフォルダ）。

ここでは名前を文字の列として扱う。

* **定理 W1**（`winSanitize_safe`）: `winSanitize` の結果は、どんな値でも Windows でそのまま 1 つのフォルダ名になる。
* **定理 W2**（`winDestDir_sanitize`）: 行き先は「出力先 ++ 無害化した名前の列」に一致する。
  つまり出力先の外へ出ず（`winDestDir_under`）、プレビューとも一致する。
* **定理 W3**（`winSanitize_idempotent`）: 2 回通しても変わらない（読み取り時と計画時の両方で通すため）。

モデル外: 名前の長さの上限、8.3 形式の短い名前、大文字小文字の同一視（Fold.lean で扱う）。
-/

namespace Imanage.Win

abbrev Chars := List Char

/-- フォルダ名に使えない文字（制御文字を含む） -/
def isBad (c : Char) : Bool :=
  c.toNat < 32 || ['<', '>', ':', '"', '/', '\\', '|', '?', '*'].contains c

def reservedNames : List Chars :=
  (["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"].map String.toList) ++
  ("0123456789¹²³".toList.flatMap fun d => [['C', 'O', 'M', d], ['L', 'P', 'T', d]])

/-- 最初の "." より前 -/
def stem (s : Chars) : Chars := s.takeWhile (· != '.')
def afterStem (s : Chars) : Chars := s.dropWhile (· != '.')

/-- 装置の名前か。大文字小文字と、拡張子（最初の "." 以降）は関係ない -/
def isReserved (s : Chars) : Bool := reservedNames.contains ((stem s).map Char.toUpper)

/-- 末尾から、条件に合う文字を取り除く -/
def stripEnd (p : Char → Bool) (s : Chars) : Chars := (s.reverse.dropWhile p).reverse

/-- Windows の名前の解決: 要素を 1 つつなぐ。1 つの名前として扱われないものは `none`
（どこを指すか分からない。出力先の外かもしれない） -/
def winAppend (p : List Chars) (c : Chars) : Option (List Chars) :=
  if c.any isBad || isReserved c then none
  else if c == ['.', '.'] then some p.dropLast
  else
    let t := stripEnd (fun x => x == '.' || x == ' ') c
    if t.isEmpty then some p else some (p ++ [t])

def winDestDir (root : List Chars) (parts : List Chars) : Option (List Chars) :=
  parts.foldlM winAppend root

/-! ## 無害化 -/

def mapChar (c : Char) : Char := if c == ' ' then '_' else if isBad c then '-' else c

def isBlank (c : Char) : Bool := c == ' ' || c == '\t'

/-- 前後の空白を除き、NUL 文字を除き、文字を置き換え、末尾の "." を除く -/
def cleaned (s : Chars) : Chars :=
  stripEnd (· == '.') (((stripEnd isBlank (s.dropWhile isBlank)).filter (· != '\x00')).map mapChar)

def guardReserved (s : Chars) : Chars := if isReserved s then stem s ++ '_' :: afterStem s else s

/-- `FolderName.Sanitize` -/
def winSanitize (s : Chars) : Chars :=
  if (cleaned s).isEmpty then "Unknown".toList else guardReserved (cleaned s)

/-! ## 反例: Mac 版の無害化（"/" と "."・".." だけを扱う）では足りない -/

def macSanitize (s : String) : Chars := (sanitize (normalizeString s)).toList

theorem counterexample_backslash : winAppend [] (macSanitize "..\\Evil") = none := by decide +kernel
theorem counterexample_drive : winAppend [] (macSanitize "C:\\Users") = none := by decide +kernel
theorem counterexample_device : winAppend [] (macSanitize "nul.txt") = none := by decide +kernel

/-- "SONY." と "SONY" は同じフォルダになる（プレビューでは別のフォルダに見える） -/
theorem counterexample_trailing_dot :
    macSanitize "SONY." ≠ macSanitize "SONY" ∧
    winAppend [] (macSanitize "SONY.") = winAppend [] (macSanitize "SONY") := by decide +kernel

/-- "..." は消え、出力先そのものになる -/
theorem counterexample_dots : winAppend [] (macSanitize "...") = some [] := by decide +kernel

/-! ## 証明 -/

theorem mapChar_ok (c : Char) : isBad (mapChar c) = false ∧ mapChar c ≠ ' ' := by
  unfold mapChar
  by_cases h1 : c = ' '
  · subst h1; decide
  · by_cases h2 : isBad c = true
    · simp [h1, h2]; decide
    · simp [h1, h2]

theorem stripEnd_mem {p : Char → Bool} {s : Chars} {x : Char} (h : x ∈ stripEnd p s) : x ∈ s := by
  unfold stripEnd at h
  rw [List.mem_reverse] at h
  exact List.mem_reverse.mp ((List.dropWhile_sublist p).subset h)

/-- 使える文字だけか（空白も含まない） -/
def Clean (s : Chars) : Prop := ∀ x ∈ s, isBad x = false ∧ x ≠ ' '

theorem cleaned_clean (s : Chars) : Clean (cleaned s) := by
  intro x hx
  have := stripEnd_mem hx
  rw [List.mem_map] at this
  obtain ⟨y, _, rfl⟩ := this
  exact mapChar_ok y

/-- 末尾の文字が条件に合わない -/
def EndsOk (s : Chars) : Prop := ∀ x, s.getLast? = some x → x ≠ '.'

theorem dropWhile_head {p : Char → Bool} : ∀ (l : Chars) (x : Char), (l.dropWhile p).head? = some x → p x = false
  | [], _, h => by simp at h
  | a :: l, x, h => by
    rw [List.dropWhile_cons] at h
    by_cases ha : p a = true
    · rw [ite_eq_left ha] at h; exact dropWhile_head l x h
    · rw [ite_eq_right ha] at h; simp at h; subst h; simpa using ha

theorem cleaned_ends (s : Chars) : EndsOk (cleaned s) := by
  intro x hx
  unfold cleaned stripEnd at hx
  rw [List.getLast?_reverse] at hx
  have := dropWhile_head _ _ hx
  simpa using this

theorem stem_append (s : Chars) : stem s ++ afterStem s = s := List.takeWhile_append_dropWhile

theorem stem_no_dot (s : Chars) : ∀ x ∈ stem s, (x != '.') = true := by
  intro x hx
  unfold stem at hx
  induction s with
  | nil => simp at hx
  | cons a l ih =>
    rw [List.takeWhile_cons] at hx
    by_cases ha : (a != '.') = true
    · rw [ite_eq_left ha] at hx
      rcases List.mem_cons.mp hx with rfl | h
      · exact ha
      · exact ih h
    · rw [ite_eq_right ha] at hx; simp at hx

/-- "_" を足した名前の stem は、元の stem に "_" を足したもの -/
theorem stem_guarded (s : Chars) : stem (stem s ++ '_' :: afterStem s) = stem s ++ ['_'] := by
  have h1 : stem (stem s ++ '_' :: afterStem s) = stem s ++ stem ('_' :: afterStem s) :=
    List.takeWhile_append_of_pos (stem_no_dot s)
  rw [h1]
  congr 1
  have h2 : stem (afterStem s) = [] := by
    cases h : afterStem s with
    | nil => rfl
    | cons a l =>
      have := dropWhile_head (p := (· != '.')) s a (by unfold afterStem at h; rw [h]; rfl)
      unfold stem; rw [List.takeWhile_cons, ite_eq_right (by simp [this])]
  unfold stem at h2 ⊢
  rw [List.takeWhile_cons, ite_eq_left (by decide), h2]

/-- 装置の名前に "_" で終わるものは無い -/
theorem reserved_no_underscore : ∀ r ∈ reservedNames, r.getLast? ≠ some '_' := by decide +kernel

theorem guarded_not_reserved (s : Chars) : isReserved (stem s ++ '_' :: afterStem s) = false := by
  unfold isReserved
  rw [stem_guarded]
  apply Bool.eq_false_iff.mpr
  intro h
  rw [List.contains_iff_mem] at h
  apply reserved_no_underscore _ h
  rw [List.map_append, List.map_cons, List.map_nil, List.getLast?_concat]
  decide

theorem guardReserved_clean {s : Chars} (h : Clean s) : Clean (guardReserved s) := by
  unfold guardReserved
  split
  · intro x hx
    rcases List.mem_append.mp hx with h1 | h1
    · exact h x (by rw [← stem_append s]; exact List.mem_append_left _ h1)
    · rcases List.mem_cons.mp h1 with rfl | h2
      · decide
      · exact h x (by rw [← stem_append s]; exact List.mem_append_right _ h2)
  · exact h

theorem guardReserved_ends {s : Chars} (h : EndsOk s) : EndsOk (guardReserved s) := by
  unfold guardReserved
  split
  · intro x hx
    cases ha : afterStem s with
    | nil =>
      rw [ha, List.getLast?_concat] at hx
      simp at hx; subst hx; decide
    | cons a l =>
      apply h x
      rw [← stem_append s, ha]
      rw [ha] at hx
      simpa [List.getLast?_append, List.getLast?_cons_cons] using hx
  · exact h

theorem guardReserved_ne_nil {s : Chars} (h : s ≠ []) : guardReserved s ≠ [] := by
  unfold guardReserved; split <;> simp [h]

theorem guardReserved_not_reserved (s : Chars) : isReserved (guardReserved s) = false := by
  unfold guardReserved
  split
  · exact guarded_not_reserved s
  · simpa using ‹¬isReserved s = true›

/-- **定理 W1**: 使えない文字が無く、装置の名前でなく、空でなく、末尾が "." でも空白でもない -/
theorem winSanitize_safe (s : Chars) :
    Clean (winSanitize s) ∧ isReserved (winSanitize s) = false ∧
    winSanitize s ≠ [] ∧ EndsOk (winSanitize s) := by
  unfold winSanitize
  split
  · refine ⟨?_, by decide +kernel, by decide, ?_⟩
    · unfold Clean; decide
    · intro x hx; have : x = 'n' := by simpa using hx.symm
      subst this; decide
  · next h =>
    have h0 : cleaned s ≠ [] := by simpa using h
    exact ⟨guardReserved_clean (cleaned_clean s), guardReserved_not_reserved _,
      guardReserved_ne_nil h0, guardReserved_ends (cleaned_ends s)⟩

/-- 末尾の文字が条件に合わなければ、stripEnd は何もしない -/
theorem stripEnd_id {p : Char → Bool} {s : Chars} (h : ∀ x, s.getLast? = some x → p x = false) :
    stripEnd p s = s := by
  unfold stripEnd
  cases hr : s.reverse with
  | nil => simpa using hr.symm
  | cons a l =>
    have ha : p a = false := h a (by rw [← List.head?_reverse, hr]; rfl)
    rw [List.dropWhile_cons, ite_eq_right (by simp [ha]), ← hr, List.reverse_reverse]

theorem winAppend_sanitize (p : List Chars) (s : Chars) :
    winAppend p (winSanitize s) = some (p ++ [winSanitize s]) := by
  obtain ⟨hc, hr, hn, he⟩ := winSanitize_safe s
  generalize winSanitize s = t at *
  have h1 : t.any isBad = false := by
    rw [List.any_eq_false]; intro x hx; simp [(hc x hx).1]
  have h2 : (t == ['.', '.']) = false := by
    rw [beq_eq_false_iff_ne]; rintro rfl; exact he '.' rfl rfl
  have h3 : stripEnd (fun x => x == '.' || x == ' ') t = t := by
    apply stripEnd_id
    intro x hx
    have a := he x hx
    have b := (hc x (List.mem_of_getLast? hx)).2
    simp [a, b]
  unfold winAppend
  simp [h1, hr, h2, h3, hn]

/-- **定理 W2**: 行き先は、出力先に無害化した名前をそのまま並べたもの -/
theorem winDestDir_sanitize (root parts : List Chars) :
    winDestDir root (parts.map winSanitize) = some (root ++ parts.map winSanitize) := by
  unfold winDestDir
  induction parts generalizing root with
  | nil => simp
  | cons c cs ih =>
    rw [List.map_cons, List.foldlM_cons, winAppend_sanitize]
    show List.foldlM winAppend (root ++ [winSanitize c]) (cs.map winSanitize) = _
    rw [ih]; simp

/-- 出力先の外へは出ない -/
theorem winDestDir_under (root parts : List Chars) :
    ∃ d, winDestDir root (parts.map winSanitize) = some d ∧ root <+: d :=
  ⟨_, winDestDir_sanitize root parts, List.prefix_append _ _⟩

theorem mapChar_id {c : Char} (h : isBad c = false ∧ c ≠ ' ') : mapChar c = c := by
  unfold mapChar; simp [h.1, h.2]

/-- 既に安全な名前は変えない -/
theorem winSanitize_id {t : Chars} (hc : Clean t) (hr : isReserved t = false) (hn : t ≠ []) (he : EndsOk t) :
    winSanitize t = t := by
  have blank : ∀ x ∈ t, isBlank x = false := by
    intro x hx
    obtain ⟨a, b⟩ := hc x hx
    have : x ≠ '\t' := by rintro rfl; revert a; decide
    simp [isBlank, b, this]
  have e1 : t.dropWhile isBlank = t := by
    cases t with
    | nil => rfl
    | cons a l => rw [List.dropWhile_cons, ite_eq_right (by simp [blank a])]
  have e2 : stripEnd isBlank t = t := stripEnd_id fun x hx => blank x (List.mem_of_getLast? hx)
  have e3 : t.filter (· != '\x00') = t := by
    rw [List.filter_eq_self]; intro x hx
    have : x ≠ '\x00' := by rintro rfl; have := (hc _ hx).1; revert this; decide
    simpa using this
  have e4 : t.map mapChar = t := by
    conv => rhs; rw [← List.map_id t]
    exact List.map_congr_left fun x hx => mapChar_id (hc x hx)
  have e5 : stripEnd (· == '.') t = t := stripEnd_id fun x hx => by simpa using he x hx
  have e : cleaned t = t := by unfold cleaned; rw [e1, e2, e3, e4, e5]
  unfold winSanitize guardReserved
  rw [e]; simp [hn, hr]

/-- **定理 W3**: 2 回通しても変わらない -/
theorem winSanitize_idempotent (s : Chars) : winSanitize (winSanitize s) = winSanitize s := by
  obtain ⟨hc, hr, hn, he⟩ := winSanitize_safe s
  exact winSanitize_id hc hr hn he

end Imanage.Win
