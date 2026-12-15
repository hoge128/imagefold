import Imanage.Model

/-!
# 振り分け実行（execute）の安全性 — 証明済み

`FileOrganizer.execute` について、どんな計画（`plan`）でも次が成り立つことを証明する。

1. `execute_photos` : 実行の前後で写真の一覧（重複込み）は完全に一致する
   （欠損も複製もない）。
2. `execute_trash`  : 実行はゴミ箱に何も入れない。
3. `execute_WF`     : 1 パス 1 ファイルの整合性が保たれる（＝上書きが起きない）。

計画の中に「同じ移動先が 2 つ」「ある移動の移動先が別の移動の移動元」などが
混じっていても成り立つ。
-/

namespace Imanage

theorem rename_snd (s d : Path) (e : Path × Photo) : (rename s d e).2 = e.2 := by
  unfold rename; split <;> rfl

theorem moveItem_photos {fs fs' : FS} {s d : Path} (h : moveItem fs s d = some fs') :
    fs'.photos = fs.photos ∧ fs'.trash = fs.trash := by
  unfold moveItem at h
  split at h
  · cases h
    refine ⟨?_, rfl⟩
    simp only [FS.photos, List.map_map]
    apply List.map_congr_left
    intro e _
    simp [rename_snd]
  · cases h

theorem createDirectory_files {fs fs' : FS} {d : Path} (h : createDirectory fs d = some fs') :
    fs'.files = fs.files ∧ fs'.trash = fs.trash := by
  unfold createDirectory at h
  split at h
  · cases h
  · cases h; exact ⟨rfl, rfl⟩

/-- 鍵となる補題: 重複のないパス一覧で、まだ無いパス `d` へ付け替えても重複は生じない -/
theorem nodup_map_rename (s d : Path) :
    ∀ (l : List Path), l.Nodup → d ∉ l →
      (l.map (fun k => if k == s then d else k)).Nodup
  | [], _, _ => List.nodup_nil
  | a :: l, hnd, hd => by
    rw [List.nodup_cons] at hnd
    have hd' : d ∉ l := fun h => hd (List.mem_cons_of_mem _ h)
    have ha : a ≠ d := fun h => hd (h ▸ List.mem_cons_self)
    simp only [List.map_cons]
    rw [List.nodup_cons]
    refine ⟨?_, nodup_map_rename s d l hnd.2 hd'⟩
    intro hmem
    rw [List.mem_map] at hmem
    obtain ⟨k, hk, hfk⟩ := hmem
    by_cases has : a = s
    · subst has
      by_cases hks : k = a
      · subst hks; exact hnd.1 hk
      · simp [hks] at hfk; subst hfk; exact hd' hk
    · by_cases hks : k = s
      · subst hks; simp [has] at hfk; exact ha hfk.symm
      · simp [hks, has] at hfk; subst hfk; exact hnd.1 hk

theorem moveItem_WF {fs fs' : FS} {s d : Path} (hwf : fs.WF) (h : moveItem fs s d = some fs') :
    fs'.WF := by
  unfold moveItem at h
  split at h
  · rename_i hc
    cases h
    unfold FS.WF at *
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hc
    have hnf : d ∉ fs.files.map Prod.fst := by
      intro hm
      have : fs.isFile d = true := by
        unfold FS.isFile
        rw [List.mem_map] at hm
        obtain ⟨e, he, rfl⟩ := hm
        exact List.any_eq_true.mpr ⟨e, he, by simp⟩
      simp [FS.present, this] at hc
    have key : (fs.files.map (rename s d)).map Prod.fst
        = (fs.files.map Prod.fst).map (fun k => if k == s then d else k) := by
      simp only [List.map_map]
      apply List.map_congr_left
      intro e _
      simp only [Function.comp, rename]
      split <;> rfl
    rw [key]
    exact nodup_map_rename s d _ hwf hnf
  · cases h

/-- 実行 1 ステップの不変条件 -/
theorem execStep_inv (root : Path) (st : FS × List Action × ExecResult) (m : PlannedMove) :
    (execStep root st m).1.photos = st.1.photos ∧
    (execStep root st m).1.trash = st.1.trash ∧
    (st.1.WF → (execStep root st m).1.WF) := by
  obtain ⟨fs, j, r⟩ := st
  simp only [execStep]
  split
  · exact ⟨rfl, rfl, id⟩
  · rename_i fs1 hc
    have ⟨hf, ht⟩ := createDirectory_files hc
    have hp1 : fs1.photos = fs.photos := by simp [FS.photos, hf]
    have hw1 : fs.WF → fs1.WF := by simp [FS.WF, hf]
    split
    · rename_i fs2 hm
      unfold safeMove at hm
      split at hm
      · cases hm
      · split at hm
        · rename_i fs3 hmi
          cases hm
          have ⟨hp, ht'⟩ := moveItem_photos hmi
          exact ⟨hp.trans hp1, ht'.trans ht, fun w => moveItem_WF (hw1 w) hmi⟩
        · cases hm
    · exact ⟨hp1, ht, hw1⟩
    · exact ⟨hp1, ht, hw1⟩

theorem execute_inv_aux (root : Path) :
    ∀ (plan : List PlannedMove) (st : FS × List Action × ExecResult),
      (plan.foldl (execStep root) st).1.photos = st.1.photos ∧
      (plan.foldl (execStep root) st).1.trash = st.1.trash ∧
      (st.1.WF → (plan.foldl (execStep root) st).1.WF)
  | [], _ => ⟨rfl, rfl, id⟩
  | m :: ms, st => by
    simp only [List.foldl_cons]
    have ⟨a1, a2, a3⟩ := execStep_inv root st m
    have ⟨b1, b2, b3⟩ := execute_inv_aux root ms (execStep root st m)
    exact ⟨b1.trans a1, b2.trans a2, fun w => b3 (a3 w)⟩

/-- **定理 1**: 振り分け実行の前後で、写真の一覧（重複込み）は完全に一致する -/
theorem execute_photos (fs : FS) (root : Path) (plan : List PlannedMove) :
    (execute fs root plan).1.photos = fs.photos :=
  (execute_inv_aux root plan (fs, [], {})).1

/-- **定理 2**: 振り分け実行はゴミ箱に何も入れない -/
theorem execute_trash (fs : FS) (root : Path) (plan : List PlannedMove) :
    (execute fs root plan).1.trash = fs.trash :=
  (execute_inv_aux root plan (fs, [], {})).2.1

/-- **定理 3**: 1 パス 1 ファイルが保たれる（上書きによる欠損が起きない） -/
theorem execute_WF (fs : FS) (root : Path) (plan : List PlannedMove) (h : fs.WF) :
    (execute fs root plan).1.WF :=
  (execute_inv_aux root plan (fs, [], {})).2.2 h

/-- 系: 実行前にあった写真は、実行後もファイルシステム上のどこかに必ずある -/
theorem execute_no_loss (fs : FS) (root : Path) (plan : List PlannedMove) (x : Photo)
    (h : x ∈ fs.photos) : x ∈ (execute fs root plan).1.photos := by
  rw [execute_photos]; exact h

end Imanage
