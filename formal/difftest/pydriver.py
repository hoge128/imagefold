"""Python 版 journal.execute_undo の差分テスト。
モデルの「実行後ファイル」を実ファイルで用意し、外部の変更を加え、モデルのジャーナルで undo する。
send2trash は作業用ゴミ箱への移動に差し替え（本物のゴミ箱は使わない）。"""
import sys, os, shutil, re, logging
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "src"))
work, trash = sys.argv[1], sys.argv[2]
os.makedirs(trash, exist_ok=True)
import imanage.journal as J
seq = [0]
def fake_trash(p):
    seq[0] += 1
    shutil.move(p, os.path.join(trash, f"{seq[0]:06d}"))
J.send2trash = fake_trash
msgs = []
class H(logging.Handler):
    def emit(self, r): msgs.append(r.getMessage())
logging.getLogger("imanage.journal").addHandler(H()); logging.getLogger("imanage.journal").setLevel(logging.INFO)
J.JOURNAL_PATH = os.path.join(work, "_journal.json")  # 本物のジャーナルに触れない

def items(s): return [x for x in s.split(";") if x]
def files_of(root):
    out = []
    for d, _, fs in os.walk(root):
        for f in fs:
            if f.startswith("_journal") or f == ".DS_Store": continue
            p = os.path.join(d, f); out.append(f"{os.path.relpath(p, root)}={open(p).read()}")
    return ";".join(sorted(out))

for line in sys.stdin:
    f = line.rstrip("\n").split("|")
    n = f[0]; base = os.path.join(work, "c" + n); os.makedirs(base)
    for d in items(f[2]): os.makedirs(os.path.join(base, d), exist_ok=True)
    # 実行後の状態: 初期ディレクトリ + ジャーナルの mkdir + 実行後ファイル
    acts = []
    for a in items(f[7]):
        t, rest = a.split(":", 1)
        if t == "mkdir":
            os.makedirs(os.path.join(base, rest), exist_ok=True); acts.append({"type": "mkdir", "path": os.path.join(base, rest)})
        else:
            s, d = rest.split(">"); acts.append({"type": "move", "src": os.path.join(base, s), "dest": os.path.join(base, d)})
    for it in items(f[5]):
        p, v = it.split("="); os.makedirs(os.path.dirname(os.path.join(base, p)), exist_ok=True)
        open(os.path.join(base, p), "w").write(v)
    # 外部の変更（モデルと同じ規則）
    for e in items(f[4]):
        if e.startswith("add:"):
            p, v = e[4:].split("="); full = os.path.join(base, p)
            if not os.path.exists(full):
                try:
                    os.makedirs(os.path.dirname(full), exist_ok=True); open(full, "w").write(v)
                except OSError: pass
        else:
            a, b = e[4:].split(">"); fa, fb = os.path.join(base, a), os.path.join(base, b)
            if os.path.isfile(fa) and not os.path.exists(fb) and os.path.isdir(os.path.dirname(fb)):
                os.rename(fa, fb)
    tb = set(os.listdir(trash)); msgs.clear()
    err = ""
    j = J.Journal(); j.actions = acts
    try:
        j.execute_undo()
    except Exception as ex:
        err = f"例外 {type(ex).__name__}"
    new = sorted(set(os.listdir(trash)) - tb)
    trashed = []
    for t in new:
        tp = os.path.join(trash, t)
        if os.path.isdir(tp): trashed += [x.split("=")[1] for x in items(files_of(tp))]
        else: trashed.append(open(tp).read())
    last = next((m for m in reversed(msgs) if "取り消し完了" in m), "")
    succ = re.search(r"(\d+) 件成功", last); skip = re.search(r"(\d+) 件スキップ", last)
    res = f"{succ.group(1) if succ else '?'},{skip.group(1) if skip else 0}" + (f" {err}" if err else "")
    print("|".join(f[:8] + [files_of(base), ";".join(sorted(trashed, key=int)), res]))
