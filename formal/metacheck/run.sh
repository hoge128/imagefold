#!/bin/zsh
# メタデータ保全チェック: 自作素材（exiftool で EXIF/GPS/IPTC/XMP を付与）に CLI コマンドを実行し、
# 全ファイルのメタデータ・画素・btime を前後で比べる。HOME とゴミ箱は作業ディレクトリ内に閉じる。
# 使い方: metacheck/run.sh <作業ディレクトリ> <Python> [pair] -- <imanage の引数...>
W=${1:?作業ディレクトリ}; PY=${2:?python}; shift 2; F=${0:A:h}
PAIR=""; if [ "$1" = "pair" ]; then PAIR=1; shift; fi; [ "$1" = "--" ] && shift
d=$W/case.$(date +%s%N); mkdir -p $W
$F/make_fixture.sh $d DSC00001 $PY >/dev/null 2>&1
rm_thumb=$d/.thumb.jpg; [ -f $rm_thumb ] && mv $rm_thumb $W/.thumb.$(date +%s%N).jpg
if [ -n "$PAIR" ]; then mkdir -p $d/jpg $d/raw; mv $d/DSC00001.JPG $d/DSC00001H.HEIC $d/jpg/; mv $d/DSC00001.ARW $d/DSC00001.xmp $d/raw/; fi
$PY -I $F/snap.py $d > $d.before.json
echo all | IMANAGE_SANDBOX=$W IMANAGE_REAL_XMP=1 $PY -I $F/harness.py $d "$@" -y > $d.log 2>&1
$PY -I $F/snap.py $d > $d.after.json
echo "################ imanage $*"; $PY -I $F/compare.py $d.before.json $d.after.json
