import Imanage.Execute
import Imanage.PathSafety
import Imanage.Undo

/-!
# 出力先が複数ある振り分け（「ドロップ元と同じ場所」に 2 つ以上の入力）

以前は、複数の入力をすべて最初の入力の出力先へまとめていた。今は入力ごとに自分のフォルダを
出力先にする（`OrganizePlan.sections`、`PathCalculator.buildPlan(from:)`）。
`FileOrganizer.execute` は、移動ごとにその移動が属する出力先のルートを使う。

* `executeMulti_photos` / `executeMulti_trash` / `executeMulti_WF` : 出力先がいくつあっても、
  写真の一覧は変わらず、ゴミ箱へは何も入らず、上書きも起きない。
* `executeMulti_single` : 出力先が 1 つなら、これまでの `execute` と同じ。
* `planMulti_under_own_root` : どの移動先も、その入力自身の出力先の中にある。
* `dedup_sources_nodup` : 入力が重なっていても（`A` と `A/sub`）、同じファイルは 1 回しか動かさない。
* `undo_executeMulti_conserves` / `undoFixed_executeMulti_trash` : 取り消しの定理もそのまま成り立つ。
-/

namespace Imanage

/-- 移動ごとに出力先のルートを持つ実行（`FileOrganizer.execute` の `steps`） -/
def executeMulti (fs : FS) (plan : List (Path × PlannedMove)) : FS × List Action × ExecResult :=
  plan.foldl (fun st rm => execStep rm.1 st rm.2) (fs, [], {})

theorem executeMulti_inv_aux :
    ∀ (plan : List (Path × PlannedMove)) (st : FS × List Action × ExecResult),
      (plan.foldl (fun st rm => execStep rm.1 st rm.2) st).1.photos = st.1.photos ∧
      (plan.foldl (fun st rm => execStep rm.1 st rm.2) st).1.trash = st.1.trash ∧
      (st.1.WF → (plan.foldl (fun st rm => execStep rm.1 st rm.2) st).1.WF)
  | [], _ => ⟨rfl, rfl, id⟩
  | rm :: ms, st => by
    simp only [List.foldl_cons]
    have ⟨a1, a2, a3⟩ := execStep_inv rm.1 st rm.2
    have ⟨b1, b2, b3⟩ := executeMulti_inv_aux ms (execStep rm.1 st rm.2)
    exact ⟨b1.trans a1, b2.trans a2, fun w => b3 (a3 w)⟩

/-- **定理 M1**: 出力先がいくつあっても、実行の前後で写真の一覧（重複込み）は一致する -/
theorem executeMulti_photos (fs : FS) (plan : List (Path × PlannedMove)) :
    (executeMulti fs plan).1.photos = fs.photos :=
  (executeMulti_inv_aux plan (fs, [], {})).1

/-- **定理 M2**: 実行はゴミ箱に何も入れない -/
theorem executeMulti_trash (fs : FS) (plan : List (Path × PlannedMove)) :
    (executeMulti fs plan).1.trash = fs.trash :=
  (executeMulti_inv_aux plan (fs, [], {})).2.1

/-- **定理 M3**: 1 パス 1 ファイルが保たれる（上書きが起きない） -/
theorem executeMulti_WF (fs : FS) (plan : List (Path × PlannedMove)) (h : fs.WF) :
    (executeMulti fs plan).1.WF :=
  (executeMulti_inv_aux plan (fs, [], {})).2.2 h

/-- 出力先が 1 つなら、これまでの `execute` と同じ -/
theorem executeMulti_single (fs : FS) (root : Path) (plan : List PlannedMove) :
    executeMulti fs (plan.map (fun m => (root, m))) = execute fs root plan := by
  simp only [executeMulti, execute, List.foldl_map]

/-- スキャン済みの 1 枚: 移動元、階層の値、ファイル名 -/
structure Scanned where
  source : Path
  vals : List Name
  name : Name

/-- `PathCalculator.buildPlan(from:)`（重複を除く前）: 入力ごとに自分の出力先へ -/
def planMulti (inputs : List (Path × List Scanned)) : List (Path × PlannedMove) :=
  inputs.flatMap fun i => i.2.map fun s =>
    (i.1, ⟨s.source, destDirOf i.1 (s.vals.map sanitize) ++ [s.name]⟩)

/-- **定理 M4**: どの移動先も、その入力自身の出力先の中にある -/
theorem planMulti_under_own_root (inputs : List (Path × List Scanned)) :
    ∀ rm ∈ planMulti inputs, isUnder rm.1 rm.2.destination = true := by
  intro rm h
  simp only [planMulti, List.mem_flatMap, List.mem_map] at h
  obtain ⟨i, _, s, _, rfl⟩ := h
  have hu := destDirOf_sanitize_under i.1 s.vals
  simp only [isUnder, List.isPrefixOf_iff_prefix] at hu ⊢
  exact hu.trans (List.prefix_append _ _)

/-- 重なる入力で 2 回目に現れたファイルを除く（先に入れた方を残す。`buildPlan` の `seen`） -/
def dedupSources : List Path → List (Path × PlannedMove) → List (Path × PlannedMove)
  | _, [] => []
  | seen, rm :: rest =>
    if rm.2.source ∈ seen then dedupSources seen rest
    else rm :: dedupSources (rm.2.source :: seen) rest

theorem dedup_not_seen : ∀ (plan : List (Path × PlannedMove)) (seen : List Path),
    ∀ rm ∈ dedupSources seen plan, rm.2.source ∉ seen
  | [], _, _, h => by simp [dedupSources] at h
  | a :: rest, seen, rm, h => by
    unfold dedupSources at h
    split at h
    · exact dedup_not_seen rest seen rm h
    · rename_i hn
      rcases List.mem_cons.mp h with rfl | h'
      · exact hn
      · exact fun hs => dedup_not_seen rest (a.2.source :: seen) rm h' (List.mem_cons_of_mem _ hs)

/-- **定理 M5**: 入力が重なっていても、同じファイルは 1 回しか動かさない -/
theorem dedup_sources_nodup : ∀ (plan : List (Path × PlannedMove)) (seen : List Path),
    ((dedupSources seen plan).map (fun rm => rm.2.source)).Nodup
  | [], _ => by simp [dedupSources]
  | a :: rest, seen => by
    unfold dedupSources
    split
    · exact dedup_sources_nodup rest seen
    · simp only [List.map_cons, List.nodup_cons]
      refine ⟨?_, dedup_sources_nodup rest _⟩
      intro h
      obtain ⟨rm, hrm, he⟩ := List.mem_map.mp h
      exact dedup_not_seen rest (a.2.source :: seen) rm hrm (he ▸ List.mem_cons_self)

/-- 重複を除いても、移動先は自分の出力先の中のまま -/
theorem dedup_subset : ∀ (plan : List (Path × PlannedMove)) (seen : List Path),
    ∀ rm ∈ dedupSources seen plan, rm ∈ plan
  | [], _, _, h => by simp [dedupSources] at h
  | a :: rest, seen, rm, h => by
    unfold dedupSources at h
    split at h
    · exact List.mem_cons_of_mem _ (dedup_subset rest seen rm h)
    · rcases List.mem_cons.mp h with rfl | h'
      · exact List.mem_cons_self
      · exact List.mem_cons_of_mem _ (dedup_subset rest _ rm h')

/-- 実行して取り消しても、写真は（ゴミ箱も含めて）消えない -/
theorem undo_executeMulti_conserves (fs : FS) (plan : List (Path × PlannedMove)) :
    (undo (executeMulti fs plan).1 (executeMulti fs plan).2.1).1.total.Perm fs.total := by
  refine (undo_conserves _ _).trans ?_
  simp only [FS.total, executeMulti_photos, executeMulti_trash]
  exact List.Perm.refl _

/-- 実行して取り消しても、写真はゴミ箱へ送られない -/
theorem undoFixed_executeMulti_trash (fs : FS) (plan : List (Path × PlannedMove)) :
    (undoFixed (executeMulti fs plan).1 (executeMulti fs plan).2.1).1.trash = fs.trash := by
  rw [undoFixed_never_trashes, executeMulti_trash]

/-- 具体例: `small/` と `big/` を入れると、それぞれの中へ入り、取り消せば元に戻る -/
def fsTwo : FS :=
  { files := [(["small", "a.jpg"], 1), (["big", "a.jpg"], 2)], dirs := [["small"], ["big"]], trash := [] }
def planTwo : List (Path × PlannedMove) :=
  planMulti [(["small"], [⟨["small", "a.jpg"], ["SONY"], "a.jpg"⟩]),
             (["big"], [⟨["big", "a.jpg"], ["SONY"], "a.jpg"⟩])]
example : (executeMulti fsTwo planTwo).1.fileAt ["small", "SONY", "a.jpg"] = some 1 ∧
    (executeMulti fsTwo planTwo).1.fileAt ["big", "SONY", "a.jpg"] = some 2 := by decide
example : (undoFixed (executeMulti fsTwo planTwo).1 (executeMulti fsTwo planTwo).2.1).1.fileAt
    ["big", "a.jpg"] = some 2 := by decide

end Imanage
