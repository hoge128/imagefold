import Imanage.Model

/-!
# CLI 版 `btime_safe_move` の確認と移動の間の競合

`btime_utils.btime_safe_move` は `os.path.exists(final)` を確認してから `shutil.move` を呼ぶ。
`shutil.move` の中の `os.rename`（同一ボリューム）や `copy2`（別ボリューム）は、
移動先が既にあれば **黙って上書き** する。確認と移動の間に別プロセス
（別の imanage、現像ソフトの書き出し、同期ソフトなど）が同名ファイルを置くと、
そのファイルは失われる（ゴミ箱にも残らない）。

アプリ版の `FileManager.moveItem` は移動先があればエラーにする（Model.lean の仮定）ので、
この形の欠損は起きない。
-/

namespace Imanage

/-- `os.rename` / `shutil.move`: 移動先があれば置き換える -/
def renameReplace (fs : FS) (src dst : Path) : Option FS :=
  if fs.isFile src then
    some { fs with files := (fs.files.filter (fun e => e.1 != dst)).map (rename src dst) }
  else none

/-- `btime_safe_move`。`env` は確認と移動の間に他のプロセスが行う変更 -/
def pyBtimeSafeMove (env : FS → FS) (fs : FS) (src dst : Path) : Option FS :=
  if fs.present dst then some fs else renameReplace (env fs) src dst

/-- 割り込みが無ければ写真は保たれる（証明済み） -/
theorem pyBtimeSafeMove_ok (fs fs' : FS) (src dst : Path)
    (h : pyBtimeSafeMove id fs src dst = some fs') : fs'.photos = fs.photos := by
  unfold pyBtimeSafeMove at h
  split at h
  · cases h; rfl
  · rename_i hp
    unfold renameReplace at h
    simp only [id] at h
    split at h
    · cases h
      have hnf : fs.isFile dst = false := by
        simp only [FS.present, Bool.or_eq_true, not_or, Bool.not_eq_true] at hp
        exact hp.1
      have hf : fs.files.filter (fun e => e.1 != dst) = fs.files := by
        rw [List.filter_eq_self]
        intro e he
        have : (e.1 == dst) = false := by
          cases hb : (e.1 == dst)
          · rfl
          · have : fs.isFile dst = true := List.any_eq_true.mpr ⟨e, he, hb⟩
            rw [hnf] at this; cases this
        simp [bne, this]
      simp only [FS.photos, hf, List.map_map]
      apply List.map_congr_left
      intro e _
      simp only [Function.comp]
      unfold rename; split <;> rfl
    · cases h

/-- 反例: 確認の直後に別プロセスが `D/a.jpg`（写真 2）を書き込むと、写真 2 は消える -/
def fsR : FS := { files := [(["S", "a.jpg"], 1)], dirs := [["S"], ["D"]], trash := [] }
def otherWriter (fs : FS) : FS := { fs with files := fs.files ++ [(["D", "a.jpg"], 2)] }

theorem counterexample_race :
    (pyBtimeSafeMove otherWriter fsR ["S", "a.jpg"] ["D", "a.jpg"]).map (·.retains 2) = some false := by
  decide

end Imanage
