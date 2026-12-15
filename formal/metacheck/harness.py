"""imanage CLI を隔離環境で実行するハーネス。
- HOME を作業用フォルダに向け、本物のジャーナル・設定に触れない
- send2trash を「作業用フォルダ内の trash/ へ移動」に差し替え、本物のゴミ箱を汚さない
- XMP 書き込みは無効化（ゴミ箱判定とは無関係のため）
使い方: python harness.py <作業ディレクトリ> <imanage の引数...>
"""
import os, sys, shutil
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "src"))
SP = os.environ.get("IMANAGE_SANDBOX") or sys.exit("IMANAGE_SANDBOX（作業ディレクトリ）を指定してください")
os.environ["HOME"] = os.path.join(SP, "home")
os.makedirs(os.environ["HOME"], exist_ok=True)
TRASH = os.path.join(SP, "trash")
os.makedirs(TRASH, exist_ok=True)

import send2trash
def fake_trash(path):
    dst = os.path.join(TRASH, f"{len(os.listdir(TRASH)):03d}_" + os.path.basename(path))
    shutil.move(path, dst)
    print(f"[TRASH] {path} -> {dst}")
send2trash.send2trash = fake_trash
import imanage.journal as J
J.send2trash = fake_trash
import imanage.xmp_handler as X
if not os.environ.get("IMANAGE_REAL_XMP"):
    X.write_exif_to_xmp = lambda *a, **k: None

from imanage import core
# IMANAGE_INTERRUPT_AFTER=N: N 回移動したところで Ctrl-C（KeyboardInterrupt）を起こす
_n = int(os.environ.get("IMANAGE_INTERRUPT_AFTER", "-1"))
if _n >= 0:
    _orig = core.btime_safe_move
    _count = [0]
    def _wrapped(src, dst):
        if _count[0] >= _n:
            raise KeyboardInterrupt
        _count[0] += 1
        return _orig(src, dst)
    core.btime_safe_move = _wrapped
os.chdir(sys.argv[1])
sys.argv = ["imanage"] + sys.argv[2:]
core.main()
