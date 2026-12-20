#!/usr/bin/ python3
import os, sys, shutil, glob, argparse
import unicodedata
from imanage.btime_utils import btime_safe_move, get_origin
from imanage import transfer as _transfer
from imanage.transfer import visible_names
from imanage import journal as _journal
from imanage.i18n import _
from collections import deque
from datetime import datetime

try:
    import tomllib
except ImportError:
    import tomli as tomllib

import logging
from imanage.progress import make_bar

logger = logging.getLogger("imanage.core")


def load_config():
    default = {"organize": {"hierarchy": ["maker", "model", "date"], "destination": None, "xmp_pair": "raw"}}

    if getattr(sys, 'frozen', False):
        bundled = os.path.join(sys._MEIPASS, "imanage", "config.toml")
    else:
        bundled = os.path.join(os.path.dirname(__file__), "config.toml")
    global_path = os.path.expanduser("~/.config/imanage/config.toml")
    local_path = os.path.join(os.getcwd(), ".imanage.toml")

    config = default.copy()
    for cfg_path in [bundled, global_path, local_path]:
        if os.path.isfile(cfg_path):
            with open(cfg_path, "rb") as f:
                loaded = tomllib.load(f)
            for key, value in loaded.items():
                if key in config and isinstance(config[key], dict) and isinstance(value, dict):
                    config[key].update(value)
                else:
                    config[key] = value
    return config


def _sanitize_component(value: str) -> str:
    """フォルダ名として使う値のうち、空・"."・".." を "Unknown" に置き換える"""
    return "Unknown" if value in ("", ".", "..") else value


def get_exif_fields(jpg_path):
    from PIL import Image
    TAGS = {
        "maker": 271,
        "model": 272,
        "creator": 315,
        "lens": 42036,
        "focal_length": 37386,
        "shutter_speed": 33434,
    }
    result = {}
    try:
        img = Image.open(jpg_path)
        exif_data = img._getexif() or {}
    except Exception:
        exif_data = {}

    for field, tag_id in TAGS.items():
        val = exif_data.get(tag_id)
        if val is None:
            result[field] = "Unknown"
        elif field == "focal_length":
            try:
                result[field] = "{}mm".format(int(float(val)))
            except Exception:
                result[field] = str(val)
        elif field == "shutter_speed":
            try:
                fval = float(val)
                if fval >= 1:
                    result[field] = "{}s".format(int(fval))
                else:
                    result[field] = "1/{}s".format(int(round(1 / fval)))
            except Exception:
                result[field] = str(val)
        else:
            result[field] = str(val).strip().replace("\x00", "").replace("/", "-").replace(" ", "_") or "Unknown"

    # フォルダ名になる値: 空・"."・".." はフォルダとして意味を持ってしまうので Unknown にする
    # （".." だと出力先の外に出る。formal/Imanage/PathSafety.lean）
    for field in TAGS:
        result[field] = _sanitize_component(result[field])

    # 撮影日時: EXIF DateTimeOriginal(36867) → DateTimeDigitized(36868) → btime
    exif_date = exif_data.get(36867) or exif_data.get(36868)
    if exif_date:
        try:
            result["date"] = datetime.strptime(str(exif_date)[:19], "%Y:%m:%d %H:%M:%S").strftime(date_format)
        except Exception:
            exif_date = None
    if not exif_date:
        stat = os.stat(jpg_path)
        try:
            timestamp = stat.st_birthtime
        except AttributeError:
            timestamp = stat.st_mtime
        try:
            result["date"] = datetime.fromtimestamp(timestamp).strftime(date_format)
        except (OSError, OverflowError, ValueError):
            result["date"] = "Unknown"

    return result


RETOUCH_KEYWORDS = ["Lightroom", "Photoshop", "Capture One", "DxO", "Luminar", "ON1", "Darktable", "RawTherapee", "GIMP", "Affinity"]


def is_retouched(jpg_path):
    from PIL import Image
    try:
        exif = Image.open(jpg_path)._getexif() or {}
        software = str(exif.get(305, ""))
        return any(kw.lower() in software.lower() for kw in RETOUCH_KEYWORDS)
    except Exception:
        return False


def _resolve_fields(file_path, stem, exif_cache):
    if stem in exif_cache:
        return exif_cache[stem]
    # キャッシュにない場合（JPG 対応なし RAW など）はファイル自身から直接 EXIF を読む
    return get_exif_fields(file_path)


def build_exif_cache(jpg_dir_path):
    cache = {}
    if not os.path.isdir(jpg_dir_path):
        return cache
    files = visible_names(jpg_dir_path)
    with make_bar(files, desc=_("EXIFキャッシュ")) as bar:
        for _file in bar:
            stem, dot_ext = os.path.splitext(_file)
            if dot_ext.lstrip(".").lower() not in target_jpg_extensions:
                continue
            file_path = os.path.join(jpg_dir_path, _file)
            if not os.path.isfile(file_path):
                continue
            bar.set_postfix_str(_file, refresh=False)
            cache[stem] = get_exif_fields(file_path)
    return cache


def _xmp_pair_is_jpg() -> bool:
    return _config.get("organize", {}).get("xmp_pair", "raw") == "jpg"


class BaseCommand:
    yes: bool = False
    needs_global_confirm: bool = True
    def setup(self): pass
    def preview(self): pass
    def execute(self): pass
    def teardown(self): pass


class OrganizeCommand(BaseCommand):
    def __init__(self, recursive: bool = False, dest_spec: str | None = None):
        # dest_spec: None=in-place, ''=config の destination, str=CLI 指定パス
        self.recursive = recursive
        self.dest_spec = dest_spec
        self.dest_root: str | None = None
        self.targets: list[str] = []
        self.iCons: list = []
        self._exif_caches: dict[str, dict] = {}

    def _resolve_dest_root(self) -> str | None:
        if self.dest_spec is None:
            return None
        if self.dest_spec == '':
            dest = _config.get("organize", {}).get("destination")
            if not dest:
                logger.error(_("config に [organize] destination が未設定です。~/.config/imanage/config.toml に destination を追加するか -O DEST のように CLI で指定してください。"))
                sys.exit(2)
            return os.path.abspath(os.path.expanduser(dest))
        return os.path.abspath(os.path.expanduser(self.dest_spec))

    def _preview_single(self, path: str, hierarchy: list[str]):
        all_exts = target_jpg_extensions | target_raw_extensions
        loose = [f for f in visible_names(path)
                 if os.path.isfile(os.path.join(path, f))
                 and (os.path.splitext(f)[1].lstrip('.').lower() in all_exts
                      or os.path.splitext(f)[1].lower() == '.xmp')]
        hierarchy = _config.get("organize", {}).get("hierarchy", ["date"])
        logger.info(_("[処理内容]"))
        if loose:
            # JPG → RAW → XMP の順で処理することで XMP が同名 JPG の EXIF を参照できるようにソート
            loose_sorted = sorted(loose, key=lambda f: (
                0 if os.path.splitext(f)[1].lstrip('.').lower() in target_jpg_extensions
                else 2 if os.path.splitext(f)[1].lower() == '.xmp'
                else 1, f
            ))
            loose_exif = {}
            dest_groups = {}
            with make_bar(loose_sorted, desc=_("EXIFスキャン")) as bar:
                for f in bar:
                    bar.set_postfix_str(f, refresh=False)
                    ext = os.path.splitext(f)[1].lstrip('.').lower()
                    fp = os.path.join(path, f)
                    stem = os.path.splitext(f)[0]
                    if ext in target_jpg_extensions:
                        try:
                            loose_exif[stem] = get_exif_fields(fp)
                        except Exception:
                            pass
                        dir_name = retouch_dir_name if is_retouched(fp) else jpg_dir_name
                    elif ext == 'xmp':
                        dir_name = jpg_dir_name if _xmp_pair_is_jpg() else raw_dir_name
                    else:
                        dir_name = raw_dir_name
                    fields = _resolve_fields(fp, stem, loose_exif)
                    dest_key = os.path.join(*[fields.get(h, "Unknown") for h in hierarchy], dir_name)
                    dest_groups[dest_key] = dest_groups.get(dest_key, 0) + 1
            self._exif_caches[path] = loose_exif
            logger.info("  " + _("ルーズファイル {n} 件を振り分け後、以下へ整理します:").format(n=len(loose)))
            for dest, count in sorted(dest_groups.items()):
                logger.info("    {}/  ({})".format(dest, _("({count} 件)").format(count=count)))
            return

        jpg_dir = os.path.join(path, jpg_dir_name)
        retouch_dir = os.path.join(path, retouch_dir_name)
        exif_cache = build_exif_cache(jpg_dir)
        if os.path.isdir(retouch_dir):
            exif_cache.update(build_exif_cache(retouch_dir))
        self._exif_caches[path] = exif_cache

        all_files = []
        for dir_path, dir_name in [
            (os.path.join(path, jpg_dir_name), jpg_dir_name),
            (os.path.join(path, raw_dir_name), raw_dir_name),
            (os.path.join(path, retouch_dir_name), retouch_dir_name),
        ]:
            if not os.path.isdir(dir_path):
                continue
            for f in visible_names(dir_path):
                if os.path.isfile(os.path.join(dir_path, f)):
                    all_files.append((dir_path, dir_name, f))

        if not all_files:
            logger.info("  " + _("整理対象のファイルがありません"))
            return

        parts_of = []
        for dir_path, dir_name, f in all_files:
            fields = _resolve_fields(os.path.join(dir_path, f), os.path.splitext(f)[0], exif_cache)
            parts_of.append([fields.get(h, "Unknown") for h in hierarchy])
        # 実行（date_organize）と同じ基準。出力先を指定したときは関係しない
        base = path if self.dest_root is not None else _organize_base(path, parts_of)
        if base != path:
            logger.info("  " + _("整理済みのフォルダとみなし、{base} を基準にします").format(base=base))
        dest_groups = {}
        unchanged = 0
        for (dir_path, dir_name, f), parts in zip(all_files, parts_of):
            dest_dir = os.path.join(base, *parts, dir_name)
            if self.dest_root is None and \
                    _norm_component(os.path.abspath(dest_dir)) == _norm_component(os.path.abspath(dir_path)):
                unchanged += 1
                continue
            dest_key = os.path.relpath(dest_dir, path) if base != path else os.path.join(*parts, dir_name)
            dest_groups[dest_key] = dest_groups.get(dest_key, 0) + 1
        if unchanged:
            logger.info("  " + _("{n} 件は既に整理先にあるため移動しません").format(n=unchanged))
        if not dest_groups:
            return

        total = sum(dest_groups.values())
        logger.info("  " + _("{total} 件のファイルを以下へ整理します:").format(total=total))
        for dest, count in sorted(dest_groups.items()):
            logger.info("    {}/  ({})".format(dest, _("({count} 件)").format(count=count)))

    def preview(self):
        self.dest_root = self._resolve_dest_root()
        hierarchy = _config.get("organize", {}).get("hierarchy", ["date"])
        logger.info(_("[処理内容]"))
        dest_label = self.dest_root if self.dest_root else _("(各ディレクトリ内・in-place)")
        logger.info("  " + _("整理先: {dest_label}").format(dest_label=dest_label))

        if self.recursive:
            self.targets = find_organize_targets(os.getcwd())
            if not self.targets:
                logger.info("  " + _("整理対象ディレクトリが見つかりませんでした"))
                return
            logger.info("  " + _("対象ディレクトリ: {n} 件\n").format(n=len(self.targets)))
            for t in self.targets:
                rel = os.path.relpath(t, os.getcwd())
                logger.info(f"  [{rel}]")
                self._preview_single(t, hierarchy)
        else:
            self.targets = [os.getcwd()]
            self._preview_single(os.getcwd(), hierarchy)

    def setup(self):
        self.config = _config
        if not self.targets:
            self.targets = [os.getcwd()] if not self.recursive else find_organize_targets(os.getcwd())
        if not self.targets:
            logger.info(_("整理対象ディレクトリが見つかりませんでした"))
            sys.exit(0)
        for target in self.targets:
            iCon = dir_structure(path=target, sort_existing=True)
            if iCon is not None:
                self.iCons.append((iCon, target))

    def execute(self):
        for iCon, target in self.iCons:
            iCon.date_organize(
                self.config,
                exif_cache=self._exif_caches.get(target),
                dest_root=self.dest_root,
            )

    def teardown(self):
        from send2trash import send2trash
        for iCon, _ in self.iCons:
            for d in [iCon.jpg_dir_path, iCon.raw_dir_path, iCon.retouch_dir_path]:
                if not (os.path.isdir(d) and _journal._is_effectively_empty(d)):
                    continue
                try:
                    os.rmdir(d)
                except OSError:  # .DS_Store だけが残っている
                    try:
                        send2trash(d)
                    except OSError:
                        pass


class DeleteCommand(BaseCommand):
    def preview(self):
        path = os.getcwd()
        jpg_dir = os.path.join(path, jpg_dir_name)
        raw_dir = os.path.join(path, raw_dir_name)
        logger.info(_("[処理内容]"))
        if not (os.path.isdir(jpg_dir) and os.path.isdir(raw_dir)):
            logger.info("  " + _("ファイルを振り分けます"))
            logger.info(_("    JPG/現像済み → {path}/").format(path=os.path.join(path, jpg_dir_name)))
            logger.info(_("    RAW          → {path}/").format(path=raw_dir))
            logger.info("  " + _("振り分け後、孤立 RAW をゴミ箱に移動します"))
            return
        iCon = imageContainer(path)
        # 実行時の jremove と同じ判定（_find_orphans）で数える
        orphan_files, orphan_xmp = _find_orphans(iCon)
        xmp_note = _(" (XMP サイドカー {n} 件を含む)").format(n=len(orphan_xmp)) if orphan_xmp else ""
        logger.info("  " + _("孤立 RAW {n} 件{xmp_note}をゴミ箱に移動します").format(n=len(orphan_files), xmp_note=xmp_note))
        for f in orphan_files:
            logger.info(f"    {os.path.join(raw_dir, f)}")

    def setup(self):
        self.iCon = dir_structure()
        self.iCon.imagev()

    def execute(self):
        self.iCon.jremove()


class SyncCommand(BaseCommand):
    def preview(self):
        path = os.getcwd()
        jpg_dir = os.path.join(path, jpg_dir_name)
        raw_dir = os.path.join(path, raw_dir_name)
        logger.info(_("[処理内容]"))
        if not (os.path.isdir(jpg_dir) and os.path.isdir(raw_dir)):
            logger.info("  " + _("ファイルを振り分けます"))
            logger.info(_("    JPG/現像済み → {path}/").format(path=jpg_dir))
            logger.info(_("    RAW          → {path}/").format(path=raw_dir))
            logger.info("  " + _("振り分け後、孤立 RAW 削除 + XMP 同期を行います"))
            return
        iCon = imageContainer(path)
        orphan_files = _count_orphan_raws(iCon)
        orphan_stems = {os.path.splitext(f)[0] for f in orphan_files}
        orphan_xmp = [f for f in visible_names(raw_dir)
                      if f.endswith('.xmp') and os.path.splitext(f)[0] in orphan_stems]
        xmp_note = _(" (XMP サイドカー {n} 件を含む)").format(n=len(orphan_xmp)) if orphan_xmp else ""
        logger.info("  " + _("孤立 RAW {n} 件{xmp_note}をゴミ箱に移動します").format(n=len(orphan_files), xmp_note=xmp_note))
        for f in orphan_files:
            logger.info(f"    {os.path.join(raw_dir, f)}")

        # JPG XMP から Rating/Label を読んで同期内容をプレビュー
        from imanage.xmp_handler import read_xmp_meta
        jpg_files = [
            os.path.join(jpg_dir, f) for f in visible_names(jpg_dir)
            if f != ".DS_Store" and os.path.isfile(os.path.join(jpg_dir, f))
            and os.path.splitext(f)[1].lstrip('.').lower() in target_jpg_extensions
        ] if os.path.isdir(jpg_dir) else []
        with_meta = 0
        no_xmp = 0
        no_meta = 0
        with make_bar(jpg_files, desc=_("XMPスキャン")) as bar:
            for fp in bar:
                bar.set_postfix_str(os.path.basename(fp), refresh=False)
                result = read_xmp_meta(fp, meta_target)
                if result is None:
                    no_xmp += 1
                elif any(result.values()):
                    with_meta += 1
                else:
                    no_meta += 1
        logger.info("  " + _("JPG {n} 件の XMP を {raw_dir}/ 配下の .xmp サイドカーへ同期します").format(n=len(jpg_files), raw_dir=raw_dir))
        if with_meta:
            logger.info("    " + _("Rating/Label あり: {n} 件").format(n=with_meta))
        if no_meta:
            logger.info("    " + _("Rating/Label 未設定: {n} 件").format(n=no_meta))
        if no_xmp:
            logger.info("    " + _("XMP なし (未処理): {n} 件").format(n=no_xmp))

    def setup(self):
        self.iCon = dir_structure()
        self.iCon.imagev()

    def execute(self):
        self.iCon.jremove()
        self.iCon.syncmeta()


class DefaultCommand(BaseCommand):
    xmp: bool = False

    def preview(self):
        path = os.getcwd()
        files = [f for f in visible_names(path) if os.path.isfile(os.path.join(path, f))]
        loose_jpg = [f for f in files if os.path.splitext(f)[1].lstrip('.').lower() in target_jpg_extensions]
        loose_raw = [f for f in files if os.path.splitext(f)[1].lstrip('.').lower() in target_raw_extensions]
        logger.info(_("[処理内容]"))
        if loose_jpg:
            retouch_count = 0
            with make_bar(loose_jpg, desc=_("JPGスキャン")) as bar:
                for f in bar:
                    bar.set_postfix_str(f, refresh=False)
                    if is_retouched(os.path.join(path, f)):
                        retouch_count += 1
            normal_count = len(loose_jpg) - retouch_count
            logger.info("  " + _("JPG {n} 件を振り分けます").format(n=len(loose_jpg)))
            if normal_count:
                logger.info("    " + _("通常    → {path}/  ({n} 件)").format(path=os.path.join(path, jpg_dir_name), n=normal_count))
            if retouch_count:
                logger.info("    " + _("現像済み → {path}/  ({n} 件)").format(path=os.path.join(path, retouch_dir_name), n=retouch_count))
        if loose_raw:
            logger.info("  " + _("RAW {n} 件 → {path}/").format(n=len(loose_raw), path=os.path.join(path, raw_dir_name)))

        if self.xmp:
            from imanage.xmp_handler import check_xmp_applied
            xmp_pending = len(loose_jpg)
            xmp_done = 0
            dir_jpg_files = []
            for dn in [jpg_dir_name, retouch_dir_name]:
                dp = os.path.join(path, dn)
                if not os.path.isdir(dp):
                    continue
                for f in visible_names(dp):
                    if os.path.splitext(f)[1].lstrip('.').lower() not in target_jpg_extensions:
                        continue
                    fp = os.path.join(dp, f)
                    if os.path.isfile(fp):
                        dir_jpg_files.append(fp)
            with make_bar(dir_jpg_files, desc=_("XMP確認")) as bar:
                for fp in bar:
                    bar.set_postfix_str(os.path.basename(fp), refresh=False)
                    if check_xmp_applied(fp):
                        xmp_done += 1
                    else:
                        xmp_pending += 1
            if xmp_pending:
                logger.info("  " + _("XMP 書き込み: {n} 件").format(n=xmp_pending))
            if xmp_done:
                logger.info("  " + _("XMP 処理済み: {n} 件 (スキップ)").format(n=xmp_done))

    def setup(self):
        self.iCon = dir_structure()
        all_exts = target_jpg_extensions | target_raw_extensions
        loose = [
            f for f in visible_names(self.iCon.base_dir)
            if os.path.isfile(os.path.join(self.iCon.base_dir, f))
            and os.path.splitext(f)[1].lstrip('.').lower() in all_exts
        ]
        if self.xmp:
            from imanage.xmp_handler import is_already_applied
            xmp_done = is_already_applied(
                [self.iCon.jpg_dir_path, self.iCon.retouch_dir_path],
                self.iCon.raw_dir_path,
                target_jpg_extensions,
            )
            if loose or not xmp_done:
                self.iCon.imagev(write_xmp=True)
            else:
                logger.info(_("既に処理済みです。スキップします。"))
        elif loose:
            self.iCon.imagev(write_xmp=False)


def find_pair_dirs(root: str) -> list:
    result = []
    for dirpath, dirnames, _ in os.walk(root):
        if jpg_dir_name in dirnames and raw_dir_name in dirnames:
            result.append(dirpath)
    return sorted(result)


def _norm_component(c: str) -> str:
    """フォルダ名の比較用。macOS の既定の APFS と同じく、大文字小文字と Unicode の正規化の違いを無視する"""
    return unicodedata.normalize("NFC", c).casefold()


def _organize_base(target: str, parts_list) -> str:
    """その場整理（-o・-ooo）の基準にするフォルダを返す。

    整理済みの撮影フォルダ（例: Pics/SONY/20230807/ に jpg/・raw/）は、次の -ooo で再び対象になる。
    以前はそのフォルダ自身を基準にしたため Pics/SONY/20230807/SONY/20230807/jpg/ へ移し、
    実行のたびに 1 段ずつ深くなっていた（formal/Imanage/CliNesting.lean の nesting_always）。

    target のパスの末尾が、中の写真の階層の値（parts_list のどれか）と同じなら、
    整理済みとみなして、その分だけ上のフォルダを基準にする。そこに入っている写真は
    移動先が今の場所と同じになり、動かない。一致しなければ target のまま。"""
    comps = os.path.abspath(target).split(os.sep)
    for parts in parts_list:
        flat = [c for p in parts for c in str(p).split("/") if c]
        n = len(flat)
        if 0 < n < len(comps) and \
                [_norm_component(c) for c in comps[-n:]] == [_norm_component(c) for c in flat]:
            return os.sep.join(comps[:-n]) or os.sep
    return target


def find_organize_targets(root: str) -> list:
    """loose ファイルまたは jpg/raw サブディレクトリを持つディレクトリを再帰的に列挙する。
    jpg/raw/retouch サブディレクトリ自体には降りない（二重整理を抑止）。"""
    managed = {jpg_dir_name, raw_dir_name, retouch_dir_name}
    all_exts = target_jpg_extensions | target_raw_extensions
    results = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in managed)
        has_loose = any(
            os.path.splitext(f)[1].lstrip('.').lower() in all_exts
            for f in filenames if not f.startswith('.')
        )
        has_pair = (jpg_dir_name in os.listdir(dirpath)
                    and raw_dir_name in os.listdir(dirpath))
        if has_loose or has_pair:
            results.append(dirpath)
    return sorted(results)


def _find_orphans(iCon):
    """raw/ のうち、同じ撮影の現像済み画像が無い RAW と .xmp を返す（ファイル名のリスト 2 つ）。

    現像済み画像として数えるもの:
    - jpg/・retouch/ のファイル（拡張子を問わない）
    - 撮影フォルダ直下に残っている JPG・HEIC など。HEIC は
      dir_structure() で jpg/ へ振り分けられず直下に残るため、ここで拾う
    サイドカーは `X.xmp` と darktable 形式の `X.ARW.xmp` の両方を X の組とみなす。
    """
    image_stems = {os.path.splitext(f)[0] for f in visible_names(iCon.jpg_dir_path)}
    if os.path.isdir(iCon.retouch_dir_path):
        image_stems |= {os.path.splitext(f)[0] for f in visible_names(iCon.retouch_dir_path)}
    image_exts = {e.lower() for e in target_jpg_extensions} | _HEIF_EXTENSIONS
    for f in visible_names(iCon.base_dir):
        stem, dot_ext = os.path.splitext(f)
        if dot_ext.lstrip(".").lower() in image_exts and os.path.isfile(os.path.join(iCon.base_dir, f)):
            image_stems.add(stem)
    raws, xmps = [], []
    for f in sorted(visible_names(iCon.raw_dir_path)):
        stem, dot_ext = os.path.splitext(f)
        ext = dot_ext.lstrip(".").lower()
        if ext in target_raw_extensions:
            bucket = raws
        elif ext == "xmp":
            bucket = xmps
        else:
            continue
        if not _has_developed_image(stem, image_stems):
            bucket.append(f)
    return raws, xmps


def _count_orphan_raws(iCon):
    return _find_orphans(iCon)[0]


def _print_preview(root: str, pair_dirs: list):
    logger.info("\n" + _("対象ディレクトリ: {n} 件\n").format(n=len(pair_dirs)))
    total_orphan = 0
    total_jpg = 0
    total_raw = 0
    for i, pair_dir in enumerate(pair_dirs, 1):
        iCon = imageContainer(pair_dir)
        jpg_count = len([f for f in visible_names(iCon.jpg_dir_path) if os.path.isfile(os.path.join(iCon.jpg_dir_path, f))])
        raw_count = len([f for f in visible_names(iCon.raw_dir_path) if os.path.isfile(os.path.join(iCon.raw_dir_path, f))])
        orphan_files = _count_orphan_raws(iCon)
        rel = os.path.relpath(pair_dir, root)
        line = _("  [{i}] {rel}\n      JPG: {jpg}  RAW: {raw}  孤立RAW: {orphan}").format(
            i=i, rel=rel, jpg=jpg_count, raw=raw_count, orphan=len(orphan_files))
        if orphan_files:
            line += "  → " + " ".join(orphan_files)
        logger.info(line)
        total_jpg += jpg_count
        total_raw += raw_count
        total_orphan += len(orphan_files)
    logger.info(_("\n  合計 孤立RAW: {total_orphan} 件  XMP 同期対象: {total_jpg} 件\n").format(
        total_orphan=total_orphan, total_jpg=total_jpg))


def _print_meta_preview(root: str, pending: list, applied: list):
    total = len(pending) + len(applied)
    logger.info(_("\nメタデータ未適用: {pending} 件 / 全 {total} 件\n").format(pending=len(pending), total=total))
    for i, pair_dir in enumerate(pending, 1):
        iCon = imageContainer(pair_dir)
        jpg_count = len([
            f for f in visible_names(iCon.jpg_dir_path)
            if os.path.isfile(os.path.join(iCon.jpg_dir_path, f))
        ]) if os.path.isdir(iCon.jpg_dir_path) else 0
        raw_count = len([
            f for f in visible_names(iCon.raw_dir_path)
            if os.path.isfile(os.path.join(iCon.raw_dir_path, f))
        ]) if os.path.isdir(iCon.raw_dir_path) else 0
        rel = os.path.relpath(pair_dir, root)
        logger.info(_("  [{i}] {rel}  JPG: {jpg}  RAW: {raw}").format(i=i, rel=rel, jpg=jpg_count, raw=raw_count))
    if applied:
        logger.info(_("\n適用済み (スキップ): {n} 件").format(n=len(applied)))
    logger.info("")


def _select_dirs(pending: list) -> list:
    while True:
        ans = input(_("適用するディレクトリ番号を入力 (例: 1 2 3 / all / q): ")).strip().lower()
        if ans == 'q':
            return []
        if ans == 'all':
            return pending
        try:
            indices = [int(x) - 1 for x in ans.replace(',', ' ').split()]
            selected = [pending[i] for i in indices if 0 <= i < len(pending)]
            if selected:
                return selected
        except ValueError:
            pass
        print(_("入力が正しくありません。再入力してください。"))


class MetaCommand(BaseCommand):
    needs_global_confirm: bool = False  # 独自のインタラクションで確認する

    def preview(self):
        cwd = os.getcwd()
        basename = os.path.basename(cwd)
        if basename in (jpg_dir_name, raw_dir_name):
            self._preview_mode = "single"
            parent = os.path.dirname(cwd)
            iCon = imageContainer(parent)
            jpg_count = sum(1 for f in visible_names(iCon.jpg_dir_path)
                            if os.path.isfile(os.path.join(iCon.jpg_dir_path, f))) \
                if os.path.isdir(iCon.jpg_dir_path) else 0
            raw_count = sum(1 for f in visible_names(iCon.raw_dir_path)
                            if os.path.isfile(os.path.join(iCon.raw_dir_path, f))) \
                if os.path.isdir(iCon.raw_dir_path) else 0
            logger.info(_("[処理内容]"))
            logger.info("  " + _("JPG {n} 件 ({path}/) の XMP を").format(n=jpg_count, path=iCon.jpg_dir_path))
            logger.info("  " + _("RAW {n} 件 ({path}/) の .xmp サイドカーへ書き込みます").format(n=raw_count, path=iCon.raw_dir_path))
        else:
            self._preview_mode = "batch"
            self._root = cwd
            self._pair_dirs = find_pair_dirs(cwd)
            if not self._pair_dirs:
                logger.info(_("[処理内容] jpg/raw 構造を持つディレクトリが見つかりませんでした"))
                return
            from imanage.xmp_handler import is_already_applied
            self._pending = []
            self._applied = []
            for pair_dir in self._pair_dirs:
                iCon = imageContainer(pair_dir)
                if is_already_applied(
                    [iCon.jpg_dir_path, iCon.retouch_dir_path],
                    iCon.raw_dir_path,
                    target_jpg_extensions,
                ):
                    self._applied.append(pair_dir)
                else:
                    self._pending.append(pair_dir)
            _print_meta_preview(self._root, self._pending, self._applied)

    def setup(self):
        cwd = os.getcwd()
        basename = os.path.basename(cwd)
        if basename in (jpg_dir_name, raw_dir_name):
            self.mode = "single"
            parent = os.path.dirname(cwd)
            self.iCon = imageContainer(parent)
        else:
            self.mode = "batch"
            self.root = cwd
            # preview() でキャッシュ済みなら再計算しない
            self.pair_dirs = getattr(self, '_pair_dirs', None) or find_pair_dirs(cwd)
            if not self.pair_dirs:
                logger.info(_("jpg/raw 構造を持つディレクトリが見つかりませんでした"))
                sys.exit(0)

    def execute(self):
        if self.mode == "single":
            self._apply_single()
        else:
            self._apply_batch()

    def _apply_single(self):
        from imanage.xmp_handler import write_exif_to_xmp
        write_exif_to_xmp(
            [self.iCon.jpg_dir_path, self.iCon.retouch_dir_path],
            self.iCon.raw_dir_path,
            target_jpg_extensions,
            target_raw_extensions,
        )

    def _apply_batch(self):
        from imanage.xmp_handler import write_exif_to_xmp, is_already_applied
        # preview() でキャッシュ済みなら再利用
        if hasattr(self, '_pending'):
            pending = self._pending
            applied = self._applied
        else:
            pending = []
            applied = []
            for pair_dir in self.pair_dirs:
                iCon = imageContainer(pair_dir)
                if is_already_applied(
                    [iCon.jpg_dir_path, iCon.retouch_dir_path],
                    iCon.raw_dir_path,
                    target_jpg_extensions,
                ):
                    applied.append(pair_dir)
                else:
                    pending.append(pair_dir)
            _print_meta_preview(self.root, pending, applied)

        if not pending:
            logger.info(_("すべてのディレクトリに既にメタデータが適用されています"))
            return

        if self.yes:
            selected = pending
        else:
            selected = _select_dirs(pending)
        if not selected:
            print(_("中止しました"))
            return

        with make_bar(selected, desc=_("メタデータ適用"), unit="dir") as bar:
            for pair_dir in bar:
                bar.set_postfix_str(os.path.basename(pair_dir), refresh=False)
                iCon = imageContainer(pair_dir)
                write_exif_to_xmp(
                    [iCon.jpg_dir_path, iCon.retouch_dir_path],
                    iCon.raw_dir_path,
                    target_jpg_extensions,
                    target_raw_extensions,
                )


class RecursiveCommand(BaseCommand):
    def __init__(self, root: str):
        self.root = os.path.abspath(root)
        self.pair_dirs = None

    def preview(self):
        if self.pair_dirs is None:
            self.pair_dirs = find_pair_dirs(self.root)
        if not self.pair_dirs:
            logger.info(_("[処理内容] jpg/raw 構造を持つディレクトリが見つかりませんでした"))
            return
        _print_preview(self.root, self.pair_dirs)

    def setup(self):
        if self.pair_dirs is None:
            self.pair_dirs = find_pair_dirs(self.root)
        if not self.pair_dirs:
            logger.info(_("jpg/raw 構造を持つディレクトリが見つかりませんでした"))
            sys.exit(0)

    def execute(self):
        with make_bar(self.pair_dirs, desc=_("ディレクトリ処理"), unit="dir") as bar:
            for pair_dir in bar:
                bar.set_postfix_str(os.path.basename(pair_dir), refresh=False)
                iCon = imageContainer(pair_dir)
                iCon.imagev()
                iCon.jremove()
                iCon.syncmeta()


class RestoreRawDatetimeCommand(BaseCommand):
    def __init__(self, root: str):
        self.root = os.path.abspath(root)
        self.pair_dirs = None

    def _collect_pairs(self):
        from imanage.xmp_handler import find_jpg_raw_pairs
        all_pairs = []
        for pair_dir in self.pair_dirs:
            iCon = imageContainer(pair_dir)
            all_pairs.extend(find_jpg_raw_pairs(
                iCon.jpg_dir_path, iCon.raw_dir_path,
                target_jpg_extensions, target_raw_extensions,
            ))
        return all_pairs

    def preview(self):
        if self.pair_dirs is None:
            self.pair_dirs = find_pair_dirs(self.root)
        if not self.pair_dirs:
            logger.info(_("[処理内容] jpg/raw 構造を持つディレクトリが見つかりませんでした"))
            return
        from imanage.xmp_handler import find_jpg_raw_pairs
        total = 0
        logger.info(_("\n[RAW から DateTimeOriginal を復元]\n対象ディレクトリ: {n} 件\n").format(n=len(self.pair_dirs)))
        for i, pair_dir in enumerate(self.pair_dirs, 1):
            iCon = imageContainer(pair_dir)
            pairs = find_jpg_raw_pairs(
                iCon.jpg_dir_path, iCon.raw_dir_path,
                target_jpg_extensions, target_raw_extensions,
            )
            rel = os.path.relpath(pair_dir, self.root)
            logger.info("  [{}] {}  ".format(i, rel) + _("JPG-RAW ペア: {n} 件").format(n=len(pairs)))
            total += len(pairs)
        logger.info(_("\n  合計: {total} 件の JPG を復元対象とします\n").format(total=total))

    def setup(self):
        if self.pair_dirs is None:
            self.pair_dirs = find_pair_dirs(self.root)
        if not self.pair_dirs:
            logger.info(_("jpg/raw 構造を持つディレクトリが見つかりませんでした"))
            sys.exit(0)

    def execute(self):
        from imanage.xmp_handler import restore_datetime_from_raw
        from concurrent.futures import ThreadPoolExecutor, as_completed as _as_completed
        all_pairs = self._collect_pairs()
        if not all_pairs:
            logger.info(_("復元対象のペアが見つかりませんでした"))
            return
        with ThreadPoolExecutor() as executor:
            futures = {executor.submit(restore_datetime_from_raw, jpg, raw): jpg
                       for jpg, raw in all_pairs}
            with make_bar(_as_completed(futures), total=len(futures), desc=_("DateTimeOriginal 復元")) as bar:
                for future in bar:
                    jpg = futures[future]
                    bar.set_postfix_str(os.path.basename(jpg), refresh=False)
                    try:
                        future.result()
                    except Exception as e:
                        logger.error(_("復元エラー ({name}): {e}").format(name=os.path.basename(jpg), e=e))


def resolve_command(args):
    if args.restore_raw_datetime is not None:
        return RestoreRawDatetimeCommand(args.restore_raw_datetime)
    if args.recursive is not None:
        return RecursiveCommand(args.recursive)
    if args.meta:
        return MetaCommand()
    if args.organize_inplace_recursive:
        return OrganizeCommand(recursive=True, dest_spec=None)
    if args.organize_dest_recursive is not None:
        return OrganizeCommand(recursive=True, dest_spec=args.organize_dest_recursive)
    if args.organize_dest is not None:
        return OrganizeCommand(recursive=False, dest_spec=args.organize_dest)
    if args.organize:
        return OrganizeCommand(recursive=False, dest_spec=None)
    if args.delete:
        return DeleteCommand()
    if args.sync:
        return SyncCommand()
    return DefaultCommand()


def _report_stopped(reason: str) -> None:
    """途中で止めた理由と、残りをどうすればよいかを知らせる"""
    logger.error(reason)
    if _transfer.current().moved:
        logger.error(_("ここまでの変更は残っています。もう一度実行すると、続きから処理します"))
        logger.info(_("\nここまでの変更を戻したい場合は: imanage --undo"))
    else:
        logger.error(_("写真は 1 件も動かしていません"))


def main():
    global _config, jpg_dir_name, raw_dir_name, retouch_dir_name, date_format
    global target_jpg_extensions, target_raw_extensions, meta_target

    _config = load_config()
    jpg_dir_name          = _config["jpg_dir_name"]
    raw_dir_name          = _config["raw_dir_name"]
    retouch_dir_name      = _config["retouch_dir_name"]
    date_format           = _config["date_format"]
    target_jpg_extensions = set(_config["target_jpg_extensions"])
    target_raw_extensions = set(_config["target_raw_extensions"])
    meta_target           = _config.get("meta_target", ["Rating", "Label"])

    parser = argparse.ArgumentParser(description=_("Photographer Tool"))
    parser.add_argument('-d', '--delete', action="store_true", help=_("jpg ディレクトリに存在しない raw ファイルを削除する"))
    parser.add_argument('-s', '--sync', action="store_true", help=_("jpg の XMP メタデータを同名 raw ファイルに同期する"))
    parser.add_argument('-l', '--link', action="store_true", help=_("(未使用)"))
    parser.add_argument('-o', '--organize', action="store_true", help=_("jpg/raw を作成日時ごとの日付フォルダ (YYYYMMDD/jpg, YYYYMMDD/raw) に仕分ける"))
    parser.add_argument('-R', '--recursive', metavar='PATH', nargs='?', const='.', help=_("PATH 配下の jpg/raw 構造を持つすべてのディレクトリに -s を適用する"))
    parser.add_argument('-RRR', '--restore-raw-datetime', metavar='PATH', nargs='?', const='.', help=_("ペアの RAW から DateTimeOriginal/Digitized を JPG EXIF に復元する（2026-04-25 以前に imanage を適用したファイルの修復用）"))
    parser.add_argument('-q', '--quiet', action='store_true', help=_("エラーのみ出力する（スクリプト用）"))
    parser.add_argument('-v', '--verbose', action='store_true', help=_("ファイル単位の処理詳細も表示する"))
    parser.add_argument('--log-file', metavar='PATH', nargs='?',
                        const=os.path.expanduser("~/.local/state/imanage/imanage.log"),
                        help=_("ログをファイルに出力する（PATH 省略時: ~/.local/state/imanage/imanage.log）"))
    parser.add_argument('-O', dest='organize_dest', metavar='DEST', nargs='?', const='', default=None,
                        help=_("config の destination 配下に整理する（DEST 指定で上書き）"))
    parser.add_argument('-OOO', dest='organize_dest_recursive', metavar='DEST', nargs='?', const='', default=None,
                        help=_("cwd 配下を再帰的に destination 配下へ整理する（DEST 指定で上書き）"))
    parser.add_argument('-ooo', dest='organize_inplace_recursive', action='store_true',
                        help=_("cwd 配下を再帰的に各ディレクトリ内で整理する（in-place。初回の取り込み時に使用を推奨）"))
    parser.add_argument('-m', '--meta', action='store_true', help=_("メタデータが未適用のファイルに XMP を書き込む"))
    parser.add_argument('--xmp', action='store_true', help=_("XMP メタデータを書き込む（デフォルトは無効）"))
    parser.add_argument('--xmp-pair', choices=['raw', 'jpg'], default=None,
                        help=_("XMP サイドカーを raw/ と jpg/ のどちらに振り分けるか（config を上書き、デフォルト: raw）"))
    parser.add_argument('--undo', action='store_true', help=_("直前の操作を取り消す"))
    parser.add_argument('-y', '--yes', action='store_true', help=_("確認プロンプトをスキップして即実行する"))
    args = parser.parse_args()
    if args.xmp_pair is not None:
        _config.setdefault("organize", {})["xmp_pair"] = args.xmp_pair

    from imanage.log import setup_logging
    from imanage.progress import set_quiet
    setup_logging(quiet=args.quiet, verbose=args.verbose, log_file=args.log_file)
    set_quiet(args.quiet)

    if args.undo:
        if not _journal.execute_undo_from_file():
            sys.exit(1)
        return

    cmd = resolve_command(args)
    cmd.yes = args.yes
    if isinstance(cmd, DefaultCommand):
        cmd.xmp = args.xmp
    cmd.preview()
    if not args.yes and cmd.needs_global_confirm:
        answer = input(_("\n続行しますか？ [y/N]: ")).strip().lower()
        if answer != 'y':
            print(_("中止しました"))
            return

    # 実行を始める前に操作の開始を履歴へ書く。書けなければ実行しない
    try:
        _journal.init_journal()
    except _journal.JournalWriteError as e:
        logger.error(_("操作の記録を書けないため、実行しませんでした: {e}").format(e=e))
        sys.exit(1)
    session = _transfer.start()
    try:
        cmd.setup()
        cmd.execute()
        cmd.teardown()
    except _journal.JournalWriteError as e:
        # 記録できない変更を増やさないよう、そこで止める。そこまでの変更は undo できる
        logger.error(_("操作の記録を書けないため中止しました: {e}").format(e=e))
        logger.info(_("\nここまでの変更を戻したい場合は: imanage --undo"))
        sys.exit(1)
    except _transfer.Stopped as e:
        _report_stopped(str(e))
        sys.exit(130 if e.by_user else 1)
    except KeyboardInterrupt:
        _report_stopped(_("中断しました"))
        sys.exit(130)
    except OSError as e:
        # 一覧を作る途中などでディスクが外れたとき
        try:
            session.check()
        except _transfer.Stopped as stopped:
            _report_stopped(str(stopped))
            sys.exit(1)
        raise e
    if session.errors:
        logger.error(_("{n} 件を移動できませんでした").format(n=session.errors))
        logger.info(_("\nここまでの変更を戻したい場合は: imanage --undo"))
        sys.exit(1)
    logger.info(_("\nやり直したい場合は: imanage --undo"))


# HEIF 記録のカメラ・iPhone の現像済み画像。CLI は jpg/ へ振り分けないが、
# 孤立 RAW の判定では JPG と同じく「現像済み画像がある」とみなす
_HEIF_EXTENSIONS = {"heic", "heif"}


def _has_developed_image(stem: str, image_stems: set) -> bool:
    """stem（`X` や darktable 形式サイドカーの `X.ARW`）に対応する現像済み画像があるか。
    末尾の `.拡張子` を 1 つずつ外しながら照合する。"""
    while True:
        if stem in image_stems:
            return True
        shorter = os.path.splitext(stem)[0]
        if shorter == stem:
            return False
        stem = shorter


def _has_target_files(dir_path):
    if not os.path.isdir(dir_path):
        return False
    all_exts = target_jpg_extensions | target_raw_extensions
    return any(
        os.path.splitext(f)[1].lstrip(".").lower() in all_exts
        for f in visible_names(dir_path)
        if os.path.isfile(os.path.join(dir_path, f))
    )


def dir_structure(path: str | None = None, sort_existing: bool = False):
    """jpg/・raw/ のあるフォルダを返す。無ければ作り、直下の写真を振り分ける。
    sort_existing なら、既にあるときも直下に残っている写真を振り分ける。"""
    explicit_path = path is not None
    if path is None:
        path = os.getcwd()
    else:
        path = os.path.abspath(path)

    if not any(_has_target_files(d) for d in [
        path,
        os.path.join(path, jpg_dir_name),
        os.path.join(path, raw_dir_name),
        os.path.join(path, retouch_dir_name),
    ]):
        if explicit_path:
            return None
        logger.info(_("対象ファイルが見つかりません。処理をスキップします。"))
        sys.exit(0)

    current_dirs = {_file for _file in os.listdir(path) if os.path.isdir(os.path.join(path, _file))}
    if {jpg_dir_name, raw_dir_name} <= current_dirs:
        iCon = imageContainer(path)
        if sort_existing:
            iCon.sort_loose_files()
    else:
        j = _journal.get_journal()
        for _dir in [jpg_dir_name, raw_dir_name, retouch_dir_name]:
            abs_dir = os.path.join(path, _dir)
            dir_is_new = not os.path.isdir(abs_dir)
            os.makedirs(abs_dir, exist_ok=True)
            if dir_is_new and j:
                j.record_mkdir(abs_dir)
        iCon = imageContainer(path)
        iCon.sort_loose_files()
    return iCon


def _uncreated_ancestors(dest_dir: str, root: str) -> list[str]:
    """dest_dir から root まで遡り、まだ無いフォルダを親→子の順で返す（root の外へは遡らない）。
    すべて記録しておくと、取り消しで空になった階層を子から順に片付けられる。"""
    missing = []
    current, root = os.path.abspath(dest_dir), os.path.abspath(root)
    while not os.path.exists(current):
        missing.append(current)
        parent = os.path.dirname(current)
        if current == root or parent == current:
            break
        current = parent
    return missing[::-1]


def _move_photo(src: str, dest_dir: str, root: str) -> bool:
    """写真を 1 件動かして記録する。移動先に同名のものがあれば False。
    失敗は知らせて True を返し、次へ進む（止めるべきときは Stopped）。"""
    session, j = _transfer.current(), _journal.get_journal()
    new_dirs = _uncreated_ancestors(dest_dir, root)
    origin = get_origin(src)
    try:
        os.makedirs(dest_dir, exist_ok=True)
        if j:
            for d in new_dirs:
                j.record_mkdir(d)
        dest = btime_safe_move(src, dest_dir)
    except OSError as e:
        session.failed(src, e)
        return True
    if not dest:
        return False
    session.moved += 1
    if j:
        j.record_move(src, dest, origin)
    logger.debug("Moved {} -> {}".format(src, dest))
    return True


class imageContainer:
    def __init__(self, base_dir: str = None):
        base = os.path.abspath(base_dir) if base_dir else os.getcwd()
        self.base_dir = base
        self.jpg_dir_path = os.path.join(base, jpg_dir_name)
        self.raw_dir_path = os.path.join(base, raw_dir_name)
        self.retouch_dir_path = os.path.join(base, retouch_dir_name)

    """
    jpg, raw の仕分け
    """
    def sort_loose_files(self):
        """base_dir 直下の写真を jpg/・raw/・retouch/ へ振り分ける。
        振り分け先が無ければ作る（jpg/ と raw/ だけある整理済みフォルダに retouch/ を足す場合など）。"""
        skipped = []
        session = _transfer.current()
        session.watch(self.base_dir)
        files = visible_names(self.base_dir)
        with session.finishing_current(), make_bar(files, desc=_("ファイル振り分け")) as bar:
            for _file in bar:
                session.check()
                bar.set_postfix_str(_file, refresh=False)
                ext = os.path.splitext(_file)[1].lstrip(".")
                file_path = os.path.join(self.base_dir, _file)
                if not os.path.isfile(file_path):
                    continue
                if ext in target_jpg_extensions or ext.lower() in target_jpg_extensions:
                    dest = self.retouch_dir_path if is_retouched(file_path) else self.jpg_dir_path
                elif ext in target_raw_extensions or ext.lower() in target_raw_extensions:
                    dest = self.raw_dir_path
                elif ext.lower() == 'xmp':
                    dest = self.jpg_dir_path if _xmp_pair_is_jpg() else self.raw_dir_path
                else:
                    logger.warning(_("スキップ: {name} は処理されません（対象外の拡張子）").format(name=_file))
                    continue
                if not _move_photo(file_path, dest, self.base_dir):
                    skipped.append(file_path)
        if skipped:
            logger.warning(_("\n移動スキップ（移動先に同名ファイルが存在）: {n} 件").format(n=len(skipped)))
            for f in skipped:
                logger.warning("  {}".format(f))

    def imagev(self, write_xmp=True):
        self.sort_loose_files()
        _transfer.current().check()
        if write_xmp:
            from imanage.xmp_handler import write_exif_to_xmp
            write_exif_to_xmp(
                [self.jpg_dir_path, self.retouch_dir_path],
                self.raw_dir_path,
                target_jpg_extensions,
                target_raw_extensions,
            )

    def date_organize(self, config, exif_cache=None, dest_root: str | None = None):
        hierarchy = config.get("organize", {}).get("hierarchy", ["date"])
        root = dest_root if dest_root is not None else self.base_dir
        skipped = []
        session = _transfer.current()
        session.watch(self.base_dir, root)
        session.check()

        if exif_cache is None:
            exif_cache = build_exif_cache(self.jpg_dir_path)
            if os.path.isdir(self.retouch_dir_path):
                exif_cache.update(build_exif_cache(self.retouch_dir_path))

        all_files = []
        for dir_path, dir_name in [(self.jpg_dir_path, jpg_dir_name), (self.raw_dir_path, raw_dir_name), (self.retouch_dir_path, retouch_dir_name)]:
            if not os.path.isdir(dir_path):
                continue
            for _file in visible_names(dir_path):
                if os.path.isfile(os.path.join(dir_path, _file)):
                    all_files.append((dir_path, dir_name, _file))

        parts_of = {}
        for dir_path, dir_name, _file in all_files:
            fields = _resolve_fields(os.path.join(dir_path, _file), os.path.splitext(_file)[0], exif_cache)
            parts_of[(dir_path, _file)] = [fields.get(field, "Unknown") for field in hierarchy]
        if dest_root is None:
            # 整理済みのフォルダなら、その上を基準にする（入れ子にしない）
            root = _organize_base(self.base_dir, parts_of.values())

        session.check()  # 外れたディスクは空に見えるので、「動かすものが無い」と取り違えない
        with session.finishing_current(), make_bar(all_files, desc=_("ファイル移動")) as bar:
            for dir_path, dir_name, _file in bar:
                session.check()
                bar.set_postfix_str(_file, refresh=False)
                file_path = os.path.join(dir_path, _file)

                path_parts = parts_of[(dir_path, _file)]
                dest_dir = os.path.join(root, *path_parts, dir_name)
                if _norm_component(os.path.abspath(dest_dir)) == _norm_component(os.path.abspath(dir_path)):
                    continue  # もう整理先にある（移動しない。スキップにも数えない）
                if not _move_photo(file_path, dest_dir, root):
                    skipped.append(file_path)

        if skipped:
            logger.warning(_("\n移動スキップ（移動先に同名ファイルが存在）: {n} 件").format(n=len(skipped)))
            for f in skipped:
                logger.warning("  {}".format(f))

    """
    jpg_dir_path に存在しない同名ファイルを raw_dir_path から削除する
    """
    def jremove(self):
        """同じ撮影の現像済み画像が無い RAW と .xmp をゴミ箱へ送る（判定は _find_orphans）"""
        from send2trash import send2trash as _send2trash
        session = _transfer.current()
        session.watch(self.base_dir)
        session.check()
        if session.errors:
            # 振り分けられなかった写真があると、組の RAW を「孤立」と取り違えかねない
            logger.error(_("移動できなかった写真があるため、孤立 RAW の削除は行いませんでした"))
            return
        raws, xmps = _find_orphans(self)
        to_delete = raws + xmps
        if to_delete:
            j = _journal.get_journal()
            with make_bar(to_delete, desc=_("孤立RAW削除")) as bar:
                for f in bar:
                    bar.set_postfix_str(f, refresh=False)
                    target_file_path = os.path.join(self.raw_dir_path, f)
                    _send2trash(target_file_path)
                    if j:
                        j.record_trash(target_file_path)
                    logger.debug("Trashed {}".format(target_file_path))


    def syncmeta(self):
        from imanage.xmp_handler import sync_rating_to_raw
        sync_rating_to_raw(
            [self.jpg_dir_path, self.retouch_dir_path],
            self.raw_dir_path,
            meta_target,
            target_jpg_extensions,
        )



if __name__ == "__main__":
    main()
