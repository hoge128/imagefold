# Imagefold（旧称 imanage）

> [!NOTE]
> 2026 年 12 月にアプリの名前を imanage から **Imagefold** に改めました。それより前に書いた資料・調査結果・リリースの記録には
> imanage の名前が残っていますが、同じアプリのことです。Mac App Store での表示名、`imanage` コマンド、フォルダやコードの中の名前は、まだ imanage のままです。

GUI 版（macOS アプリ）は Mac App Store で配信中です — 無料 / macOS 26 以降:
[日本](https://apps.apple.com/jp/app/imanage/id6792631506?mt=12) ·
[米国](https://apps.apple.com/us/app/imanage-photo-organize/id6792631506?mt=12)
（ソースは `app/`、詳細は [`app/README.md`](app/README.md)）

以下は、端末やスクリプトから使う `imanage` コマンドの説明です。

## imanage コマンド

カメラで撮った写真（JPG / HEIC / RAW / XMP）を、撮影情報をもとにフォルダへ振り分けます。
アプリと同じ処理（`app/Imanage/Core`）をそのまま使うので、結果もアプリと同じです。写真の中身は書き換えません。

### インストール

macOS 26 以降と Xcode が必要です。

```bash
make
```

`~/.local/bin/imanage` から使えるようになります。

### 使い方

```bash
imanage -n ~/Pictures/撮影                        # 振り分け先を見るだけ（何も動かさない）
imanage ~/Pictures/撮影                           # 内容を表示し、確認してから移動
imanage -O ~/Pictures/Photo /Volumes/SD/DCIM     # 出力先を指定
imanage --copy -O ~/Pictures/Photo /Volumes/SD/DCIM   # 元の写真を残してコピー
imanage --undo                                   # 直前の操作を取り消す
```

```
撮影/
└── SONY/
    └── ILCE-7M4/
        └── 20230807/
            ├── jpg/DSC00001.JPG
            ├── raw/DSC00001.ARW
            └── retouch/DSC00002.JPG   # Lightroom などで現像したもの
```

- フォルダを省略すると、今いるフォルダが対象です。サブフォルダの中も含みます
- 隠しファイルと、カメラの撮影情報が無い JPG / HEIC（スクリーンショットなど）は、その場に残します
- 移動先に同じ名前のファイルがあれば、上書きせずにその場に残します
- 移動した後、空になったフォルダはゴミ箱へ送ります（今いるフォルダは残します）
- 写真の作成日時は変わりません
- Ctrl-C を押すと、処理中の 1 件を終えてから止まります。もう一度実行すると続きから進みます

すべてのオプションは `imanage --help` で確かめられます。

### スクリプトや AI から使う

- 端末以外から使うときは、`-y` を付けない限り何も動かしません。先に `-n --json` で内容を確かめてから、`-y --json` で実行してください
- `--json` は、結果を JSON 1 つで標準出力へ書きます（`status`、`message`、`photos` など）
- 終了コード: 0 成功 / 1 失敗・途中で止まった / 2 使い方の誤り・確認が必要 / 130 Ctrl-C で止めた

### 設定ファイル

`~/.config/imanage/config.toml` があれば読みます。どの項目も省略できます。

```toml
[organize]
hierarchy = ["maker", "model", "date", "imanage_pair"]  # フォルダの階層（imanage_pair は jpg / raw / retouch）
destination = "~/Pictures/Photo"                        # -O に出力先を書かなかったときに使う
xmp_pair = "raw"                                        # .xmp を RAW と JPG のどちらと同じ場所に置くか
```

`hierarchy` に `imanage_pair` が無ければ、末尾に足します。

### 以前の Python 版との違い

振り分けだけを行うコマンドに作り直しました。RAW の削除（`-d`）、評価の同期（`-s`・`-m`・`-R`）、
XMP の書き込み（`--xmp`）、撮影日時の復元（`-RRR`）、フォルダごとの `.imanage.toml` はありません。
以前の Python 版のソースは `src/` に残っています。
