import Imanage.Execute

/-!
# コピーでの振り分けと、その取り消し — 証明済み

`FileOrganizer`（`mode = .copy`）と `Journal.executeUndo` の `"copy"` のモデル。

1. `executeCopy_keeps_originals` : コピーは、元からあるファイルを 1 つも変えない・動かさない。
   増えるのは「元からある写真の複製」だけで、ゴミ箱にも何も入らない。
2. `executeCopy_WF` : 上書きは起きない（1 パス 1 ファイルが保たれる）。
3. `undoCopy_keeps_photos` : 取り消しで、どの写真もディスク上から無くならない。
   コピーの後に元の写真を消していたり、編集していたりしても成り立つ
   （ゴミ箱へ送るのは、同じ内容の元の写真が残っているコピーだけなので）。
4. `counterexample_undo_unchecked` : その確認をせずにゴミ箱へ送ると 3 は成り立たない。

実コードの「同じ内容か」は、大きさと更新日時が記録どおりかで判定する。モデルでは写真の ID の一致で表す。
-/

namespace Imanage

/-- `BTimeUtils.safeCopy`: 移動先に何かあれば何もしない。なければ同じ写真を足す -/
def copyItem (fs : FS) (src dst : Path) : Option FS :=
  match fs.fileAt src with
  | none => none
  | some x =>
    if !fs.present dst && fs.isDir dst.dropLast then
      some { fs with files := fs.files ++ [(dst, x)] }
    else none

/-- 1 件分: 移動先のフォルダを作ってコピーする。記録は (元, コピー) の組 -/
def copyStep (st : FS × List (Path × Path)) (m : PlannedMove) : FS × List (Path × Path) :=
  match createDirectory st.1 m.destination.dropLast with
  | none => st
  | some fs1 =>
    match copyItem fs1 m.source m.destination with
    | none => (fs1, st.2)
    | some fs2 => (fs2, st.2 ++ [(m.source, m.destination)])

def executeCopy (fs : FS) (plan : List PlannedMove) : FS × List (Path × Path) :=
  plan.foldl copyStep (fs, [])

theorem mem_of_fileAt {fs : FS} {p : Path} {x : Photo} (h : fs.fileAt p = some x) :
    (p, x) ∈ fs.files := by
  unfold FS.fileAt at h
  rw [Option.map_eq_some_iff] at h
  obtain ⟨e, he, rfl⟩ := h
  have h1 := List.find?_some he
  have h2 := List.mem_of_find?_eq_some he
  simp only [beq_iff_eq] at h1
  subst h1
  exact h2

/-- `fs'` は `fs` に複製を足しただけ -/
def OnlyAddsCopies (fs fs' : FS) : Prop :=
  fs'.trash = fs.trash ∧
    ∃ extra, fs'.files = fs.files ++ extra ∧ ∀ e ∈ extra, e.2 ∈ fs.photos

theorem OnlyAddsCopies.trans {a b c : FS} (h1 : OnlyAddsCopies a b) (h2 : OnlyAddsCopies b c) :
    OnlyAddsCopies a c := by
  obtain ⟨t1, e1, f1, p1⟩ := h1
  obtain ⟨t2, e2, f2, p2⟩ := h2
  refine ⟨t2.trans t1, e1 ++ e2, by rw [f2, f1, List.append_assoc], ?_⟩
  intro e he
  rcases List.mem_append.mp he with h | h
  · exact p1 e h
  · have := p2 e h
    simp only [FS.photos, f1, List.map_append, List.mem_append, List.mem_map] at this
    rcases this with h | ⟨e', he', heq⟩
    · simpa [FS.photos] using h
    · rw [← heq]; exact p1 e' he'

theorem copyItem_adds {fs fs' : FS} {s d : Path} (h : copyItem fs s d = some fs') :
    OnlyAddsCopies fs fs' := by
  unfold copyItem at h
  split at h
  · cases h
  · rename_i x hx
    split at h
    · cases h
      refine ⟨rfl, [(d, x)], rfl, ?_⟩
      intro e he
      simp only [List.mem_singleton] at he
      subst he
      exact List.mem_map.mpr ⟨(s, x), mem_of_fileAt hx, rfl⟩
    · cases h

theorem copyItem_WF {fs fs' : FS} {s d : Path} (hwf : fs.WF) (h : copyItem fs s d = some fs') :
    fs'.WF := by
  unfold copyItem at h
  split at h
  · cases h
  · split at h
    · rename_i hc
      cases h
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at hc
      have hnf : d ∉ fs.files.map Prod.fst := by
        intro hm
        have : fs.isFile d = true := by
          unfold FS.isFile
          rw [List.mem_map] at hm
          obtain ⟨e, he, rfl⟩ := hm
          exact List.any_eq_true.mpr ⟨e, he, by simp⟩
        simp [FS.present, this] at hc
      unfold FS.WF at *
      simp only [List.map_append, List.map_cons, List.map_nil]
      rw [List.nodup_append]
      refine ⟨hwf, by simp, ?_⟩
      intro a ha b hb
      simp only [List.mem_singleton] at hb
      subst hb
      intro hab
      exact hnf (hab ▸ ha)
    · cases h

theorem copyStep_inv (st : FS × List (Path × Path)) (m : PlannedMove) :
    OnlyAddsCopies st.1 (copyStep st m).1 ∧ (st.1.WF → (copyStep st m).1.WF) := by
  have hrefl : ∀ {a b : FS}, b.files = a.files → b.trash = a.trash → OnlyAddsCopies a b :=
    fun hf ht => ⟨ht, [], by simp [hf], by simp⟩
  unfold copyStep
  split
  · exact ⟨hrefl rfl rfl, id⟩
  · rename_i fs1 h1
    obtain ⟨hf, ht⟩ := createDirectory_files h1
    have hwf1 : st.1.WF → fs1.WF := by intro h; unfold FS.WF at *; rw [hf]; exact h
    split
    · exact ⟨hrefl hf ht, hwf1⟩
    · rename_i fs2 h2
      exact ⟨(hrefl hf ht).trans (copyItem_adds h2), fun h => copyItem_WF (hwf1 h) h2⟩

theorem executeCopy_inv : ∀ (plan : List PlannedMove) (st : FS × List (Path × Path)),
    OnlyAddsCopies st.1 (plan.foldl copyStep st).1 ∧
      (st.1.WF → (plan.foldl copyStep st).1.WF)
  | [], _ => ⟨⟨rfl, [], by simp, by simp⟩, id⟩
  | m :: rest, st => by
    have h1 := copyStep_inv st m
    have h2 := executeCopy_inv rest (copyStep st m)
    exact ⟨h1.1.trans h2.1, fun h => h2.2 (h1.2 h)⟩

/-- コピーは元からあるファイルを変えない。増えるのは元からある写真の複製だけ -/
theorem executeCopy_keeps_originals (fs : FS) (plan : List PlannedMove) :
    OnlyAddsCopies fs (executeCopy fs plan).1 :=
  (executeCopy_inv plan (fs, [])).1

theorem executeCopy_WF (fs : FS) (plan : List PlannedMove) (h : fs.WF) :
    (executeCopy fs plan).1.WF :=
  (executeCopy_inv plan (fs, [])).2 h

/-! ## 取り消し -/

/-- `"copy"` の取り消し 1 件分: 同じ内容の元の写真が別の場所に残っているときだけ、コピーをゴミ箱へ -/
def undoCopyStep (fs : FS) (r : Path × Path) : FS :=
  match fs.fileAt r.1, fs.fileAt r.2 with
  | some x, some y =>
    if x = y ∧ r.1 ≠ r.2 then
      { fs with files := fs.files.filter (fun e => e.1 != r.2), trash := fs.trash ++ [y] }
    else fs
  | _, _ => fs

def undoCopy (fs : FS) (j : List (Path × Path)) : FS := j.reverse.foldl undoCopyStep fs

theorem unique_photo {l : List (Path × Photo)} (hnd : (l.map Prod.fst).Nodup) {p : Path}
    {x y : Photo} (hx : (p, x) ∈ l) (hy : (p, y) ∈ l) : x = y := by
  induction l with
  | nil => cases hx
  | cons a l ih =>
    simp only [List.map_cons, List.nodup_cons, List.mem_map, not_exists, not_and] at hnd
    rcases List.mem_cons.mp hx with h1 | h1 <;> rcases List.mem_cons.mp hy with h2 | h2
    · exact (Prod.mk.inj (h1.trans h2.symm)).2
    · exact absurd (by rw [← h1]) (hnd.1 _ h2)
    · exact absurd (by rw [← h2]) (hnd.1 _ h1)
    · exact ih hnd.2 h1 h2

theorem undoCopyStep_inv (fs : FS) (r : Path × Path) (hwf : fs.WF) :
    (undoCopyStep fs r).WF ∧ ∀ x ∈ fs.photos, x ∈ (undoCopyStep fs r).photos := by
  unfold undoCopyStep
  split
  · rename_i x y hx hy
    split
    · rename_i hc
      obtain ⟨rfl, hne⟩ := hc
      refine ⟨?_, ?_⟩
      · unfold FS.WF at *
        exact List.Nodup.sublist (List.filter_sublist.map Prod.fst) hwf
      · intro z hz
        obtain ⟨⟨p, w⟩, he, rfl⟩ := List.mem_map.mp hz
        by_cases hp : p = r.2
        · subst hp
          have : w = x := unique_photo hwf he (mem_of_fileAt hy)
          subst this
          exact List.mem_map.mpr ⟨(r.1, w), List.mem_filter.mpr ⟨mem_of_fileAt hx, by simpa using hne⟩, rfl⟩
        · exact List.mem_map.mpr ⟨(p, w), List.mem_filter.mpr ⟨he, by simpa using hp⟩, rfl⟩
    · exact ⟨hwf, fun _ h => h⟩
  · exact ⟨hwf, fun _ h => h⟩

/-- 取り消しの時点でディスク上にある写真は、取り消した後も（どこかに）ディスク上にある。
`fs` は任意なので、コピーの後に何が起きていても成り立つ -/
theorem undoCopy_keeps_photos (fs : FS) (j : List (Path × Path)) (hwf : fs.WF) :
    ∀ x ∈ fs.photos, x ∈ (undoCopy fs j).photos := by
  unfold undoCopy
  generalize j.reverse = l
  induction l generalizing fs with
  | nil => exact fun _ h => h
  | cons r rest ih =>
    have h := undoCopyStep_inv fs r hwf
    exact fun x hx => ih _ h.1 x (h.2 x hx)

/-- 確認せずにコピーをゴミ箱へ送る版 -/
def undoCopyUnchecked (fs : FS) (j : List (Path × Path)) : FS :=
  j.reverse.foldl (fun fs r => trashItem fs r.2) fs

def fsCopied : FS :=
  (executeCopy { files := [(["S", "a.jpg"], 1)], dirs := [["S"], ["D"]], trash := [] }
    [⟨["S", "a.jpg"], ["D", "2026", "a.jpg"]⟩]).1
/-- コピーの後、元の写真を片付けた状態（SD カードの初期化など） -/
def fsOriginalGone : FS := { fsCopied with files := fsCopied.files.filter (fun e => e.1 != ["S", "a.jpg"]) }

/-- 最後の 1 枚がゴミ箱へ送られる。確認する版では残る -/
theorem counterexample_undo_unchecked :
    (undoCopyUnchecked fsOriginalGone [(["S", "a.jpg"], ["D", "2026", "a.jpg"])]).photos = [] ∧
    (undoCopy fsOriginalGone [(["S", "a.jpg"], ["D", "2026", "a.jpg"])]).photos = [1] := by
  decide

/-- コピーして取り消すと、ファイルは元どおり -/
theorem example_roundtrip :
    (undoCopy fsCopied [(["S", "a.jpg"], ["D", "2026", "a.jpg"])]).files = [(["S", "a.jpg"], 1)] := by
  decide

end Imanage
