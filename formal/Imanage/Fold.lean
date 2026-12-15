import Imanage.Execute
import Imanage.Undo

/-!
# 大文字小文字・Unicode 正規化を同一視するファイルシステム（APFS の既定）

macOS の既定の APFS は、名前の大文字小文字と Unicode の正規化形（NFC/NFD）を区別しない。
`fileExists` も `moveItem` も、正規化した名前が同じなら同じファイルとみなす。

ここでは名前の正規化を任意の関数 `f : Name → Name`（例: 小文字化、NFD 化、その合成）とし、
パスの比較をすべて「各要素に `f` を適用したもの同士の比較」に置き換えたモデルを作る。
ファイルやディレクトリは、作ったときの表記（大文字小文字）のまま記録される。

**シミュレーション定理**（`execute_sim`・`undo_sim`）: このモデルの動作は、
すべての名前を正規化してから元のモデル（Model.lean）で動かした結果と一致する。
これにより、Execute.lean・Undo.lean の定理（欠損なし・上書きなし・ゴミ箱に送らない・
修正版 undo の安全性）が、正規化した名前の意味でそのまま成り立つ（`fold_*` 定理）。

前提: `uncreatedAncestors` の「出力先ルートに達したか」の判定は、実装では文字列の完全一致
だが、ここでは正規化して比べる。移動先は出力先ルートの下に組み立てられるので、両者は一致する。
-/

namespace Imanage.Fold

variable (f : Name → Name)

def key (p : Path) : Path := p.map f

/-- 正規化した名前で見たファイルシステム -/
def normFS (fs : FS) : FS :=
  { files := fs.files.map (fun e => (key f e.1, e.2)), dirs := fs.dirs.map (key f), trash := fs.trash }

def isFile (fs : FS) (p : Path) : Bool := fs.files.any (fun e => key f e.1 == key f p)
def isDir (fs : FS) (p : Path) : Bool := p.isEmpty || (fs.dirs.map (key f)).contains (key f p)
def present (fs : FS) (p : Path) : Bool := isFile f fs p || isDir f fs p

def rename (src dst : Path) (e : Path × Photo) : Path × Photo :=
  if key f e.1 == key f src then (dst, e.2) else e

def moveItem (fs : FS) (src dst : Path) : Option FS :=
  if isFile f fs src && !present f fs dst && isDir f fs dst.dropLast then
    some { fs with files := fs.files.map (rename f src dst) }
  else none

def safeMove (fs : FS) (src dst : Path) : MoveOutcome :=
  if present f fs dst then .skipped
  else match moveItem f fs src dst with
    | some fs' => .moved fs'
    | none => .failed

def createDirectory (fs : FS) (d : Path) : Option FS :=
  if (prefixes d).any (isFile f fs) then none
  else some { fs with dirs := fs.dirs ++ (prefixes d).filter (fun q => !isDir f fs q) }

def uncreatedAncestors (fs : FS) (root : Path) : Nat → Path → List Path
  | 0, _ => []
  | n + 1, cur =>
    if present f fs cur then []
    else if key f cur == key f root || cur.isEmpty then [cur]
    else uncreatedAncestors fs root n cur.dropLast ++ [cur]

def execStep (root : Path) : FS × List Action × ExecResult → PlannedMove → FS × List Action × ExecResult
  | (fs, j, r), m =>
    let destDir := m.destination.dropLast
    let newDirs := uncreatedAncestors f fs root (destDir.length + 1) destDir
    match createDirectory f fs destDir with
    | none => (fs, j, { r with errors := r.errors + 1 })
    | some fs1 =>
      let j1 := j ++ newDirs.map Action.mkdir
      match safeMove f fs1 m.source m.destination with
      | .moved fs2 => (fs2, j1 ++ [.move m.source m.destination], { r with moved := r.moved + 1 })
      | .skipped => (fs1, j1, { r with skipped := r.skipped ++ [m.source] })
      | .failed => (fs1, j1, { r with errors := r.errors + 1 })

def execute (fs : FS) (root : Path) (plan : List PlannedMove) : FS × List Action × ExecResult :=
  plan.foldl (execStep f root) (fs, [], {})

def isUnder (root p : Path) : Bool := (key f root).isPrefixOf (key f p)

def trashItem (fs : FS) (p : Path) : FS :=
  { files := fs.files.filter (fun e => !isUnder f p e.1)
    dirs  := fs.dirs.filter (fun q => !isUnder f p q)
    trash := fs.trash ++ (fs.files.filter (fun e => isUnder f p e.1)).map Prod.snd }

def undoStep : FS × UndoResult → Action → FS × UndoResult
  | (fs, r), .move src dst =>
    if !present f fs dst then (fs, { r with skipped := r.skipped + 1 })
    else if present f fs src then (fs, { r with skipped := r.skipped + 1 })
    else
      let fs1 := (createDirectory f fs src.dropLast).getD fs
      match safeMove f fs1 dst src with
      | .moved fs2 => (fs2, { r with success := r.success + 1 })
      | _ => (fs1, { r with skipped := r.skipped + 1 })
  | (fs, r), .mkdir p =>
    if present f fs p then (trashItem f fs p, r) else (fs, r)

def undo (fs : FS) (j : List Action) : FS × UndoResult :=
  j.reverse.foldl (undoStep f) (fs, {})

/-- 修正版（Undo.lean の `undoFixed`）: mkdir の取り消しは配下が空のときだけ -/
def isEmptyDir (fs : FS) (p : Path) : Bool :=
  !(fs.files.any (fun e => isUnder f p e.1)) && !(fs.dirs.any (fun q => isUnder f p q && key f q != key f p))

def undoStepFixed : FS × UndoResult → Action → FS × UndoResult
  | st, .move src dst => undoStep f st (.move src dst)
  | (fs, r), .mkdir p =>
    if present f fs p && isEmptyDir f fs p then (trashItem f fs p, r) else (fs, r)

def undoFixed (fs : FS) (j : List Action) : FS × UndoResult :=
  j.reverse.foldl (undoStepFixed f) (fs, {})

/-! ## 正規化との対応 -/

def normAction : Action → Action
  | .move s d => .move (key f s) (key f d)
  | .mkdir p => .mkdir (key f p)

def normMove (m : PlannedMove) : PlannedMove := ⟨key f m.source, key f m.destination⟩

def normResult (r : ExecResult) : ExecResult := { r with skipped := r.skipped.map (key f) }

def normState (st : FS × List Action × ExecResult) : FS × List Action × ExecResult :=
  (normFS f st.1, st.2.1.map (normAction f), normResult f st.2.2)

theorem key_dropLast (p : Path) : key f p.dropLast = (key f p).dropLast := by
  simp [key, List.map_dropLast]

theorem key_isEmpty (p : Path) : (key f p).isEmpty = p.isEmpty := by
  cases p <;> rfl

theorem isFile_sim (fs : FS) (p : Path) : (normFS f fs).isFile (key f p) = isFile f fs p := by
  simp only [FS.isFile, normFS, isFile, List.any_map]
  rfl

theorem isDir_sim (fs : FS) (p : Path) : (normFS f fs).isDir (key f p) = isDir f fs p := by
  simp only [FS.isDir, normFS, isDir, key_isEmpty]

theorem present_sim (fs : FS) (p : Path) : (normFS f fs).present (key f p) = present f fs p := by
  simp only [FS.present, present, isFile_sim, isDir_sim]

theorem prefixes_key (d : Path) : prefixes (key f d) = (prefixes d).map (key f) := by
  simp only [prefixes, key, List.length_map, List.map_map]
  apply List.map_congr_left
  intro i _
  simp [key, List.map_take]

theorem moveItem_sim (fs : FS) (s d : Path) :
    (moveItem f fs s d).map (normFS f) = Imanage.moveItem (normFS f fs) (key f s) (key f d) := by
  unfold moveItem Imanage.moveItem
  rw [← key_dropLast, isFile_sim, present_sim, isDir_sim]
  split
  · simp only [Option.map_some]
    congr 1
    simp only [normFS, List.map_map]
    congr 1
    apply List.map_congr_left
    intro e _
    simp only [Function.comp, rename, Imanage.rename]
    split <;> rfl
  · rfl

theorem safeMove_sim (fs : FS) (s d : Path) :
    (match safeMove f fs s d with
      | .moved fs' => MoveOutcome.moved (normFS f fs') | .skipped => .skipped | .failed => .failed)
      = Imanage.safeMove (normFS f fs) (key f s) (key f d) := by
  have h := moveItem_sim f fs s d
  unfold safeMove Imanage.safeMove
  rw [present_sim]
  cases hp : present f fs d
  · simp only [Bool.false_eq_true, ↓reduceIte]
    cases hm : moveItem f fs s d with
    | none => rw [hm] at h; simp only [Option.map_none] at h; rw [← h]
    | some fs' => rw [hm] at h; simp only [Option.map_some] at h; rw [← h]
  · rfl

theorem createDirectory_sim (fs : FS) (d : Path) :
    (createDirectory f fs d).map (normFS f) = Imanage.createDirectory (normFS f fs) (key f d) := by
  unfold createDirectory Imanage.createDirectory
  rw [prefixes_key]
  have hany : ((prefixes d).map (key f)).any (normFS f fs).isFile = (prefixes d).any (isFile f fs) := by
    rw [List.any_map]; congr 1; funext q; simp [Function.comp, isFile_sim]
  rw [hany]
  split
  · rfl
  · simp only [Option.map_some]
    have hf : ((fun q => !(normFS f fs).isDir q) ∘ key f) = (fun q => !isDir f fs q) := by
      funext q; simp [Function.comp, isDir_sim]
    simp only [normFS, List.map_append, List.filter_map] at hf ⊢
    rw [hf]

theorem uncreated_sim (fs : FS) (root : Path) :
    ∀ (n : Nat) (cur : Path),
      (uncreatedAncestors f fs root n cur).map (key f)
        = Imanage.uncreatedAncestors (normFS f fs) (key f root) n (key f cur)
  | 0, _ => rfl
  | n + 1, cur => by
    simp only [uncreatedAncestors, Imanage.uncreatedAncestors, present_sim, key_isEmpty]
    split
    · rfl
    · split
      · rfl
      · rw [List.map_append, uncreated_sim fs root n cur.dropLast, key_dropLast]; rfl

/-- **シミュレーション定理（実行）** -/
theorem execStep_sim (root : Path) (st : FS × List Action × ExecResult) (m : PlannedMove) :
    normState f (execStep f root st m) = Imanage.execStep (key f root) (normState f st) (normMove f m) := by
  obtain ⟨fs, j, r⟩ := st
  simp only [execStep, Imanage.execStep, normState, normMove]
  rw [← key_dropLast]
  have hlen : (key f m.destination.dropLast).length = m.destination.dropLast.length := by simp [key]
  rw [hlen, ← uncreated_sim]
  have hc := createDirectory_sim f fs m.destination.dropLast
  cases hcd : createDirectory f fs m.destination.dropLast with
  | none =>
    rw [hcd] at hc; simp only [Option.map_none] at hc; rw [← hc]; rfl
  | some fs1 =>
    rw [hcd] at hc; simp only [Option.map_some] at hc; rw [← hc]
    simp only
    have hs := safeMove_sim f fs1 m.source m.destination
    cases hsm : safeMove f fs1 m.source m.destination with
    | moved fs2 =>
      rw [hsm] at hs; simp only at hs; rw [← hs]
      simp [normAction, normResult, List.map_append]
    | skipped =>
      rw [hsm] at hs; simp only at hs; rw [← hs]
      simp [normAction, normResult, List.map_append]
    | failed =>
      rw [hsm] at hs; simp only at hs; rw [← hs]
      simp [normAction, normResult, List.map_append]

theorem execute_sim (fs : FS) (root : Path) (plan : List PlannedMove) :
    normState f (execute f fs root plan)
      = Imanage.execute (normFS f fs) (key f root) (plan.map (normMove f)) := by
  unfold execute Imanage.execute
  suffices h : ∀ (pl : List PlannedMove) (st : FS × List Action × ExecResult),
      normState f (pl.foldl (execStep f root) st)
        = (pl.map (normMove f)).foldl (Imanage.execStep (key f root)) (normState f st) by
    have := h plan (fs, [], {}); rw [this]; rfl
  intro pl
  induction pl with
  | nil => intro st; rfl
  | cons m ms ih =>
    intro st
    simp only [List.foldl_cons, List.map_cons]
    rw [ih, execStep_sim]

/-! ## undo の対応 -/

theorem isUnder_sim (p q : Path) : Imanage.isUnder (key f p) (key f q) = isUnder f p q := rfl

theorem trashItem_sim (fs : FS) (p : Path) :
    normFS f (trashItem f fs p) = Imanage.trashItem (normFS f fs) (key f p) := by
  simp only [normFS, trashItem, Imanage.trashItem, List.filter_map, List.map_map]
  congr 1

theorem getD_createDirectory_sim (fs : FS) (d : Path) :
    normFS f ((createDirectory f fs d).getD fs)
      = (Imanage.createDirectory (normFS f fs) (key f d)).getD (normFS f fs) := by
  have h := createDirectory_sim f fs d
  cases hc : createDirectory f fs d with
  | none => rw [hc] at h; simp at h; rw [← h]; rfl
  | some fs' => rw [hc] at h; simp at h; rw [← h]; rfl

theorem undoStep_sim (st : FS × UndoResult) (a : Action) :
    (normFS f (undoStep f st a).1, (undoStep f st a).2)
      = Imanage.undoStep (normFS f st.1, st.2) (normAction f a) := by
  obtain ⟨fs, r⟩ := st
  cases a with
  | move src dst =>
    simp only [undoStep, Imanage.undoStep, normAction, present_sim]
    split
    · rfl
    · split
      · rfl
      · rw [← key_dropLast]
        have hg := getD_createDirectory_sim f fs src.dropLast
        rw [← hg]
        have hs := safeMove_sim f ((createDirectory f fs src.dropLast).getD fs) dst src
        cases hsm : safeMove f ((createDirectory f fs src.dropLast).getD fs) dst src with
        | moved fs2 => rw [hsm] at hs; simp only at hs; rw [← hs]
        | skipped => rw [hsm] at hs; simp only at hs; rw [← hs]
        | failed => rw [hsm] at hs; simp only at hs; rw [← hs]
  | mkdir p =>
    simp only [undoStep, Imanage.undoStep, normAction, present_sim]
    split
    · simp [trashItem_sim]
    · rfl

theorem undo_sim (fs : FS) (j : List Action) :
    (normFS f (undo f fs j).1, (undo f fs j).2) = Imanage.undo (normFS f fs) (j.map (normAction f)) := by
  unfold undo Imanage.undo
  rw [← List.map_reverse]
  suffices h : ∀ (acts : List Action) (st : FS × UndoResult),
      (normFS f (acts.foldl (undoStep f) st).1, (acts.foldl (undoStep f) st).2)
        = (acts.map (normAction f)).foldl Imanage.undoStep (normFS f st.1, st.2) by
    exact h j.reverse (fs, {})
  intro acts
  induction acts with
  | nil => intro st; rfl
  | cons a as ih =>
    intro st
    simp only [List.foldl_cons, List.map_cons]
    rw [ih (undoStep f st a), undoStep_sim]

/-! ## 定理の移植 -/

def WF (fs : FS) : Prop := (fs.files.map (fun e => key f e.1)).Nodup

theorem photos_norm (fs : FS) : (normFS f fs).photos = fs.photos := by
  simp [FS.photos, normFS, List.map_map, Function.comp]

/-- **定理 F1**: 正規化を同一視する FS でも、振り分け実行の前後で写真の一覧は完全に一致する -/
theorem fold_execute_photos (fs : FS) (root : Path) (plan : List PlannedMove) :
    (execute f fs root plan).1.photos = fs.photos := by
  have h := congrArg (fun st => st.1.photos) (execute_sim f fs root plan)
  simp only [normState, photos_norm] at h
  rw [h, Imanage.execute_photos, photos_norm]

/-- **定理 F2**: 実行はゴミ箱に何も入れない -/
theorem fold_execute_trash (fs : FS) (root : Path) (plan : List PlannedMove) :
    (execute f fs root plan).1.trash = fs.trash := by
  have h := congrArg (fun st => st.1.trash) (execute_sim f fs root plan)
  simp only [normState, normFS] at h
  rw [h, Imanage.execute_trash]

/-- **定理 F3**: 正規化した名前で 1 パス 1 ファイルが保たれる（大文字小文字違いで上書きしない） -/
theorem fold_execute_WF (fs : FS) (root : Path) (plan : List PlannedMove) (hw : WF f fs) :
    WF f (execute f fs root plan).1 := by
  have h := congrArg (fun st => st.1) (execute_sim f fs root plan)
  simp only [normState] at h
  have hw' : (normFS f fs).WF := by unfold FS.WF normFS; rw [List.map_map]; exact hw
  have := Imanage.execute_WF (normFS f fs) (key f root) (plan.map (normMove f)) hw'
  rw [← h] at this
  unfold FS.WF normFS at this; rw [List.map_map] at this; exact this

/-- **定理 F4**: undo は写真を消滅させない（ゴミ箱込み） -/
theorem fold_undo_conserves (fs : FS) (j : List Action) :
    (undo f fs j).1.total.Perm fs.total := by
  have h := congrArg (fun st => st.1.total) (undo_sim f fs j)
  have ht : ∀ x : FS, (normFS f x).total = x.total := by
    intro x; unfold FS.total; rw [photos_norm]; rfl
  simp only [ht] at h
  rw [h]
  have := Imanage.undo_conserves (normFS f fs) (j.map (normAction f))
  rwa [ht] at this

end Imanage.Fold
