"""
btime_utils — macOS btime (st_birthtime) 保全ユーティリティ

ポリシー: imanage はいかなる操作においてもファイルの btime を変更してはならない。
"""
import os, ctypes, ctypes.util, stat, struct, shutil, uuid
import errno as errno_mod
from contextlib import contextmanager

from imanage.i18n import _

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


class LeftAsPartial(OSError):
    """移動を終えられず、元の場所へも戻せなかった。写真は隠しファイル（filename）として残っている"""


def _rename_no_replace(src: str, dst: str) -> None:
    """上書きしない改名。dst が既にあれば FileExistsError、別のボリュームなら EXDEV。
    ExFAT などは RENAME_EXCL に対応しないので、確かめてから改名する。"""
    try:
        _rename_excl(src, dst)
    except OSError as e:
        if e.errno not in (errno_mod.ENOTSUP, errno_mod.EINVAL):
            raise
        if os.path.lexists(dst):
            raise FileExistsError(errno_mod.EEXIST, os.strerror(errno_mod.EEXIST), dst) from None
        os.rename(src, dst)


def _restore_btime(path: str, btime: tuple[int, int] | None) -> None:
    if btime is not None:
        try:
            set_btime(path, btime)
        except Exception:
            pass  # 復元できなくても移動は成立している


def _discard_partial(partial: str) -> None:
    """書きかけのファイルをゴミ箱へ送る（失敗しても、隠しファイルが残るだけ）"""
    from send2trash import send2trash
    try:
        # 元の写真がロックされていると書きかけにもロックが付き、そのままではゴミ箱へ送れない
        os.chflags(partial, os.lstat(partial).st_flags & ~(stat.UF_IMMUTABLE | stat.UF_APPEND),
                   follow_symlinks=False)
        send2trash(partial)
    except Exception:
        pass


def _move_across_volumes(src: str, final: str) -> None:
    """別のボリュームへ移動する。隠しファイルの名前で移し切ってから、正式な名前に変える。
    途中で終了したりディスクが外れたりしても、元の写真はそのまま残り、移動先に正しい名前の
    壊れた写真（次の実行で「同名ファイルあり」とスキップされる）はできない。
    final が既にあれば FileExistsError（元の写真は元の場所に残る）。"""
    btime = get_btime_ns(src)
    size = os.lstat(src).st_size
    partial = os.path.join(os.path.dirname(final), ".imanage-{}.partial".format(uuid.uuid4()))
    moved = False
    try:
        shutil.move(src, partial)
        moved = True
        _restore_btime(partial, btime)
        _rename_no_replace(partial, final)
    except BaseException:  # Ctrl-C でも片付ける
        if os.path.lexists(partial):
            # 元を消し終えた直後に中断されると、moved は False でも写真は partial にしか無い
            only_copy = moved or (os.path.isdir(os.path.dirname(src)) and not os.path.lexists(src)
                                  and os.lstat(partial).st_size == size)
            if only_copy:
                _put_back(partial, src, btime)
            else:
                _discard_partial(partial)
        raise


def _put_back(partial: str, src: str, btime: tuple[int, int] | None) -> None:
    """partial を元の場所へ戻す。ここでも隠しファイルの名前で移し切ってから、元の名前に変える。
    戻せなければ、写真がどこにあるかを伝える。"""
    back = os.path.join(os.path.dirname(src), os.path.basename(partial))
    try:
        shutil.move(partial, back)
        _restore_btime(back, btime)
        _rename_no_replace(back, src)
    except BaseException as e:  # もう一度 Ctrl-C が押されたときも、場所は伝える
        kept = partial if os.path.lexists(partial) else back
        raise LeftAsPartial(errno_mod.EIO, _("移動を終えられませんでした。写真は隠しファイルとして残っています"), kept) from e


def get_origin(path: str) -> dict | None:
    """動かす前の大きさ・更新日時・作成日時（ナノ秒）。ジャーナルの "move" にそのまま入れる。
    リンクなど、ふつうのファイルでないものは None。"""
    try:
        st = os.lstat(path)
    except OSError:
        return None
    btime = get_btime_ns(path)
    if not stat.S_ISREG(st.st_mode) or btime is None:
        return None
    return {"size": st.st_size, "srcModified": st.st_mtime_ns,
            "srcBirth": btime[0] * 1_000_000_000 + btime[1]}


def _is_truncated(value: int, original: int) -> bool:
    """value が original の端数を切り捨てた値か（ExFAT は 10 ミリ秒、HFS+ は 1 秒、FAT は 2 秒単位）"""
    return any(original - original % unit == value
               for unit in (10_000_000, 1_000_000_000, 2_000_000_000))


def restore_times(path: str, origin: dict) -> None:
    """元の場所へ戻した写真の日時を、動かす前の値（get_origin）に揃える。
    ExFAT などを経由すると端数が切り捨てられて戻ってくるため。
    移動した後に編集された写真の更新日時は変えない。"""
    now = get_origin(path)
    if now is None or now == origin:
        return
    modified, birth = origin["srcModified"], origin["srcBirth"]
    untouched = now["size"] == origin["size"] and (
        abs(now["srcModified"] - modified) < 1_000_000 or _is_truncated(now["srcModified"], modified))
    try:
        # 更新日時を先に直す（作成日時より前の更新日時を入れると、作成日時も変わるため）
        if untouched and now["srcModified"] != modified:
            os.utime(path, ns=(os.stat(path).st_atime_ns, modified))
        if untouched or _is_truncated(now["srcBirth"], birth):
            set_btime(path, divmod(birth, 1_000_000_000))
    except OSError:
        pass  # 日時を揃えられなくても、写真は戻っている


def btime_safe_move(src: str, dst_dir: str) -> str | None:
    """src を既存のディレクトリ dst_dir の中へ、同じファイル名のまま移動する。

    戻り値は移動後のパス。移動しなかったときは None:
      - dst_dir がディレクトリとして存在しない（別名への改名はしない）
      - dst_dir に同名のものが既にある（上書きしない）
    同じボリューム内では改名だけなので btime は変わらない（書き戻しもしない）。
    別のボリュームへはコピーになるため、btime をナノ秒のまま書き戻す（_move_across_volumes）。"""
    if not os.path.isdir(dst_dir):
        return None
    final = os.path.join(dst_dir, os.path.basename(src))
    if os.path.lexists(final):
        return None
    try:
        try:
            _rename_no_replace(src, final)
        except OSError as e:
            if e.errno != errno_mod.EXDEV:
                raise
            _move_across_volumes(src, final)
    except FileExistsError:
        return None
    return final
