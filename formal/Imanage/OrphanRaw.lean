/-!
# CLI `imanage -d`（孤立 RAW 削除）の判定

`DeleteCommand` は `dir_structure()` でルーズファイルを `jpg/` `raw/` に振り分けてから
`jremove()` で「`jpg/`・`retouch/` に同じ stem のファイルが無い RAW と .xmp」を
ゴミ箱へ送る（`src/imanage/core.py`）。

期待される仕様: **同じ撮影の現像済み画像（JPG・HEIC など）が残っている RAW は消さない。**

CLI の JPG 拡張子は `JPG/JPEG/JPE/JFIF`（大文字・小文字のみ）で、HEIC/HEIF を含まない
（GUI 版 `ImanageExtensions.jpg` は heic/heif を含む）。そのため HEIC で撮る機種
（キヤノン・ソニーの HEIF 記録、iPhone の ProRAW + HEIC）では `jpg/` が空のままになり、
**すべての RAW が孤立扱いでゴミ箱へ送られる**。

ファイル名は Python の `os.path.splitext` の結果（stem, 拡張子）として与える。
-/

namespace Imanage.Orphan

/-- `str.lower()`（カーネルで評価できるよう Char 単位で定義） -/
def lower (s : String) : String := String.ofList (s.toList.map Char.toLower)

structure FileName where
  stem : String
  ext : String   -- ドットなし
deriving Repr, DecidableEq

def cliJpgExts : List String := ["JPG", "JPEG", "JPE", "JFIF", "jpg", "jpeg", "jpe", "jfif"]
def cliRawExts : List String := ["ARW", "arw", "CR3", "cr3", "DNG", "dng", "NEF", "nef", "RAF", "raf"]

/-- `dir_structure()`: 拡張子で振り分け（大文字小文字を区別した `ext in set`） -/
def jpgDir (fs : List FileName) : List FileName := fs.filter (fun f => cliJpgExts.contains f.ext)
def rawDir (fs : List FileName) : List FileName :=
  fs.filter (fun f => cliRawExts.contains f.ext || lower f.ext == "xmp")

/-- `jremove()`: raw/ のうち、jpg/ に同じ stem が無い RAW と .xmp をゴミ箱へ -/
def jremove (fs : List FileName) : List FileName :=
  let jStems := (jpgDir fs).map (·.stem)
  (rawDir fs).filter (fun f =>
    (cliRawExts.contains (lower f.ext) || lower f.ext == "xmp") && !jStems.contains f.stem)

/-- 仕様側の「現像済み画像」（GUI 版と同じく HEIC/HEIF を含め、大文字小文字を区別しない） -/
def isImage (f : FileName) : Bool :=
  ["jpg", "jpeg", "jpe", "jfif", "heic", "heif"].contains (lower f.ext)

/-- 仕様: ゴミ箱へ送る RAW/XMP について、同じ撮影（stem の先頭が一致）の画像が無いこと -/
def respectsSpec (fs : List FileName) : Bool :=
  (jremove fs).all fun r => !(fs.any fun g => isImage g && (r.stem == g.stem || (r.stem.toList.take (g.stem.length + 1) == (g.stem ++ ".").toList)))

/-- 反例 1（HEIF 記録のミラーレス）: HEIC と ARW の組で ARW がゴミ箱へ -/
theorem counterexample_heic :
    jremove [⟨"DSC00001", "HEIC"⟩, ⟨"DSC00001", "ARW"⟩] = [⟨"DSC00001", "ARW"⟩] ∧
    respectsSpec [⟨"DSC00001", "HEIC"⟩, ⟨"DSC00001", "ARW"⟩] = false := by decide +kernel

/-- 反例 2（iPhone ProRAW）: HEIC と DNG の組で DNG がゴミ箱へ -/
theorem counterexample_proraw :
    jremove [⟨"IMG_0001", "HEIC"⟩, ⟨"IMG_0001", "DNG"⟩] = [⟨"IMG_0001", "DNG"⟩] := by decide +kernel

/-- 反例 3（darktable 形式のサイドカー `DSC00001.ARW.xmp`）: RAW は残るのに、
その編集内容（サイドカー）だけがゴミ箱へ -/
theorem counterexample_darktable_sidecar :
    jremove [⟨"DSC00001", "JPG"⟩, ⟨"DSC00001", "ARW"⟩, ⟨"DSC00001.ARW", "xmp"⟩]
      = [⟨"DSC00001.ARW", "xmp"⟩] ∧
    respectsSpec [⟨"DSC00001", "JPG"⟩, ⟨"DSC00001", "ARW"⟩, ⟨"DSC00001.ARW", "xmp"⟩] = false := by
  decide +kernel

/-- 反例 4（拡張子の表記ゆれ `.Jpg`）: JPG と認識されず、ペアの RAW がゴミ箱へ -/
theorem counterexample_mixed_case :
    jremove [⟨"DSC00001", "Jpg"⟩, ⟨"DSC00001", "ARW"⟩] = [⟨"DSC00001", "ARW"⟩] := by decide +kernel

/-- 通常の JPG + RAW のペアなら消さない（現行実装でも OK） -/
example : jremove [⟨"DSC00001", "JPG"⟩, ⟨"DSC00001", "ARW"⟩, ⟨"DSC00002", "ARW"⟩]
    = [⟨"DSC00002", "ARW"⟩] := by decide +kernel

end Imanage.Orphan
