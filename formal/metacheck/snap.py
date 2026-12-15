"""ディレクトリ配下の全ファイルについて、メタデータ（exiftool）・画素ハッシュ・バイトハッシュ・btime を記録する"""
import sys, os, json, hashlib, subprocess
from PIL import Image
root = sys.argv[1]
out = {}
files = sorted(os.path.join(d, f) for d, _, fs in os.walk(root) for f in fs if f != ".DS_Store")
meta = {}
if files:
    r = subprocess.run(["exiftool", "-j", "-a", "-G1", "-n", "-struct", "--File:all", "--System:all", "--ExifTool:all", *files],
                       capture_output=True, text=True)
    for m in json.loads(r.stdout or "[]"):
        meta[m.pop("SourceFile")] = m
for p in files:
    st = os.stat(p)
    rec = {"bytes": hashlib.md5(open(p, "rb").read()).hexdigest(), "btime_ns": None, "meta": meta.get(p, {})}
    try:
        rec["btime"] = st.st_birthtime
    except AttributeError:
        pass
    try:
        with Image.open(p) as im:
            rec["pixels"] = hashlib.md5(im.convert("RGB").tobytes()).hexdigest()
    except Exception:
        rec["pixels"] = None
    out[os.path.relpath(p, root)] = rec
json.dump(out, sys.stdout, ensure_ascii=False)
