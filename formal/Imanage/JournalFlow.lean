/-!
# undo の記録（スタック・ジャーナルファイル）の流れ

アプリ（`OrganizeStore`）は、実行ごとのジャーナルをメモリ上のスタックに積み、
**全件の移動が終わってから** `~/.local/state/imanage/last_operation.json` に保存する。
undo はスタックの末尾を優先し、空ならファイルのジャーナルを使い、最後にファイルへ
「取り消し済み」の印を付ける。CLI（`core.py` の `main`）も、実行がすべて終わった後で保存する
（`try/finally` なし）。

正しさの仕様: **undo が取り消すのは、まだ取り消していない操作のうち最新のもの**（または何もしない）。

* 反例（decide）:
  - 実行中にアプリが落ちる・強制終了する・CLI で Ctrl-C する → ジャーナルが保存されず、
    再起動後の undo は **ひとつ前の操作** を取り消す。ひとつ前の操作で作ったフォルダに
    今回の写真が入っていれば、そのフォルダごとゴミ箱へ（Undo.lean の反例と同じ仕組み）。
  - 保存が失敗した（失敗は黙って無視される）後に再起動しても同じ。
* `fixed_spec`（証明済み）: 実行を **始める前に** ジャーナルを書き（書けなければ実行しない）、
  取り消し済みの印は「そのジャーナルを取り消したとき」だけ付ける方式なら、
  どんな操作列でも仕様を満たす。
-/

namespace Imanage.Flow

inductive Ev where
  /-- 操作 `id` を実行。`saveOk`: ジャーナル保存の成否、`crash`: 実行途中で終了 -/
  | exec (id : Nat) (saveOk crash : Bool)
  | undo
  /-- アプリの再起動（メモリ上のスタックが消える） -/
  | restart
deriving Repr, DecidableEq

structure St where
  /-- 実際に行われ、まだ取り消されていない操作（古い順）= 真の状態 -/
  done : List Nat := []
  /-- アプリ内 undo スタック -/
  stack : List Nat := []
  /-- ジャーナルファイル: (操作, 取り消し済みか) -/
  disk : Option (Nat × Bool) := none
deriving Repr, DecidableEq

/-- 1 回の undo で取り消した操作（仕様チェック用） -/
abbrev Out := Option Nat

def markDone : Option (Nat × Bool) → Option (Nat × Bool)
  | some (j, _) => some (j, true)
  | none => none

/-- 現行の実装 -/
def stepCur (s : St) : Ev → St × Out
  | .exec id saveOk crash =>
    if crash then
      -- 途中で終了: 一部は移動済み。保存されず、スタックも消える
      ({ s with done := s.done ++ [id], stack := [] }, none)
    else
      ({ s with done := s.done ++ [id], stack := s.stack ++ [id],
                disk := if saveOk then some (id, false) else s.disk }, none)
  | .undo =>
    match s.stack.getLast? with
    | some j => ({ done := s.done.erase j, stack := s.stack.dropLast, disk := markDone s.disk }, some j)
    | none =>
      match s.disk with
      | some (j, false) => ({ s with done := s.done.erase j, disk := some (j, true) }, some j)
      | _ => (s, none)
  | .restart => ({ s with stack := [] }, none)

/-- 修正案: 実行前にジャーナルを書く（失敗したら実行しない）。印は対応するジャーナルにだけ付ける -/
def stepFix (s : St) : Ev → St × Out
  | .exec id saveOk crash =>
    if !saveOk then (s, none)
    else if crash then
      ({ s with done := s.done ++ [id], stack := [], disk := some (id, false) }, none)
    else
      ({ done := s.done ++ [id], stack := s.stack ++ [id], disk := some (id, false) }, none)
  | .undo =>
    match s.stack.getLast? with
    | some j =>
      ({ done := s.done.dropLast, stack := s.stack.dropLast,
         disk := if s.disk == some (j, false) then some (j, true) else s.disk }, some j)
    | none =>
      match s.disk with
      | some (j, false) => ({ s with done := s.done.dropLast, disk := some (j, true) }, some j)
      | _ => (s, none)
  | .restart => ({ s with stack := [] }, none)

/-- 仕様: undo で取り消したものは、その時点の最新の未取り消し操作 -/
def stepOk (s : St) (o : Out) : Bool :=
  match o with
  | none => true
  | some j => s.done.getLast? == some j

def runOk (step : St → Ev → St × Out) : St → List Ev → Bool
  | _, [] => true
  | s, e :: es => let (s', o) := step s e; stepOk s o && runOk step s' es

/-- 反例 1: 操作 1 → 操作 2 の途中で終了 → 再起動後に undo → 操作 1 が取り消される -/
theorem counterexample_crash :
    runOk stepCur {} [.exec 1 true false, .exec 2 true true, .undo] = false := by decide

/-- 反例 2: 操作 2 の保存失敗 → 再起動 → undo → 操作 1 が取り消される -/
theorem counterexample_save_failure :
    runOk stepCur {} [.exec 1 true false, .exec 2 false false, .restart, .undo] = false := by decide

/-- 途中終了もせず保存も成功するなら、現行実装でも（この範囲では）問題ない -/
example : runOk stepCur {} [.exec 1 true false, .exec 2 true false, .undo, .undo, .restart, .undo] = true := by
  decide

/-! ## 修正案の証明 -/

/-- 不変条件: スタックは done の末尾部分、未取り消しのジャーナルは done の最新 -/
def Inv (s : St) : Prop :=
  (∃ pre, s.done = pre ++ s.stack) ∧ (∀ j, s.disk = some (j, false) → s.done.getLast? = some j)

theorem stepFix_ok (s : St) (e : Ev) (h : Inv s) : stepOk s (stepFix s e).2 = true ∧ Inv (stepFix s e).1 := by
  obtain ⟨⟨pre, hpre⟩, hd⟩ := h
  cases e with
  | exec id saveOk crash =>
    cases saveOk with
    | false => exact ⟨rfl, ⟨pre, hpre⟩, hd⟩
    | true =>
      cases crash with
      | true =>
        refine ⟨rfl, ⟨s.done ++ [id], by simp [stepFix]⟩, ?_⟩
        intro j hj; simp [stepFix] at hj; subst hj; simp [stepFix]
      | false =>
        refine ⟨rfl, ⟨pre, by simp [stepFix, hpre]⟩, ?_⟩
        intro j hj; simp [stepFix] at hj; subst hj; simp [stepFix]
  | undo =>
    simp only [stepFix]
    cases hl : s.stack.getLast? with
    | some j =>
      simp only
      obtain ⟨st', hst⟩ := List.getLast?_eq_some_iff.mp hl
      have hdone : s.done = (pre ++ st') ++ [j] := by rw [hpre, hst]; simp
      refine ⟨?_, ⟨pre, ?_⟩, ?_⟩
      · simp [stepOk, hdone]
      · simp [hdone, hst]
      · intro k hk
        by_cases hdj : s.disk = some (j, false)
        · simp [hdj] at hk
        · have hk' : s.disk = some (k, false) := by simpa [hdj] using hk
          have := hd k hk'
          rw [hdone] at this; simp at this
          subst this; exact absurd hk' hdj
    | none =>
      simp only
      cases hdk : s.disk with
      | none => exact ⟨rfl, ⟨pre, hpre⟩, by simp [hdk]⟩
      | some p =>
        obtain ⟨j, b⟩ := p
        cases b with
        | true => simp only; exact ⟨rfl, ⟨pre, hpre⟩, by simp [hdk]⟩
        | false =>
          simp only
          have hlast := hd j hdk
          have hs0 : s.stack = [] := by
            cases hs : s.stack with
            | nil => rfl
            | cons a l => rw [hs] at hl; simp at hl
          refine ⟨by simp [stepOk, hlast], ⟨s.done.dropLast, by simp [hs0]⟩, ?_⟩
          intro k hk; simp at hk
  | restart =>
    simp only [stepFix]
    refine ⟨rfl, ⟨s.done, by simp⟩, hd⟩

theorem fixed_spec_aux : ∀ (es : List Ev) (s : St), Inv s → runOk stepFix s es = true
  | [], _, _ => rfl
  | e :: es, s, h => by
    have ⟨h1, h2⟩ := stepFix_ok s e h
    simp only [runOk, h1, Bool.true_and]
    exact fixed_spec_aux es _ h2

/-- **定理 10**: 修正案では、実行・undo・再起動・途中終了・保存失敗をどう並べても、
undo は常に「最新の未取り消し操作」だけを取り消す -/
theorem fixed_spec (es : List Ev) : runOk stepFix {} es = true :=
  fixed_spec_aux es {} ⟨⟨[], rfl⟩, by simp⟩

end Imanage.Flow
