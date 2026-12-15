"""
btime_utils — macOS btime (st_birthtime) 保全ユーティリティ

ポリシー: imanage はいかなる操作においてもファイルの btime を変更してはならない。
"""
import os, ctypes, ctypes.util, struct, shutil
import errno as errno_mod
from contextlib import contextmanager

ATTR_BIT_MAP_COUNT = 5
ATTR_CMN_CRTIME    = 0x00000200


class _attrlist(ctypes.Structure):
    _fields_ = [
        ("bitmapcount", ctypes.c_uint16), ("reserved", ctypes.c_uint16),
        ("commonattr",  ctypes.c_uint32), ("volattr",  ctypes.c_uint32),
        ("dirattr",     ctypes.c_uint32), ("fileattr", ctypes.c_uint32),
        ("forkattr",    ctypes.c_uint32),
    ]


def get_btime(path: str) -> float | None:
    try:
        return os.stat(path).st_birthtime
    except AttributeError:
        return None


def _libc():
    return ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)


def get_btime_ns(path: str) -> tuple[int, int] | None:
    """macOS 専用: getattrlist(2) で birthtime を (秒, ナノ秒) のまま読む。
    st_birthtime（float）は 100ns 程度の誤差が出るため、書き戻しにはこちらを使う。"""
    attrs = _attrlist()
    attrs.bitmapcount = ATTR_BIT_MAP_COUNT
    attrs.commonattr  = ATTR_CMN_CRTIME
    buf = ctypes.create_string_buffer(4 + 16)  # u_int32_t length + timespec
    ret = _libc().getattrlist(path.encode("utf-8"), ctypes.byref(attrs), buf, len(buf), 0)
    if ret != 0:
        return None
    sec, nsec = struct.unpack_from("qq", buf.raw, 4)
    return sec, nsec


def set_btime(path: str, btime: "float | tuple[int, int]") -> None:
    """macOS 専用: setattrlist(2) で birthtime を設定する。
    btime は get_btime() の float か、get_btime_ns() の (秒, ナノ秒)。"""
    libc = _libc()
    attrs = _attrlist()
    attrs.bitmapcount = ATTR_BIT_MAP_COUNT
    attrs.commonattr  = ATTR_CMN_CRTIME
    if isinstance(btime, tuple):
        sec, nsec = btime
    else:
        sec, nsec = int(btime), int((btime - int(btime)) * 1_000_000_000)
    buf = struct.pack("qq", sec, nsec)  # timespec: tv_sec + tv_nsec (各 8 bytes)
    ret = libc.setattrlist(path.encode("utf-8"), ctypes.byref(attrs), buf, len(buf), 0)
    if ret != 0:
        errno = ctypes.get_errno()
        raise OSError(errno, os.strerror(errno), path)


@contextmanager
def preserve_btime(path: str):
    """btime を保存してブロック終了後に復元するコンテキストマネージャ"""
    btime = get_btime_ns(path)
    try:
        yield
    finally:
        if btime is not None:
            try:
                set_btime(path, btime)
            except Exception:
                pass  # 復元失敗は silent fail（処理継続を優先）


RENAME_EXCL = 0x00000004  # <stdio.h>: 移動先が既にあれば EEXIST で失敗する


def _rename_excl(src: str, dst: str) -> None:
    """上書きしない改名。確認と改名の間に別のプロセスが dst を作っても上書きしない。"""
    libc = _libc()
    ret = libc.renamex_np(src.encode("utf-8"), dst.encode("utf-8"), ctypes.c_uint(RENAME_EXCL))
    if ret != 0:
        errno = ctypes.get_errno()
        raise OSError(errno, os.strerror(errno), dst)


def btime_safe_move(src: str, dst_dir: str) -> str | None:
    """src を既存のディレクトリ dst_dir の中へ、同じファイル名のまま移動する。

    戻り値は移動後のパス。移動しなかったときは None:
      - dst_dir がディレクトリとして存在しない（別名への改名はしない）
      - dst_dir に同名のものが既にある（上書きしない）
    同じボリューム内では改名だけなので btime は変わらない（書き戻しもしない）。
    別のボリュームへはコピーになるため、btime をナノ秒のまま書き戻す。"""
    if not os.path.isdir(dst_dir):
        return None
    final = os.path.join(dst_dir, os.path.basename(src))
    if os.path.lexists(final):
        return None
    try:
        _rename_excl(src, final)
        return final
    except OSError as e:
        if e.errno == errno_mod.EEXIST:
            return None
        if e.errno != errno_mod.EXDEV:
            raise
    # 別のボリューム: コピーしてから元を消す（shutil.move と同じ）。
    # このときだけ「確認と移動の間に作られた同名ファイル」を上書きしうる。
    btime = get_btime_ns(src)
    shutil.move(src, final)
    if btime is not None:
        try:
            set_btime(final, btime)
        except Exception:
            pass
    return final
