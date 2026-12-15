import Imanage.Execute
import Imanage.AppFlow

/-!
# フォルダ監視（`WatcherStore`。現在は `FeatureFlags.folderWatcher = false` で無効）

監視フォルダにファイルが入ると、2 秒待ってから `FileOrganizer.execute` で振り分け、
`journal.save()` する。手動の振り分け（`OrganizeStore`）とは **排他制御がない**
（`isExecuting` と `isProcessing` は別のフラグ）ので、両者の移動は任意の順で交互に進みうる。

* **定理 W1**（`interleave_photos`）: 何本の実行がどう交互に進んでも、写真の一覧とゴミ箱は変わらない。
  ファイルシステムへの作用は各移動の 1 手ずつで決まり、ジャーナルや結果の記録には依存しないため、
  交互実行は「全部の移動を 1 本に並べた実行」と同じ作用になり、定理 1 に帰着する。
* 反例（AppFlow.lean の `counterexample_app_then_cli` の読み替え）: 監視による振り分けは、
  アプリと **同じ**（コンテナ内の）ジャーナルファイルを上書きするが、アプリの undo スタックには積まない。
  手動で実行 → 監視が振り分け → 手動で undo とすると、手動の操作が取り消され、監視の操作に
  取り消し済みの印が付いて、以後取り消せなくなる。CLI と違って、これは監視を有効にすれば実際に起こる。
  修正案（操作ごとの履歴、`hist_spec`）で解消する。
* 監視の処理中（`isProcessing`）に届いたファイルは、次にファイルが追加されるまで処理されない
  （コード確認。欠損ではない）。
-/

namespace Imanage

/-- 1 手の FS への作用は、ジャーナル・結果・出力先ルートに依存しない -/
theorem execStep_fs (root root' : Path) (fs : FS) (j j' : List Action) (r r' : ExecResult) (m : PlannedMove) :
    (execStep root (fs, j, r) m).1 = (execStep root' (fs, j', r') m).1 := by
  simp only [execStep]
  split
  · rfl
  · split <;> rfl

/-- 実行者 `i` の移動 `m` を 1 手ずつ進める（実行者ごとに出力先・ジャーナル・結果を持つ） -/
def interleave (roots : Nat → Path) (fs : FS) (sched : List (Nat × PlannedMove)) : FS :=
  sched.foldl (fun fs im => (execStep (roots im.1) (fs, [], {}) im.2).1) fs

theorem interleave_eq_execute (roots : Nat → Path) (root : Path) (fs : FS) (sched : List (Nat × PlannedMove))
    (j : List Action) (r : ExecResult) :
    interleave roots fs sched = (sched.map Prod.snd |>.foldl (execStep root) (fs, j, r)).1 := by
  unfold interleave
  induction sched generalizing fs j r with
  | nil => rfl
  | cons im rest ih =>
    simp only [List.foldl_cons, List.map_cons]
    rw [ih _ (execStep root (fs, j, r) im.2).2.1 (execStep root (fs, j, r) im.2).2.2]
    congr 2
    rw [execStep_fs (roots im.1) root fs [] j {} r im.2]

/-- **定理 W1**: 監視と手動の振り分け（何本でも）をどう交互に実行しても、写真は消えない -/
theorem interleave_photos (roots : Nat → Path) (fs : FS) (sched : List (Nat × PlannedMove)) :
    (interleave roots fs sched).photos = fs.photos ∧ (interleave roots fs sched).trash = fs.trash := by
  rw [interleave_eq_execute roots [] fs sched [] {}]
  exact ⟨execute_photos fs [] _, execute_trash fs [] _⟩

/-- 反例（読み替え）: `cli` = 監視による振り分け（ジャーナルを上書きし、スタックには積まない） -/
theorem counterexample_watcher_journal :
    Flow2.runOk Flow2.stepCur Flow2.St.done {} [.app true, .cli false, .appUndo] = false :=
  Flow2.counterexample_app_then_cli

end Imanage
