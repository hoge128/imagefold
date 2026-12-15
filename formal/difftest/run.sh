#!/bin/zsh
# 差分テスト: Lean モデルの期待値と、アプリ（Swift）・CLI（Python）の実コードの結果を突き合わせる。
# 使い方: difftest/run.sh <作業ディレクトリ> <Python（send2trash・tqdm 等が入ったもの）>
# 作業ディレクトリに使い捨てのディスクイメージを作り、そこで実行する（ゴミ箱もイメージ内に閉じる）。
set -e
W=${1:?作業ディレクトリ}; PY=${2:?python}; F=${0:A:h:h}; APP=$F/../app/Imanage
mkdir -p $W
(cd $F && lake build diffgen >/dev/null && .lake/build/bin/diffgen 3000 > $W/cases.txt)
mkdir -p $W/drv && cp $F/difftest/driver.swift $W/drv/main.swift
swiftc -O -o $W/driver $APP/Core/FileOrganizer.swift $APP/Core/BTimeUtils.swift $APP/Core/Journal.swift \
  $APP/Core/ImanageConfig.swift $APP/Models/Plan.swift $W/drv/main.swift
hdiutil create -quiet -size 512m -fs APFS -volname IMDIFF -type SPARSE $W/img
hdiutil attach -quiet -nobrowse -mountpoint $W/mnt $W/img.sparseimage
trap 'hdiutil detach -quiet $W/mnt' EXIT
$W/driver $W/mnt swift < $W/cases.txt > $W/out_swift.txt
echo "== Swift（FileOrganizer.execute + Journal.executeUndo）"; python3 $F/difftest/cmp.py $W/cases.txt $W/out_swift.txt
$PY -I $F/difftest/pydriver.py $W/mnt/py $W/mnt/pytrash < $W/cases.txt > $W/out_py.txt 2>/dev/null
python3 - $W <<'PY'
import os, sys
W = sys.argv[1]
same = lambda plan: all(os.path.basename(m.split(">")[0]) == os.path.basename(m.split(">")[1]) for m in plan.split(";") if m)
for s, d in [("cases.txt", "cases_same.txt"), ("out_py.txt", "out_py_same.txt")]:
    open(f"{W}/{d}", "w").writelines(l for l in open(f"{W}/{s}") if same(l.split("|")[3]))
PY
echo "== Python（journal.execute_undo、移動元と移動先のファイル名が同じケース）"; python3 $F/difftest/cmp.py $W/cases_same.txt $W/out_py_same.txt

# 大文字小文字だけが違う名前を含むケース（Fold.lean のモデル。既定の APFS は大文字小文字を区別しない）
(cd $F && .lake/build/bin/diffgen fold 3000 > $W/fcases.txt)
$W/driver $W/mnt fold < $W/fcases.txt > $W/out_fswift.txt
echo "== Swift（大文字小文字を区別しない FS）"; python3 $F/difftest/cmp.py --fold $W/fcases.txt $W/out_fswift.txt
$PY -I $F/difftest/pydriver.py $W/mnt/fpy $W/mnt/fpytrash < $W/fcases.txt > $W/out_fpy.txt 2>/dev/null
python3 - $W <<'PY'
import os, sys
W = sys.argv[1]
b = os.path.basename
ci = lambda plan: all(b(m.split(">")[0]).lower() == b(m.split(">")[1]).lower() for m in plan.split(";") if m)
for s, d in [("fcases.txt", "fcases_ci.txt"), ("out_fpy.txt", "out_fpy_ci.txt")]:
    open(f"{W}/{d}", "w").writelines(l for l in open(f"{W}/{s}") if ci(l.split("|")[3]))
PY
echo "== Python（大文字小文字を区別しない FS）"; python3 $F/difftest/cmp.py --fold $W/fcases_ci.txt $W/out_fpy_ci.txt
