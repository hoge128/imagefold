/-!
# アプリの状態の移り変わり（`OrganizeStore`）と、CLI との交錯

## 1. 画面の状態（ドロップ・スキャン・実行・undo）

`OrganizeStore` の実装をそのまま写す:

* `handleDrop`: 実行中（`isExecuting`）なら無視。完了状態なら `reset()` してから、
  非同期のスキャンを始める。**スキャンはドロップごとに別の Task** で走り、
  どれかが終わると `isScanning = false` にする。終わったら入力ユニットを追加して `rebuildPlan()`。
* `rebuildPlan`: 実行中・完了状態なら何もしない。
* 「振り分けを実行」ボタン: `isExecuting || plan が空` のときだけ無効。**スキャン中でも押せる**
  （スキャン中の表示は重ねたカードで、ボタンは隠れない）。
* undo: 実行中でなければ押せる（完了状態でなくても、前回の操作の undo として）。
  終わると `didExecute = false` にするが、`plan` は作り直さない。

仕様:
* S1「完了」と表示しているとき、表示中の入力ユニットはすべて振り分け済み。
* S2 処理中でもスキャン中でもなく、完了状態でもないとき、プレビュー（plan）は入力ユニットと一致する。

反例（decide）: スキャン中に実行すると、スキャンが終わった入力ユニットが「完了」画面に
加わるが、振り分けられていない。undo するとプレビューが入力と食い違ったまま残る。
修正案（実行はスキャン中の Task が 0 件のときだけ、処理の終了時に plan を作り直す）は、
どんな操作列でも S1・S2 を満たす（`appFix_spec`）。

## 2. undo の記録と CLI の交錯

**前提の確認（実機）**: 配布しているアプリはサンドボックス内で動くため、`homeDirectoryForCurrentUser` は
コンテナ（`~/Library/Containers/com.itotsum.imanage/Data`）を指し、アプリのジャーナルは CLI の
`~/.local/state/imanage/last_operation.json` とは **別のファイル** になる。したがって以下の交錯は
今の配布版では起こらない。代わりに、undo ボタンの説明「CLI の imanage --undo と互換」は事実と異なる
（アプリから CLI の操作は取り消せず、その逆もできない）。以下は、ジャーナルを共有する場合
（サンドボックスなしのビルド、共有の場所へ移す変更）の設計検証として残す。

ジャーナルファイルをアプリと CLI で共有する 1 ファイルとすると、アプリの undo は**自分のスタックを優先**し、
終わると**ファイル上のジャーナルに**取り消し済みの印を付ける。CLI の `--undo` はファイルだけを見る。

反例（decide）:
* アプリで実行 → CLI で実行 → アプリで undo: 新しい CLI の操作ではなく **古いアプリの操作** が
  取り消され、CLI の操作に印が付いて、以後どちらからも取り消せなくなる。
* アプリで実行 → CLI で `--undo` → アプリで undo: 同じ操作を **2 回** 取り消す
  （2 回目は、その間に作り直されたフォルダをゴミ箱へ送りうる）。

修正案: ジャーナルを操作ごとに（新しい順の履歴として）実行前に書き、アプリも CLI も
「履歴のうち最新の未取り消し」を取り消す。アプリのスタックは使わない。
どんな操作列でも「undo は最新の未取り消し操作だけを取り消す」（`hist_spec`）。
-/

namespace Imanage.App

structure A where
  units : List Nat := []
  /-- スキャン中の Task（ドロップされたユニット） -/
  pending : List Nat := []
  scanning : Bool := false
  /-- `isExecuting`（実行と undo で共有） -/
  busy : Bool := false
  /-- いま走っている処理が undo か -/
  undoing : Bool := false
  did : Bool := false
  plan : List Nat := []
  executed : List Nat := []
deriving Repr, DecidableEq

inductive Ev where
  | drop (u : Nat)
  | scanDone
  | exec
  | done
  | undo
  | reset
deriving Repr, DecidableEq

def rebuild (s : A) : A := if s.did || s.busy then s else { s with plan := s.units }

def resetA (s : A) : A := { s with plan := [], did := false, units := [] }

/-- 現行の実装 -/
def stepCur (s : A) : Ev → A
  | .drop u =>
    if s.busy then s else
    let s := if s.did then resetA s else s
    { s with pending := s.pending ++ [u], scanning := true }
  | .scanDone =>
    match s.pending with
    | [] => s
    | u :: r => rebuild { s with pending := r, scanning := false, units := s.units ++ [u] }
  | .exec =>
    if s.busy || s.did || s.plan.isEmpty then s
    else { s with busy := true, undoing := false, executed := s.plan }
  | .done =>
    if !s.busy then s
    else if s.undoing then { s with busy := false, did := false }
    else { s with busy := false, did := true }
  | .undo => if s.busy then s else { s with busy := true, undoing := true }
  | .reset => if s.busy then s else resetA s

/-- 修正案: 実行はスキャン中の Task がないときだけ。処理が終わったら plan を作り直す -/
def stepFix (s : A) : Ev → A
  | .drop u =>
    if s.busy then s else
    let s := if s.did then resetA s else s
    { s with pending := s.pending ++ [u], scanning := true }
  | .scanDone =>
    match s.pending with
    | [] => s
    | u :: r => rebuild { s with pending := r, scanning := !r.isEmpty, units := s.units ++ [u] }
  | .exec =>
    if s.busy || s.did || s.plan.isEmpty || !s.pending.isEmpty then s
    else { s with busy := true, undoing := false, executed := s.plan }
  | .done =>
    if !s.busy then s
    else if s.undoing then rebuild { s with busy := false, did := false }
    else { s with busy := false, did := true }
  | .undo => if s.busy then s else { s with busy := true, undoing := true }
  | .reset => if s.busy then s else rebuild (resetA s)

def ok (s : A) : Bool :=
  (!s.did || s.units.all (s.executed.contains ·)) &&
  (s.busy || s.did || !s.pending.isEmpty || s.plan == s.units)

def runOk (step : A → Ev → A) : A → List Ev → Bool
  | _, [] => true
  | s, e :: es => let s' := step s e; ok s' && runOk step s' es

/-- 反例 S1: ユニット 1 のプレビュー中に 2 をドロップし、スキャン中に実行 → 完了画面に 2 が
加わるが、2 は振り分けられていない -/
theorem counterexample_exec_while_scanning :
    runOk stepCur {} [.drop 1, .scanDone, .drop 2, .exec, .scanDone, .done] = false := by decide

/-- 反例 S2: さらに undo すると、プレビュー（ユニット 1 のみ）と入力（1, 2）が食い違ったまま -/
theorem counterexample_stale_preview :
    runOk stepCur {} [.drop 1, .scanDone, .drop 2, .exec, .scanDone, .done, .undo, .done] = false := by
  decide

/-- 反例: `isScanning` は Bool なので、2 回ドロップして先の 1 件が終わると「スキャン中」表示が
消える（後の 1 件はまだスキャン中）。「スキャン中は実行不可」を `isScanning` で実装しても足りない -/
example : (([Ev.drop 1, .scanDone, .drop 2, .drop 3, .scanDone].foldl stepCur {}).scanning,
           ([Ev.drop 1, .scanDone, .drop 2, .drop 3, .scanDone].foldl stepCur {}).pending)
          = (false, [3]) := by decide

/-! ### 修正案の証明 -/

def Inv (s : A) : Prop :=
  (s.busy = true → s.undoing = false → s.pending = [] ∧ s.plan = s.units ∧ s.executed = s.units) ∧
  (s.did = true → s.pending = [] ∧ s.executed = s.units) ∧
  (s.busy = false → s.did = false → s.pending = [] → s.plan = s.units) ∧
  (s.did = true → s.busy = true → s.undoing = true)

theorem ok_of_inv (s : A) (h : Inv s) : ok s = true := by
  obtain ⟨_, h2, h3, _⟩ := h
  unfold ok
  cases hd : s.did <;> cases hb : s.busy <;> cases hp : s.pending <;> simp_all

theorem stepFix_inv (s : A) (e : Ev) (h : Inv s) : Inv (stepFix s e) := by
  obtain ⟨h1, h2, h3, h4⟩ := h
  cases e with
  | drop u =>
    simp only [stepFix]
    cases hb : s.busy
    · cases hd : s.did <;> simp [Inv, resetA, hb, hd]
    · (simp only [↓reduceIte, Bool.not_false, Bool.not_true, Bool.false_eq_true]; exact ⟨h1, h2, h3, h4⟩)
  | scanDone =>
    simp only [stepFix]
    cases hp : s.pending with
    | nil => exact ⟨h1, h2, h3, h4⟩
    | cons u r =>
      simp only [rebuild]
      cases hb : s.busy <;> cases hd : s.did <;> cases hu : s.undoing <;>
        simp_all [Inv]
  | exec =>
    simp only [stepFix]
    split
    · exact ⟨h1, h2, h3, h4⟩
    · rename_i hc
      simp only [Bool.or_eq_true, Bool.not_eq_true', not_or, Bool.not_eq_true] at hc
      obtain ⟨⟨⟨hb, hd⟩, _⟩, hp⟩ := hc
      have hp' : s.pending = [] := by simpa using hp
      have hpl := h3 hb hd hp'
      simp [Inv, hp', hpl, hd]
  | done =>
    simp only [stepFix]
    cases hb : s.busy
    · (simp only [↓reduceIte, Bool.not_false, Bool.not_true, Bool.false_eq_true]; exact ⟨h1, h2, h3, h4⟩)
    · cases hu : s.undoing
      · obtain ⟨hp, hpl, he⟩ := h1 hb hu
        simp [Inv, hp, he]
      · simp [Inv, rebuild]
  | undo =>
    simp only [stepFix]
    cases hb : s.busy
    · cases hd : s.did
      · simp [Inv, hd]
      · obtain ⟨hp, he⟩ := h2 hd
        simp [Inv, hd, hp, he]
    · (simp only [↓reduceIte, Bool.not_false, Bool.not_true, Bool.false_eq_true]; exact ⟨h1, h2, h3, h4⟩)
  | reset =>
    simp only [stepFix]
    cases hb : s.busy
    · simp [Inv, rebuild, resetA, hb]
    · (simp only [↓reduceIte, Bool.not_false, Bool.not_true, Bool.false_eq_true]; exact ⟨h1, h2, h3, h4⟩)

theorem appFix_aux : ∀ (es : List Ev) (s : A), Inv s → runOk stepFix s es = true
  | [], _, _ => rfl
  | e :: es, s, h => by
    have h' := stepFix_inv s e h
    simp only [runOk, ok_of_inv _ h', Bool.true_and]
    exact appFix_aux es _ h'

/-- **定理 A1**: 修正案では、ドロップ・スキャン完了・実行・undo・クリアをどう並べても、
「完了」画面の入力はすべて振り分け済みで、プレビューは入力と一致する -/
theorem appFix_spec (es : List Ev) : runOk stepFix {} es = true :=
  appFix_aux es {} (by simp [Inv])

end Imanage.App

/-! ## 2. undo の記録と CLI の交錯 -/

namespace Imanage.Flow2

inductive Ev where
  /-- アプリで実行（`saveOk`: 保存の成否） -/
  | app (saveOk : Bool)
  /-- CLI で実行（`crash`: 途中で Ctrl-C） -/
  | cli (crash : Bool)
  | appUndo
  | cliUndo
  | restart
deriving Repr, DecidableEq

structure St where
  /-- 実際に行われ、まだ取り消されていない操作（古い順） -/
  done : List Nat := []
  stack : List Nat := []
  disk : Option (Nat × Bool) := none
  clock : Nat := 0
deriving Repr, DecidableEq

def markDone : Option (Nat × Bool) → Option (Nat × Bool)
  | some (j, _) => some (j, true)
  | none => none

/-- 現行の実装（アプリも CLI も、実行が終わってから保存） -/
def stepCur (s : St) : Ev → St × Option Nat
  | .app saveOk =>
    let id := s.clock
    ({ done := s.done ++ [id], stack := s.stack ++ [id], clock := id + 1,
       disk := if saveOk then some (id, false) else s.disk }, none)
  | .cli crash =>
    let id := s.clock
    ({ s with done := s.done ++ [id], clock := id + 1,
              disk := if crash then s.disk else some (id, false) }, none)
  | .appUndo =>
    match s.stack.getLast? with
    | some j => ({ s with done := s.done.erase j, stack := s.stack.dropLast, disk := markDone s.disk }, some j)
    | none =>
      match s.disk with
      | some (j, false) => ({ s with done := s.done.erase j, disk := some (j, true) }, some j)
      | _ => (s, none)
  | .cliUndo =>
    match s.disk with
    | some (j, false) => ({ s with done := s.done.erase j, disk := some (j, true) }, some j)
    | _ => (s, none)
  | .restart => ({ s with stack := [] }, none)

/-- 仕様: 取り消したのは、その時点の最新の未取り消し操作 -/
def stepOk (done : List Nat) (o : Option Nat) : Bool :=
  match o with
  | none => true
  | some j => done.getLast? == some j

def runOk {σ} (step : σ → Ev → σ × Option Nat) (done : σ → List Nat) : σ → List Ev → Bool
  | _, [] => true
  | s, e :: es => let (s', o) := step s e; stepOk (done s) o && runOk step done s' es

/-- 反例: アプリで実行 → CLI で実行 → アプリで undo → 古いアプリの操作が取り消される -/
theorem counterexample_app_then_cli :
    runOk stepCur St.done {} [.app true, .cli false, .appUndo] = false := by decide

/-- その後、CLI の操作は印が付いて、アプリからも CLI からも取り消せない -/
example : ([Ev.app true, .cli false, .appUndo].foldl (fun s e => (stepCur s e).1) {}).done = [1] ∧
    (stepCur ([Ev.app true, .cli false, .appUndo].foldl (fun s e => (stepCur s e).1) {}) .cliUndo).2 = none ∧
    (stepCur ([Ev.app true, .cli false, .appUndo].foldl (fun s e => (stepCur s e).1) {}) .appUndo).2 = none := by
  decide

/-- 反例: アプリで実行 → CLI で `--undo` → アプリで undo → 同じ操作を 2 回取り消す -/
theorem counterexample_double_undo :
    runOk stepCur St.done {} [.app true, .cliUndo, .appUndo] = false := by decide

/-! ### 修正案: 操作ごとの履歴（新しい順）を実行前に書き、両方とも最新の未取り消しを取り消す -/

structure H where
  done : List Nat := []
  /-- ジャーナルの履歴（新しい順）: (操作, 取り消し済みか) -/
  hist : List (Nat × Bool) := []
  clock : Nat := 0

def live : List (Nat × Bool) → List Nat
  | [] => []
  | (k, b) :: r => if b then live r else k :: live r

def firstLive : List (Nat × Bool) → Option Nat
  | [] => none
  | (k, b) :: r => if b then firstLive r else some k

def markFirst : List (Nat × Bool) → List (Nat × Bool)
  | [] => []
  | (k, b) :: r => if b then (k, b) :: markFirst r else (k, true) :: r

theorem firstLive_eq (d : List (Nat × Bool)) : firstLive d = (live d).head? := by
  induction d with
  | nil => rfl
  | cons p r ih => obtain ⟨k, b⟩ := p; cases b <;> simp [firstLive, live, ih]

theorem live_markFirst (d : List (Nat × Bool)) : live (markFirst d) = (live d).tail := by
  induction d with
  | nil => rfl
  | cons p r ih => obtain ⟨k, b⟩ := p; cases b <;> simp [markFirst, live, ih]

def undoH (s : H) : H × Option Nat :=
  match firstLive s.hist with
  | some j => ({ s with done := s.done.dropLast, hist := markFirst s.hist }, some j)
  | none => (s, none)

def stepH (s : H) : Ev → H × Option Nat
  | .app saveOk | .cli saveOk =>
    -- 実行前に書く。書けなければ実行しない（CLI の crash は、書いた後の途中終了なので影響しない）
    if Ev.app saveOk = Ev.app false then (s, none) else
    let id := s.clock
    ({ done := s.done ++ [id], hist := (id, false) :: s.hist, clock := id + 1 }, none)
  | .appUndo | .cliUndo => undoH s
  | .restart => (s, none)

def HInv (s : H) : Prop := s.done.reverse = live s.hist

theorem stepH_ok (s : H) (e : Ev) (h : HInv s) :
    stepOk s.done (stepH s e).2 = true ∧ HInv (stepH s e).1 := by
  have hu : stepOk s.done (undoH s).2 = true ∧ HInv (undoH s).1 := by
    unfold undoH
    cases hf : firstLive s.hist with
    | none => exact ⟨rfl, h⟩
    | some j =>
      simp only
      rw [firstLive_eq, ← h] at hf
      refine ⟨?_, ?_⟩
      · simp only [stepOk]; rw [← List.head?_reverse, hf]; simp
      · simp only [HInv]; rw [live_markFirst, ← h, List.tail_reverse]
  cases e with
  | app saveOk =>
    cases saveOk
    · exact ⟨rfl, h⟩
    · refine ⟨rfl, ?_⟩; unfold HInv at h; simp [stepH, HInv, live, h]
  | cli c =>
    by_cases hc : (Ev.app c = Ev.app false)
    · simp only [stepH, hc, ite_true]; exact ⟨rfl, h⟩
    · simp only [stepH, hc]; refine ⟨rfl, ?_⟩; unfold HInv at h; simp [HInv, live, h]
  | appUndo => exact hu
  | cliUndo => exact hu
  | restart => exact ⟨rfl, h⟩

theorem hist_aux : ∀ (es : List Ev) (s : H), HInv s → runOk stepH H.done s es = true
  | [], _, _ => rfl
  | e :: es, s, h => by
    have ⟨h1, h2⟩ := stepH_ok s e h
    simp only [runOk, h1, Bool.true_and]
    exact hist_aux es _ h2

/-- **定理 A2**: 修正案では、アプリと CLI の実行・undo・再起動・保存失敗をどう並べても、
undo は常に最新の未取り消し操作だけを取り消す（2 回取り消すこともない） -/
theorem hist_spec (es : List Ev) : runOk stepH H.done {} es = true :=
  hist_aux es {} rfl

end Imanage.Flow2
