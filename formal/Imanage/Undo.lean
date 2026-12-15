import Imanage.Model

/-!
# undo（取り消し）の安全性

* `undo_conserves`（証明済み）: undo は写真を消滅させない。
  ファイルシステム上とゴミ箱を合わせた写真の集まり（重複込み）は保たれる。
* ただし「ゴミ箱へ送られない」は **成り立たない**。
  ジャーナルの `mkdir` を取り消すとき、ディレクトリが空かどうかを見ずに
  ゴミ箱へ送るため、undo で戻せなかった写真や、実行後に追加された写真が
  ディレクトリごとゴミ箱へ送られる。反例 A〜C は `decide` で検証済み
  （カーネルで評価）。結果表示は「スキップ」だけで、ゴミ箱へ送ったことは示されない。
* `undoFixed_never_trashes`（証明済み）: `mkdir` の取り消しを
  「配下が空のときだけ」に変えると、undo はゴミ箱に何も送らない。
-/

namespace Imanage

def FS.total (fs : FS) : List Photo := fs.photos ++ fs.trash

theorem trashItem_total (fs : FS) (p : Path) : (trashItem fs p).total.Perm fs.total := by
  simp only [FS.total, FS.photos, trashItem]
  have h := List.filter_append_perm (fun e : Path × Photo => !isUnder p e.1) fs.files
  simp only [Bool.not_not] at h
  have h2 := (h.map Prod.snd).append_right fs.trash
  simp only [List.map_append] at h2
  refine List.Perm.trans ?_ h2
  simp only [List.append_assoc]
  exact List.Perm.append_left _ List.perm_append_comm

theorem moveItem_total {fs fs' : FS} {s d : Path} (h : moveItem fs s d = some fs') :
    fs'.total = fs.total := by
  unfold moveItem at h
  split at h
  · cases h
    simp only [FS.total, FS.photos, List.map_map]
    congr 1
    apply List.map_congr_left
    intro e _
    simp only [Function.comp]
    unfold rename; split <;> rfl
  · cases h

theorem createDirectory_total {fs fs' : FS} {d : Path} (h : createDirectory fs d = some fs') :
    fs'.total = fs.total := by
  unfold createDirectory at h
  split at h
  · cases h
  · cases h; rfl

theorem getD_createDirectory_total (fs : FS) (d : Path) :
    ((createDirectory fs d).getD fs).total = fs.total := by
  cases h : createDirectory fs d with
  | none => rfl
  | some fs' => exact createDirectory_total h

theorem undoStep_total (st : FS × UndoResult) (a : Action) :
    (undoStep st a).1.total.Perm st.1.total := by
  obtain ⟨fs, r⟩ := st
  cases a with
  | move src dst =>
    simp only [undoStep]
    split
    · exact List.Perm.refl _
    · split
      · exact List.Perm.refl _
      · have h1 := getD_createDirectory_total fs src.dropLast
        split
        · rename_i fs2 hm
          unfold safeMove at hm
          split at hm
          · cases hm
          · split at hm
            · rename_i fs3 hmi
              cases hm
              rw [moveItem_total hmi, h1]
            · cases hm
        · rw [h1]
  | mkdir p =>
    simp only [undoStep]
    split
    · exact trashItem_total fs p
    · exact List.Perm.refl _

theorem undo_conserves_aux :
    ∀ (acts : List Action) (st : FS × UndoResult),
      (acts.foldl undoStep st).1.total.Perm st.1.total
  | [], _ => List.Perm.refl _
  | a :: as, st => by
    simp only [List.foldl_cons]
    exact (undo_conserves_aux as (undoStep st a)).trans (undoStep_total st a)

/-- **定理 4**: undo は写真を消滅させない（ゴミ箱も含めれば一覧は保たれる） -/
theorem undo_conserves (fs : FS) (j : List Action) :
    (undo fs j).1.total.Perm fs.total :=
  undo_conserves_aux j.reverse (fs, {})

/-! ## 反例: undo が写真をゴミ箱へ送る

共通の状況: 取り込みフォルダ `S` にある `a.jpg`（写真 1）を、
出力先 `D` の下の `D/2026/a.jpg` へ振り分ける。`D/2026` は新規作成。
-/

def fs0 : FS := { files := [(["S", "a.jpg"], 1)], dirs := [["S"], ["D"]], trash := [] }
def plan0 : List PlannedMove := [⟨["S", "a.jpg"], ["D", "2026", "a.jpg"]⟩]
def exec0 := execute fs0 ["D"] plan0
def fs1 : FS := exec0.1
def journal0 : List Action := exec0.2.1

/-- 実行結果の確認: ジャーナルは mkdir → move、写真 1 は `D/2026/a.jpg` へ -/
example : journal0 = [.mkdir ["D", "2026"], .move ["S", "a.jpg"] ["D", "2026", "a.jpg"]] := by
  decide
example : fs1.fileAt ["D", "2026", "a.jpg"] = some 1 := by decide

/-- 何も手を加えずに undo すれば元どおり（ゴミ箱には空の `D/2026` だけ） -/
example : (undo fs1 journal0).1.fileAt ["S", "a.jpg"] = some 1 ∧
    (undo fs1 journal0).1.trash = [] := by decide

/-- **反例 A（取り込み直し）**: 実行後、SD カードから同じファイル名 `S/a.jpg`（写真 2）を
取り込み直してから undo する。写真 1 の書き戻しは「移動元が既にある」でスキップされ、
直後の mkdir 取り消しで `D/2026` ごと写真 1 がゴミ箱へ送られる。結果は「スキップ 1 件」のみ。 -/
def fsA : FS := { fs1 with files := fs1.files ++ [(["S", "a.jpg"], 2)] }
theorem counterexample_A :
    (undo fsA journal0).1.trash = [1] ∧
    1 ∉ (undo fsA journal0).1.photos ∧
    (undo fsA journal0).2 = { success := 0, skipped := 1 } := by decide

/-- **反例 B（振り分け後に改名）**: 実行後、`D/2026/a.jpg` を `a_best.jpg` に改名してから undo。
書き戻しは「移動先が見つからない」でスキップされ、`D/2026` ごと写真 1 がゴミ箱へ。 -/
def fsB : FS := { fs1 with files := fs1.files.map (rename ["D", "2026", "a.jpg"] ["D", "2026", "a_best.jpg"]) }
theorem counterexample_B :
    (undo fsB journal0).1.trash = [1] ∧
    (undo fsB journal0).2 = { success := 0, skipped := 1 } := by decide

/-- **反例 C（振り分け先に別の写真を追加）**: 実行後、Finder や別の現像ソフトの書き出しで
`D/2026/b.jpg`（写真 3、今回の操作と無関係）が置かれてから undo。
写真 1 は元に戻るが、無関係な写真 3 が `D/2026` ごとゴミ箱へ送られる。 -/
def fsC : FS := { fs1 with files := fs1.files ++ [(["D", "2026", "b.jpg"], 3)] }
theorem counterexample_C :
    (undo fsC journal0).1.fileAt ["S", "a.jpg"] = some 1 ∧
    (undo fsC journal0).1.trash = [3] ∧
    (undo fsC journal0).2 = { success := 1, skipped := 0 } := by decide

/-! ## 修正案: mkdir の取り消しは「配下が空のときだけ」 -/

/-- `p` の配下（`p` 自身を除く）にファイルもディレクトリもない -/
def FS.isEmptyDir (fs : FS) (p : Path) : Bool :=
  !(fs.files.any (fun e => isUnder p e.1)) && !(fs.dirs.any (fun q => isUnder p q && q != p))

def undoStepFixed : FS × UndoResult → Action → FS × UndoResult
  | st, .move src dst => undoStep st (.move src dst)
  | (fs, r), .mkdir p =>
    if fs.present p && fs.isEmptyDir p then (trashItem fs p, r) else (fs, r)

def undoFixed (fs : FS) (j : List Action) : FS × UndoResult :=
  j.reverse.foldl undoStepFixed (fs, {})

theorem trashItem_trash_of_empty (fs : FS) (p : Path) (h : fs.isEmptyDir p = true) :
    (trashItem fs p).trash = fs.trash := by
  simp only [FS.isEmptyDir, Bool.and_eq_true, Bool.not_eq_true'] at h
  have : fs.files.filter (fun e => isUnder p e.1) = [] := by
    rw [List.filter_eq_nil_iff]
    intro e he hu
    have : fs.files.any (fun e => isUnder p e.1) = true := List.any_eq_true.mpr ⟨e, he, hu⟩
    rw [h.1] at this; cases this
  simp [trashItem, this]

theorem undoStep_trash (st : FS × UndoResult) (src dst : Path) :
    (undoStep st (.move src dst)).1.trash = st.1.trash := by
  obtain ⟨fs, r⟩ := st
  have h1 : ((createDirectory fs src.dropLast).getD fs).trash = fs.trash := by
    cases h : createDirectory fs src.dropLast with
    | none => rfl
    | some fs' =>
      unfold createDirectory at h; split at h
      · cases h
      · cases h; rfl
  simp only [undoStep]
  split
  · rfl
  · split
    · rfl
    · split
      · rename_i fs2 hm
        unfold safeMove at hm
        split at hm
        · cases hm
        · split at hm
          · rename_i fs3 hmi
            cases hm
            unfold moveItem at hmi; split at hmi
            · cases hmi; exact h1
            · cases hmi
          · cases hm
      · exact h1

theorem undoStepFixed_trash (st : FS × UndoResult) (a : Action) :
    (undoStepFixed st a).1.trash = st.1.trash := by
  obtain ⟨fs, r⟩ := st
  cases a with
  | move src dst => exact undoStep_trash (fs, r) src dst
  | mkdir p =>
    simp only [undoStepFixed]
    split
    · rename_i h
      simp only [Bool.and_eq_true] at h
      exact trashItem_trash_of_empty fs p h.2
    · rfl

theorem undoFixed_aux :
    ∀ (acts : List Action) (st : FS × UndoResult),
      (acts.foldl undoStepFixed st).1.trash = st.1.trash
  | [], _ => rfl
  | a :: as, st => by
    simp only [List.foldl_cons]
    exact (undoFixed_aux as (undoStepFixed st a)).trans (undoStepFixed_trash st a)

/-- **定理 5**: 修正版 undo はゴミ箱に何も送らない（どんなジャーナル・どんな状態でも） -/
theorem undoFixed_never_trashes (fs : FS) (j : List Action) :
    (undoFixed fs j).1.trash = fs.trash :=
  undoFixed_aux j.reverse (fs, {})

/-- 修正版でも、何も手を加えなければ元どおりに戻り、空になった `D/2026` は片付く -/
example : (undoFixed fs1 journal0).1.fileAt ["S", "a.jpg"] = some 1 ∧
    (undoFixed fs1 journal0).1.isDir ["D", "2026"] = false := by decide

/-- 修正版で反例 A: 写真 1 は `D/2026/a.jpg` に残る（ユーザーが見つけられる場所） -/
example : (undoFixed fsA journal0).1.fileAt ["D", "2026", "a.jpg"] = some 1 ∧
    (undoFixed fsA journal0).1.trash = [] := by decide

/-- 修正版で反例 C: 写真 3 は残る -/
example : (undoFixed fsC journal0).1.fileAt ["D", "2026", "b.jpg"] = some 3 := by decide

end Imanage
