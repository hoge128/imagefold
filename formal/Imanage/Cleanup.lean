import Imanage.Model

/-!
# 空フォルダの掃除（`OrganizeStore.cleanupEmptyDirs`）

実行後、ドロップしたフォルダの配下を深い順に調べ、中身が無い（`.DS_Store` だけを含む）
ディレクトリをゴミ箱へ送る。

* `cleanup_keeps_photos`（証明済み）: ファイルシステムが整合していれば
  （各ファイルの親ディレクトリがすべて存在し、ファイルとディレクトリのパスが重ならない）、
  掃除で消えるファイルは `.DS_Store` だけ。それ以外のファイルはすべて同じ場所に残る。
* ただし掃除の対象を集める `FileManager.enumerator` にオプションが無いため、
  **パッケージ（`.photoslibrary`・`.app`・`.bundle` など）や隠しフォルダ（`.git` など）の中**
  まで入り込み、その中の空ディレクトリもゴミ箱へ送る。写真ファイルは消えないが、
  パッケージの内部構造が壊れる。反例は `counterexample_package`。
* `cleanupFixed_respects_packages`（証明済み）: パッケージ・隠しフォルダの配下を対象から
  外せば、それらの中には一切手を付けない。
-/

namespace Imanage

def isDSStore (p : Path) : Bool := p.getLast? == some ".DS_Store"

/-- 直下に `.DS_Store` 以外のファイルか、サブディレクトリがあるか（`contentsOfDirectory` の判定） -/
def hasMeaningfulChild (fs : FS) (d : Path) : Bool :=
  fs.files.any (fun e => e.1.dropLast == d && !isDSStore e.1) ||
  fs.dirs.any (fun q => q.dropLast == d && q != d)

def cleanupStep (fs : FS) (d : Path) : FS :=
  if fs.dirs.contains d && !hasMeaningfulChild fs d then trashItem fs d else fs

/-- `dirs` は深い順に並べ替え済みの、掃除対象のディレクトリ一覧 -/
def cleanup (fs : FS) (dirs : List Path) : FS := dirs.foldl cleanupStep fs

/-- 整合性: ファイル・ディレクトリの親（ルート以外の真の接頭辞）はすべてディレクトリとして
存在し、ファイルのパスはディレクトリではない -/
def Closed (fs : FS) : Prop :=
  (∀ e ∈ fs.files, ∀ i, 0 < i → i < e.1.length → e.1.take i ∈ fs.dirs) ∧
  (∀ e ∈ fs.files, e.1 ∉ fs.dirs) ∧
  (∀ q ∈ fs.dirs, ∀ i, 0 < i → i < q.length → q.take i ∈ fs.dirs)

theorem isUnder_iff (d p : Path) : isUnder d p = true ↔ ∃ r, p = d ++ r := by
  unfold isUnder
  rw [List.isPrefixOf_iff_prefix]
  constructor
  · rintro ⟨r, h⟩; exact ⟨r, h.symm⟩
  · rintro ⟨r, h⟩; exact ⟨r, h.symm⟩

/-- 掃除の 1 ステップでゴミ箱へ行くファイルは `.DS_Store` だけ -/
theorem trashed_only_dsstore (fs : FS) (d : Path) (hC : Closed fs) (hd : d ∈ fs.dirs)
    (hm : hasMeaningfulChild fs d = false) (e : Path × Photo) (he : e ∈ fs.files)
    (hu : isUnder d e.1 = true) : isDSStore e.1 = true := by
  obtain ⟨r, hr⟩ := (isUnder_iff d e.1).mp hu
  simp only [hasMeaningfulChild, Bool.or_eq_false_iff, List.any_eq_false] at hm
  obtain ⟨hmf, hmd⟩ := hm
  -- r は空でない（ファイルのパスはディレクトリ d と一致しない）
  have hr0 : r ≠ [] := by
    intro h; subst h; simp at hr; exact hC.2.1 e he (hr ▸ hd)
  match r, hr0 with
  | [c], _ =>
    -- 直下のファイル
    have hpar : e.1.dropLast = d := by rw [hr]; simp
    have := hmf e he
    simp only [hpar, beq_self_eq_true, Bool.true_and, Bool.not_eq_eq_eq_not, Bool.not_true] at this
    simpa using this
  | c :: c' :: cs, _ =>
    -- もっと深いファイル: 直下のサブディレクトリ d ++ [c] が存在し、hm に反する
    exfalso
    have hlen : d.length + 1 < e.1.length := by rw [hr]; simp
    have hq := hC.1 e he (d.length + 1) (by omega) hlen
    have htake : e.1.take (d.length + 1) = d ++ [c] := by
      rw [hr, List.take_append]; simp [List.take_of_length_le]
    rw [htake] at hq
    have := hmd (d ++ [c]) hq
    simp at this

/-- `trashItem` の後も残るパスの接頭辞は残る -/
theorem prefix_survives (d p : Path) (i : Nat) (hp : isUnder d p = false) :
    isUnder d (p.take i) = false := by
  cases hq : isUnder d (p.take i)
  · rfl
  · exfalso
    obtain ⟨r, hr⟩ := (isUnder_iff d _).mp hq
    have : isUnder d p = true := by
      rw [isUnder_iff]
      refine ⟨r ++ p.drop i, ?_⟩
      rw [← List.append_assoc, ← hr, List.take_append_drop]
    rw [hp] at this; cases this

/-- 掃除の 1 ステップは整合性を保つ -/
theorem cleanupStep_closed (fs : FS) (d : Path) (hC : Closed fs) : Closed (cleanupStep fs d) := by
  unfold cleanupStep
  split
  · obtain ⟨h1, h2, h3⟩ := hC
    refine ⟨?_, ?_, ?_⟩
    · intro e he i hi0 hil
      simp only [trashItem, List.mem_filter, Bool.not_eq_true'] at he ⊢
      exact ⟨h1 e he.1 i hi0 hil, prefix_survives d e.1 i he.2⟩
    · intro e he hmem
      simp only [trashItem, List.mem_filter] at he hmem
      exact h2 e he.1 hmem.1
    · intro q hq i hi0 hil
      simp only [trashItem, List.mem_filter, Bool.not_eq_true'] at hq ⊢
      exact ⟨h3 q hq.1 i hi0 hil, prefix_survives d q i hq.2⟩
  · exact hC

theorem cleanupStep_keeps (fs : FS) (d : Path) (hC : Closed fs) (e : Path × Photo)
    (he : e ∈ fs.files) (hn : isDSStore e.1 = false) : e ∈ (cleanupStep fs d).files := by
  unfold cleanupStep
  split
  · rename_i h
    simp only [Bool.and_eq_true, Bool.not_eq_true', List.contains_iff_mem] at h
    simp only [trashItem, List.mem_filter, Bool.not_eq_true']
    refine ⟨he, ?_⟩
    cases hu : isUnder d e.1
    · rfl
    · rw [trashed_only_dsstore fs d hC h.1 h.2 e he hu] at hn; cases hn
  · exact he

/-- **定理 8**: 整合したファイルシステムでは、掃除のあとも `.DS_Store` 以外のファイルは
すべて同じパスに残る（どんな対象一覧・どんな順序でも） -/
theorem cleanup_keeps_photos : ∀ (dirs : List Path) (fs : FS), Closed fs →
    ∀ e ∈ fs.files, isDSStore e.1 = false → e ∈ (cleanup fs dirs).files
  | [], _, _, _, he, _ => he
  | d :: ds, fs, hC, e, he, hn => by
    simp only [cleanup, List.foldl_cons]
    exact cleanup_keeps_photos ds (cleanupStep fs d) (cleanupStep_closed fs d hC) e
      (cleanupStep_keeps fs d hC e he hn) hn

/-! ## 反例: パッケージの中の空フォルダまでゴミ箱へ送る -/

/-- `~/Pictures` をドロップ。写真ライブラリ（パッケージ）の中に空のフォルダがある -/
def fsPkg : FS :=
  { files := [(["Pictures", "Photos Library.photoslibrary", "database", "Photos.sqlite"], 9)]
    dirs := [["Pictures"], ["Pictures", "Photos Library.photoslibrary"],
             ["Pictures", "Photos Library.photoslibrary", "database"],
             ["Pictures", "Photos Library.photoslibrary", "resources"],
             ["Pictures", "Photos Library.photoslibrary", "resources", "derivatives"]]
    trash := [] }

/-- 現行: 列挙にオプションが無いので、パッケージ内のディレクトリも深い順に対象になる -/
def dirsPkgCurrent : List Path :=
  [["Pictures", "Photos Library.photoslibrary", "resources", "derivatives"],
   ["Pictures", "Photos Library.photoslibrary", "database"],
   ["Pictures", "Photos Library.photoslibrary", "resources"],
   ["Pictures", "Photos Library.photoslibrary"],
   ["Pictures"]]

theorem counterexample_package :
    (cleanup fsPkg dirsPkgCurrent).isDir ["Pictures", "Photos Library.photoslibrary", "resources"] = false ∧
    (cleanup fsPkg dirsPkgCurrent).isDir
      ["Pictures", "Photos Library.photoslibrary", "resources", "derivatives"] = false := by
  decide +kernel

/-! ## 修正案: パッケージ・隠しフォルダの配下を対象から外す -/

/-- パッケージ・隠しフォルダの名前か（モデルでは拡張子と先頭のドットで判定） -/
def isOpaqueName (c : Name) : Bool :=
  c.toList.head? == some '.' ||
    [".photoslibrary", ".app", ".bundle", ".lrdata", ".cocatalog"].any (fun t => t.toList.isSuffixOf c.toList)

/-- `root` より下の要素に、パッケージ・隠しフォルダが含まれるか -/
def insideOpaque (root p : Path) : Bool := (p.drop root.length).any isOpaqueName

def cleanupFixed (fs : FS) (root : Path) (dirs : List Path) : FS :=
  cleanup fs (dirs.filter (fun d => !insideOpaque root d))

/-- 掃除でゴミ箱へ送るディレクトリの配下には、ほかのディレクトリが無い -/
theorem no_dir_below (fs : FS) (d : Path) (hC : Closed fs) (hm : hasMeaningfulChild fs d = false)
    (q : Path) (hq : q ∈ fs.dirs) (hu : isUnder d q = true) : q = d := by
  obtain ⟨r, hr⟩ := (isUnder_iff d q).mp hu
  simp only [hasMeaningfulChild, Bool.or_eq_false_iff, List.any_eq_false] at hm
  have hmd := hm.2
  match r with
  | [] => simpa using hr
  | [c] =>
    exfalso
    have := hmd q hq
    subst hr
    simp at this
  | c :: c' :: cs =>
    exfalso
    have hlen : d.length + 1 < q.length := by rw [hr]; simp
    have hq' := hC.2.2 q hq (d.length + 1) (by omega) hlen
    have htake : q.take (d.length + 1) = d ++ [c] := by
      rw [hr, List.take_append]; simp [List.take_of_length_le]
    rw [htake] at hq'
    have := hmd (d ++ [c]) hq'
    simp at this

theorem cleanup_keeps_opaque (root p : Path) (hp : insideOpaque root p = true) :
    ∀ (dirs : List Path) (fs : FS), (∀ d ∈ dirs, insideOpaque root d = false) →
      Closed fs → p ∈ fs.dirs → p ∈ (cleanup fs dirs).dirs
  | [], _, _, _, h => h
  | d :: ds, fs, hds, hC, hpd => by
    simp only [cleanup, List.foldl_cons]
    refine cleanup_keeps_opaque root p hp ds (cleanupStep fs d)
      (fun d' h => hds d' (List.mem_cons_of_mem _ h)) (cleanupStep_closed fs d hC) ?_
    unfold cleanupStep
    split
    · rename_i h
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at h
      simp only [trashItem, List.mem_filter, Bool.not_eq_true']
      refine ⟨hpd, ?_⟩
      cases hu : isUnder d p
      · rfl
      · exfalso
        have := no_dir_below fs d hC h.2 p hpd hu
        subst this
        rw [hds p List.mem_cons_self] at hp; cases hp
    · exact hpd

/-- **定理 9**: 修正版の掃除は、パッケージ・隠しフォルダの中のディレクトリ（およびそれ自身）を
1 つも消さない（中のファイルは定理 8 により `.DS_Store` 以外すべて残る） -/
theorem cleanupFixed_respects_packages (fs : FS) (root : Path) (dirs : List Path) (hC : Closed fs)
    (p : Path) (hp : insideOpaque root p = true) (hpd : p ∈ fs.dirs) :
    p ∈ (cleanupFixed fs root dirs).dirs := by
  apply cleanup_keeps_opaque root p hp _ fs _ hC hpd
  intro d hd
  simp only [List.mem_filter, Bool.not_eq_true'] at hd
  exact hd.2

/-- 修正版で反例を再確認: 写真ライブラリの中は変わらない -/
example : (cleanupFixed fsPkg ["Pictures"] dirsPkgCurrent).dirs = fsPkg.dirs := by decide +kernel

end Imanage
