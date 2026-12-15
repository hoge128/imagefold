"""モデル（cases.txt）と実コード（out.txt）の結果を項目ごとに比べる"""
import sys
# --fold: 大文字小文字を区別しない FS 用。実コード側のパスを小文字に揃えて比べる
FOLD = "--fold" in sys.argv
if FOLD: sys.argv.remove("--fold")
NAMES = ["番号","初期ファイル","初期ディレクトリ","計画","外部の変更","実行後ファイル","実行結果","ジャーナル","undo後ファイル","ゴミ箱","undo結果"]
def norm(i, v):
    if FOLD and i in (5, 7, 8): v = v.lower()
    if i in (5, 8): return sorted(x for x in v.split(";") if x)
    if i == 9: return sorted(x for x in v.split(";") if x)
    return v
exp = {l.split("|")[0]: l.rstrip("\n").split("|") for l in open(sys.argv[1])}
got = {l.split("|")[0]: l.rstrip("\n").split("|") for l in open(sys.argv[2])}
ndiff = 0; kinds = {}
for n, g in got.items():
    e = exp[n]
    bad = [i for i in range(5, 11) if norm(i, e[i]) != norm(i, g[i])]
    if bad:
        ndiff += 1
        key = tuple(NAMES[i] for i in bad)
        kinds.setdefault(key, []).append(n)
print(f"比較 {len(got)} 件 / 不一致 {ndiff} 件")
for key, ns in sorted(kinds.items(), key=lambda kv: -len(kv[1])):
    print(f"\n不一致の項目 {key}: {len(ns)} 件  例: {ns[:5]}")
    n = ns[0]; e, g = exp[n], got[n]
    for i in range(1, 5): print(f"   {NAMES[i]}: {e[i]}")
    for i in range(5, 11):
        mark = "≠" if norm(i, e[i]) != norm(i, g[i]) else "="
        print(f"   {mark} {NAMES[i]}: モデル [{e[i]}]  実コード [{g[i]}]")
