"""
journal — 操作の履歴と undo 実行モジュール

通常実行時: 実行を始める **前に** 操作の開始を履歴ファイルへ書き（書けなければ実行しない）、
副作用（ファイル移動・削除・サイドカー作成・ディレクトリ作成）を行うたびに追記する。
途中で落ちても、そこまでの記録は残る。

undo 時: 履歴のうち、まだ取り消していない最新の操作を逆順に取り消し、その操作にだけ印を付ける。

以前は全件の処理が終わってから 1 つのファイル（last_operation.json）に上書き保存していたため、
途中終了・保存失敗の後の undo が 1 つ前の操作を取り消していた
（formal/Imanage/JournalFlow.lean・AppFlow.lean の反例。修正後のモデルは stepFix・stepH）。

履歴ファイルはアプリ（app/Imanage/Core/Journal.swift の JournalFile）と同じ形式の JSON Lines:
  {"t":"begin","op":ID,"at":日時} / {"t":"action","op":ID,"type":…,"src":…,"dest":…,"path":…}
  / {"t":"undone","op":ID}
"move" には、動かす前の "size"・"srcModified"・"srcBirth"（ナノ秒）も付く。
"""
import datetime
import json
import os
import sys
import tempfile
import threading
import logging
import uuid

from send2trash import send2trash
from imanage.i18n import _

logger = logging.getLogger("imanage.journal")

HISTORY_PATH = os.path.expanduser("~/.local/state/imanage/operations.jsonl")
# 古い形式（1 操作だけを上書き保存していたファイル）。見つけたら履歴へ移す
LEGACY_PATH = os.path.expanduser("~/.local/state/imanage/last_operation.json")
# 履歴に残す操作の数。これを超えたら、新しい操作を始めるときに古いものから捨てる
KEEP_OPERATIONS = 30

# 動かす前の大きさ・更新日時・作成日時（btime_utils.get_origin）
_ORIGIN_KEYS = ("size", "srcModified", "srcBirth")

_current = None
_file_lock = threading.Lock()


class JournalWriteError(Exception):
    """操作の記録を書けなかった。取り消せない変更を増やさないよう、処理を止める"""


def _append_line(obj: dict) -> None:
    line = json.dumps(obj, ensure_ascii=False, sort_keys=True) + "\n"
    try:
        with _file_lock:
            os.makedirs(os.path.dirname(HISTORY_PATH), exist_ok=True)
            with open(HISTORY_PATH, "a", encoding="utf-8") as f:
                f.write(line)
                f.flush()
                os.fsync(f.fileno())
    except OSError as e:
        raise JournalWriteError(str(e)) from e


def _read_lines() -> list[dict]:
    """履歴の行を読む。壊れた行（書きかけで落ちた最後の行など）は読み飛ばす"""
    try:
        with open(HISTORY_PATH, "r", encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return []
    out = []
    for line in text.splitlines():
        try:
            d = json.loads(line)
        except ValueError:
            continue
        if isinstance(d, dict) and isinstance(d.get("t"), str) and isinstance(d.get("op"), str):
            out.append(d)
    return out


def operations() -> list[dict]:
    """すべての操作（古い順）: {"id", "actions", "undone"}"""
    ops: list[dict] = []
    index: dict[str, dict] = {}
    for d in _read_lines():
        t, op = d["t"], d["op"]
        if t == "begin":
            index[op] = {"id": op, "actions": [], "undone": False}
            ops.append(index[op])
        elif t == "action" and op in index and isinstance(d.get("type"), str):
            index[op]["actions"].append(
                {k: d[k] for k in ("type", "src", "dest", "path") + _ORIGIN_KEYS if k in d})
        elif t == "undone" and op in index:
            index[op]["undone"] = True
    return ops


def latest_live() -> "dict | None":
    """まだ取り消していない操作のうち最新のもの。何も記録していない操作
    （すべてスキップされた・開始直後に終わった）は、取り消すものが無いので飛ばす"""
    _migrate_legacy()
    live = [o for o in operations() if not o["undone"] and o["actions"]]
    return live[-1] if live else None


def mark_undone(op: str) -> None:
    _append_line({"t": "undone", "op": op})


def _write_atomic(text: str) -> None:
    d = os.path.dirname(HISTORY_PATH)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".operations.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, HISTORY_PATH)
    except BaseException:
        if os.path.exists(tmp):
            send2trash(tmp)
        raise


def _migrate_legacy() -> None:
    """古い形式のファイルが残っていれば、未取り消しの操作を履歴の先頭へ移し、
    古いファイルは名前を変えて残す。移せなければそのまま残す（次回また試す）"""
    if not os.path.isfile(LEGACY_PATH):
        return
    try:
        with open(LEGACY_PATH, "r", encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        data = None
    if isinstance(data, dict) and not data.get("undone") and data.get("actions"):
        op = "legacy-" + uuid.uuid4().hex
        lines = [{"t": "begin", "op": op, "at": "legacy"}]
        lines += [dict(a, t="action", op=op) for a in data["actions"] if isinstance(a, dict)]
        try:
            with _file_lock:
                os.makedirs(os.path.dirname(HISTORY_PATH), exist_ok=True)
                old = ""
                if os.path.isfile(HISTORY_PATH):
                    with open(HISTORY_PATH, "r", encoding="utf-8") as f:
                        old = f.read()
                _write_atomic("".join(
                    json.dumps(l, ensure_ascii=False, sort_keys=True) + "\n" for l in lines) + old)
        except OSError:
            return
    moved = LEGACY_PATH + ".migrated"
    try:
        if os.path.exists(moved):
            send2trash(moved)
        os.replace(LEGACY_PATH, moved)
    except OSError:
        pass


def _compact() -> None:
    """操作が多くなったら、新しい KEEP_OPERATIONS 件だけを残して書き直す（失敗しても続ける）"""
    ops = operations()
    if len(ops) <= KEEP_OPERATIONS:
        return
    keep = {o["id"] for o in ops[-KEEP_OPERATIONS:]}
    try:
        with _file_lock:
            _write_atomic("".join(
                json.dumps(d, ensure_ascii=False, sort_keys=True) + "\n"
                for d in _read_lines() if d["op"] in keep))
    except OSError:
        pass


class Journal:
    """1 回の操作の記録。op があれば、記録するたびに履歴ファイルへ追記する"""

    def __init__(self, op: "str | None" = None):
        self._lock = threading.Lock()
        self.actions: list[dict] = []
        self.op = op

    def _record(self, action: dict) -> None:
        with self._lock:
            self.actions.append(action)
        if self.op is not None:
            _append_line(dict(action, t="action", op=self.op))

    def record_move(self, src: str, dest: str, origin: "dict | None" = None) -> None:
        """origin は、動かす前に調べた日時（動かした後では分からない）"""
        self._record({
            **(origin or {}),
            "type": "move",
            "src": os.path.abspath(src),
            "dest": os.path.abspath(dest),
        })

    def record_trash(self, path: str) -> None:
        self._record({"type": "trash", "path": os.path.abspath(path)})

    def record_sidecar_created(self, path: str) -> None:
        self._record({"type": "sidecar_created", "path": os.path.abspath(path)})

    def record_mkdir(self, path: str) -> None:
        self._record({"type": "mkdir", "path": os.path.abspath(path)})

    def execute_undo(self) -> bool:
        """操作を逆順に取り消す。途中で止めたとき（Ctrl-C・ディスクが外れた）は False"""
        from imanage.btime_utils import btime_safe_move, restore_times
        from imanage.progress import make_bar
        from imanage import transfer

        session = transfer.start()
        session.watch(*self.paths())
        stopped: "transfer.Stopped | None" = None

        reversed_actions = list(reversed(self.actions))
        success = 0
        skipped = 0
        trashed = 0
        kept: list[str] = []

        with session.finishing_current(), make_bar(reversed_actions, desc=_("操作の取り消し")) as bar:
            for action in bar:
                try:
                    session.check()
                except transfer.Stopped as e:
                    stopped = e
                    break
                t = action["type"]
                display = os.path.basename(action.get("dest", action.get("path", "")))
                bar.set_postfix_str(display, refresh=False)

                if t == "move":
                    src = action["src"]
                    dest = action["dest"]
                    if not os.path.exists(dest):
                        logger.warning(_("スキップ（ファイルが見つかりません）: {path}").format(path=dest))
                        skipped += 1
                        continue
                    if os.path.exists(src):
                        logger.warning(_("スキップ（移動先に既に存在）: {path}").format(path=src))
                        skipped += 1
                        continue
                    src_dir = os.path.dirname(src)
                    if os.path.basename(src) != os.path.basename(dest):
                        logger.warning(_("スキップ（移動失敗）: {path}").format(path=dest))
                        skipped += 1
                        continue
                    try:
                        os.makedirs(src_dir, exist_ok=True)
                        moved = btime_safe_move(dest, src_dir)
                    except OSError as e:
                        # ディスクが外れたのなら、次の check で止まる
                        logger.warning(_("スキップ（移動失敗）: {path}: {e}").format(path=dest, e=e))
                        skipped += 1
                        continue
                    if moved:
                        if all(k in action for k in _ORIGIN_KEYS):
                            restore_times(moved, {k: action[k] for k in _ORIGIN_KEYS})
                        logger.debug(_("戻し: {src} -> {dest}").format(src=dest, dest=src_dir))
                        success += 1
                    else:
                        logger.warning(_("スキップ（移動失敗）: {path}").format(path=dest))
                        skipped += 1

                elif t == "trash":
                    logger.info(_("ゴミ箱に移動済み: {path} — macOS のゴミ箱から手動で復元してください").format(path=action['path']))
                    trashed += 1

                elif t == "sidecar_created":
                    path = action["path"]
                    if os.path.exists(path):
                        try:
                            send2trash(path)
                            logger.debug(_("ゴミ箱へ移動: {path}").format(path=path))
                            success += 1
                        except Exception as e:
                            logger.warning(_("スキップ（ゴミ箱移動失敗）: {path}: {e}").format(path=path, e=e))
                            skipped += 1
                    else:
                        logger.warning(_("スキップ（ファイルが見つかりません）: {path}").format(path=path))
                        skipped += 1

                elif t == "mkdir":
                    path = action["path"]
                    if not os.path.isdir(path):
                        continue
                    # 作ったフォルダでも、後から写真などが入っていればゴミ箱へ送らない
                    if not _is_effectively_empty(path):
                        kept.append(path)
                        continue
                    try:
                        send2trash(path)
                        logger.debug(_("ディレクトリをゴミ箱へ移動: {path}").format(path=path))
                    except Exception as e:
                        logger.warning(_("スキップ（ゴミ箱移動失敗）: {path}: {e}").format(path=path, e=e))

        # 知らせるのはファイルが直接入っているフォルダだけ（子を残したために残った親は除く）
        reported = _reportable_kept(kept)
        for path in reported:
            logger.warning(_("ファイルが残っているため、フォルダ {path} は残しました").format(path=path))

        parts = [_("{n} 件成功").format(n=success)]
        if skipped:
            parts.append(_("{n} 件スキップ").format(n=skipped))
        if trashed:
            parts.append(_("{n} 件要手動復元（ゴミ箱）").format(n=trashed))
        if reported:
            parts.append(_("フォルダ {n} 個を残しました").format(n=len(reported)))
        # 最後の 1 件の途中で外れたときも、取り消し済みにしない
        volume = session.lost_volume()
        if stopped is None and volume is not None:
            stopped = transfer.Stopped(_("ディスク「{name}」が外れたため止めました").format(name=volume))
        if stopped is not None:
            logger.error(_("{reason}（取り消しの途中: {parts}）").format(
                reason=stopped, parts=_("／").join(parts)))
            logger.error(_("もう一度 imanage --undo を実行すると、続きから戻します"))
            return False
        logger.info(_("取り消し完了（{parts}）").format(parts=_("／").join(parts)))
        return True

    def paths(self) -> list[str]:
        return [a[k] for a in self.actions for k in ("src", "dest", "path") if k in a]


# Finder が作るだけのファイル。これしか無いフォルダは空とみなす
_IGNORABLE = {".DS_Store"}


def _is_effectively_empty(path: str) -> bool:
    """フォルダの中身が無い（.DS_Store だけの場合も含む）なら True。読めなければ False。"""
    try:
        return all(name in _IGNORABLE for name in os.listdir(path))
    except OSError:
        return False


def _reportable_kept(kept: list[str]) -> list[str]:
    """残したフォルダのうち、ファイルが直接入っているものだけを返す。
    中身が .DS_Store と「同じく残したフォルダ」だけのものは、子を残した結果
    空にならなかっただけなので除く。読めないフォルダは念のため返す。"""
    kept_set = set(kept)
    out = []
    for path in kept:
        try:
            names = os.listdir(path)
        except OSError:
            out.append(path)
            continue
        if any(n not in _IGNORABLE and os.path.join(path, n) not in kept_set for n in names):
            out.append(path)
    return out


def init_journal() -> "Journal":
    """操作の開始を履歴へ書き、その操作のジャーナルを返す。
    書けなければ JournalWriteError（呼び出し側は実行しない）"""
    global _current
    _migrate_legacy()
    _compact()
    op = uuid.uuid4().hex
    _append_line({"t": "begin", "op": op,
                  "at": datetime.datetime.now(datetime.timezone.utc).isoformat()})
    _current = Journal(op)
    return _current


def get_journal() -> "Journal | None":
    """現在のジャーナルを返す（未初期化なら None）"""
    return _current


def _skip_blocked(op: dict) -> None:
    """外れたディスクをもうつながないとき、その操作をとばして、それより前を取り消せるようにする"""
    if not sys.stdin.isatty():
        return
    try:
        answer = input(_("このディスクをもうつながない場合は、この操作をとばせます（写真は動かしません）。とばしますか？ [y/N]: "))
    except (EOFError, KeyboardInterrupt):
        return
    if answer.strip().lower() == "y":
        try:
            mark_undone(op["id"])
            logger.info(_("操作を 1 つとばしました。写真は動かしていません"))
        except JournalWriteError as e:
            logger.error(_("操作の記録を書けません: {e}").format(e=e))


def execute_undo_from_file() -> bool:
    """履歴のうち、まだ取り消していない最新の操作を取り消す。最後まで取り消せなければ False"""
    from imanage.transfer import missing_volume
    op = latest_live()
    if op is None:
        logger.info(_("取り消す操作がありません"))
        return True
    j = Journal()
    j.actions = op["actions"]
    # 外れたまま取り消すと、何も戻らないのに「取り消し済み」になり、つなぎ直しても戻せなくなる
    volume = missing_volume(j.paths())
    if volume is not None:
        logger.error(_("ディスク「{name}」がつながっていないため、取り消せません。つないでから、もう一度お試しください").format(name=volume))
        _skip_blocked(op)
        return False
    if not j.execute_undo():
        return False
    # 印はこの操作にだけ付ける。付けられなくても、もう一度 undo すると
    # 戻し済みの移動はスキップになるだけで、写真は動かない
    try:
        mark_undone(op["id"])
    except JournalWriteError as e:
        logger.error(_("操作の記録を書けません: {e}").format(e=e))
    return True
