"""
transfer — 写真を動かす処理の共通部分（アプリの FileOrganizer・ConnectedVolumes に合わせた動作）

- Ctrl-C は「処理中の 1 件を終えてから止める」。もう一度押すと、その場で中断する
- ディスクが外れたら、残りも失敗するだけなので、残りに触れずに止める
- 1 件の失敗では止めずに次へ進む。空き容量が無くなったときは止める
"""
import errno
import logging
import os
import signal
import threading
from contextlib import contextmanager

from imanage.btime_utils import LeftAsPartial
from imanage.i18n import _

logger = logging.getLogger("imanage.transfer")

# ディスクがつながる場所
VOLUMES_DIR = "/Volumes"


class Stopped(Exception):
    """残りに触れずに、途中で止めた。メッセージは利用者に見せる理由"""

    def __init__(self, reason: str, by_user: bool = False):
        super().__init__(reason)
        self.by_user = by_user


def visible_names(directory: str) -> list[str]:
    """フォルダの中の名前。隠しファイルは除く。
    macOS が ExFAT などに作る付属ファイル（`._写真名`）を写真として扱うと、
    本体を動かしたときに一緒に無くなり、「ファイルが無い」で失敗する。"""
    return [name for name in os.listdir(directory) if not name.startswith(".")]


def _volume_name(path: str) -> str | None:
    """path のあるディスクの名前。内蔵ディスクなど、VOLUMES_DIR の外なら None"""
    prefix = VOLUMES_DIR + "/"
    return path[len(prefix):].split("/", 1)[0] or None if path.startswith(prefix) else None


def _volume_device(name: str) -> tuple[int | None, bool]:
    """(ディスクの番号, 無くなったか)。権限が無くて調べられないだけなら (None, False)"""
    try:
        return os.stat(os.path.join(VOLUMES_DIR, name)).st_dev, False
    except OSError as e:
        return None, e.errno == errno.ENOENT


def missing_volume(paths) -> str | None:
    """paths のあるディスクのうち、いまつながっていないものの名前"""
    for name in dict.fromkeys(_volume_name(p) for p in paths):
        if name is not None and _volume_device(name)[1]:
            return name
    return None


class Session:
    """1 回の実行の状態"""

    def __init__(self):
        self.stop_requested = False
        self.moved = 0
        self.errors = 0
        self._devices: dict[str, int | None] = {}

    def watch(self, *paths: str) -> None:
        """使うディスクを覚える。外れた直後は VOLUMES_DIR に空のフォルダがしばらく残るので、
        有無だけでなくディスクの番号も比べる"""
        for path in paths:
            name = _volume_name(os.path.abspath(path))
            if name is not None and name not in self._devices:
                self._devices[name] = _volume_device(name)[0]

    def lost_volume(self) -> str | None:
        for name, device in self._devices.items():
            now, is_missing = _volume_device(name)
            if is_missing or (now is not None and now != device):
                return name
        return None

    def check(self) -> None:
        """次の 1 件を始める前に呼ぶ。止めるときは Stopped"""
        if self.stop_requested:
            raise Stopped(_("途中で止めました"), by_user=True)
        volume = self.lost_volume()
        if volume is not None:
            raise Stopped(_("ディスク「{name}」が外れたため止めました").format(name=volume))

    def failed(self, path: str, error: OSError) -> None:
        """1 件の失敗を知らせる。残りも失敗するだけのときは Stopped"""
        if isinstance(error, LeftAsPartial):
            # 写真の場所が分からなくならないよう、止めるときも必ず知らせる
            logger.error(str(error))
        volume = self.lost_volume()
        if volume is not None:
            raise Stopped(_("ディスク「{name}」が外れたため止めました").format(name=volume)) from error
        self.errors += 1
        if not isinstance(error, LeftAsPartial):
            logger.error(_("移動できませんでした: {path}: {e}").format(path=path, e=error))
        if error.errno == errno.ENOSPC:
            raise Stopped(_("空き容量が足りなくなったため途中で止めました")) from error

    @contextmanager
    def finishing_current(self):
        """この中での Ctrl-C は、処理中の 1 件を終えてから止める合図にする"""
        old = signal.getsignal(signal.SIGINT)
        if threading.current_thread() is not threading.main_thread() or old in (None, signal.SIG_IGN):
            yield
            return

        def on_sigint(_signum, _frame):
            if self.stop_requested:
                raise KeyboardInterrupt
            self.stop_requested = True
            # 出力の途中に割り込むことがあるので、logging を通さずに書く
            os.write(2, ("\n" + _("処理中の 1 件を終えてから止めます…") + "\n").encode("utf-8"))

        signal.signal(signal.SIGINT, on_sigint)
        signal.siginterrupt(signal.SIGINT, False)  # コピー中のシステムコールを失敗させない
        try:
            yield
        finally:
            signal.signal(signal.SIGINT, old)


_current = Session()


def start() -> Session:
    global _current
    _current = Session()
    return _current


def current() -> Session:
    return _current
