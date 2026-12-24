# Imagefold.app（旧称 imanage）— macOS GUI 版

Mac App Store で配信中（無料 / macOS 26 以降）:
[日本](https://apps.apple.com/jp/app/imanage/id6792631506?mt=12) ·
[米国](https://apps.apple.com/us/app/imanage-photo-organize/id6792631506?mt=12)

imanage CLI の振り分け機能を GUI 化した独立 macOS アプリ。
コアロジック（EXIF 解析・振り分け・undo・btime 保全）は Swift でフル移植されており、Python ランタイムは不要。

## 機能

- **ドラッグ&ドロップ振り分け**: JPG / RAW / XMP をドロップ → EXIF を解析し振り分け先をツリーでプレビュー → 実行
- **出力先**: 「ドロップ元と同じ場所」では、入力ごとに自分のフォルダの中へ振り分ける（複数入れても混ざらない）。1 か所にまとめるときは出力先のフォルダを選ぶ
- **移動とコピー**: 実行ボタンの ▾ から選ぶ（初期値は移動、選んだ方を覚える）。コピーは元の写真を残し、作成日時も元と揃え、同名ファイルは上書きしない。別のディスクへコピーするときは、始める前に空き容量を確かめる
- **Undo**: ⌘Z / メニュー / ボタン。操作の履歴は CLI と同一形式（`.local/state/imanage/operations.jsonl`、実行前に書き始め、移動のたびに追記）で、まだ取り消していない最新の操作から順に取り消す。ただし App Sandbox 下では実体がアプリコンテナ内に置かれるため、`imanage --undo` との相互運用はできない。コピーの取り消しは、コピーをゴミ箱へ送る。元の写真がもう無いか、どちらかの内容が変わっているコピーは残す。使ったディスクが外れているときは取り消さず、つなぐか、その操作をとばすかを尋ねる
- **フォルダ監視常駐**: 設定した監視フォルダ A に追加されたファイルを自動でフォルダ B へ振り分け。処理中はメニューバーアイコンが回転
- **日英対応**: システム言語に追従（Localizable.xcstrings）

ファイルの中身には触らない、振り分け専用のアプリ。`imanage` コマンド（`ImanageCLI/`）も Core・Models をそのまま使い、同じ動作をする（ビルドはリポジトリのルートで `make`）。

## ビルド

```bash
brew install xcodegen   # 初回のみ
cd app
xcodegen generate
xcodebuild -project Imanage.xcodeproj -scheme Imanage -configuration Release build
```

開発時は `open Imanage.xcodeproj` で Xcode から ⌘R。

**注意:** `project.yml` が唯一のソース。`Imanage.xcodeproj` は生成物なので直接編集せず、変更は project.yml に対して行い `xcodegen generate` で再生成する。

## 構成

```
app/
├── project.yml             # xcodegen プロジェクト定義
├── ImanageCLI/             # imanage コマンド（引数・表示・JSON 出力だけ。処理は Core を使う）
└── Imanage/
    ├── ImanageApp.swift    # エントリポイント
    ├── Core/               # CLI コアロジックの Swift 移植
    │   ├── ExifReader.swift      # ImageIO による EXIF 読み取り（core.py get_exif_fields 相当）
    │   ├── PathCalculator.swift  # 振り分け先計算（_preview_single 相当）
    │   ├── FileOrganizer.swift   # 移動・コピーの実行（date_organize 相当。コピーはアプリだけ）
    │   ├── InputCollector.swift  # 渡されたフォルダ・写真から入力を作る
    │   ├── ResultMessage.swift   # 結果を伝える文
    │   ├── CopySpace.swift       # コピーの前に空き容量を確かめる
    │   ├── FolderTreeModel.swift # 移動元・移動先のツリーと、画面に出す行の並び
    │   ├── ScanBoard.swift       # 解析の進捗（ドロップごとの件数と合計）
    │   ├── BTimeUtils.swift      # setattrlist(2) による btime 保全（btime_utils.py 相当）
    │   ├── Journal.swift         # CLI 互換ジャーナル + undo（journal.py 相当）
    │   └── ImanageConfig.swift   # config.toml 相当のデフォルト設定
    ├── Models/             # OrganizePlan / PlannedMove / ExifFields
    ├── Stores/             # @Observable 状態管理 + FSEvents フォルダ監視
    ├── Views/              # SwiftUI（ドロップゾーン / プレビューツリー / 設定）
    ├── MenuBar/            # NSStatusItem + 回転アニメーション
    └── Resources/          # Localizable.xcstrings (ja/en)
```

## App Sandbox

Mac App Store 配布のため App Sandbox を有効にしている（entitlements は `project.yml` の
`targets.Imanage.entitlements` が唯一のソース。`.entitlements` ファイルは生成物）。

サンドボックス下ではパス文字列を保存してもアクセス権が復元されないため、
`Core/SecurityScope.swift` がユーザーの選んだフォルダを app-scoped security-scoped
bookmark として保持する。

- ドロップ受付時（`OrganizeStore.handleDrop`）に `acquire()`、`NSOpenPanel` 選択時に `remember()`
- 起動時に `SecurityScope.shared.restoreAll()` でアクセスを再取得
- 権限のない場所へ書く直前（`execute` / `undo`）に `ensureAccess()` で許可を求める

### ファイル単体の許可には上限がある

許可は 1 件ごとに決まった大きさの領域を使い、満杯になると残りのファイルは読めない
（`sandbox_extension_consume` が ENOMEM）。件数の上限は公開されておらず、パスの長さで変わる。
2026-12-19 の実測（macOS 27.3）では、パスが平均 75 バイトで 2,446 件、478 バイトで 821 件だった。

- 個別に選ばれたファイルが合計 200 件を超えたら、親フォルダの許可を 1 回もらう（`Core/FolderGrantPolicy.swift`）。
  フォルダの許可なら 1 件で、中の写真を何枚でも読める
- **満杯のままではフォルダの許可も受け取れず、失敗した URL は後からやり直せない。**
  必ずファイル単体の許可を手放してから確認画面を出す（`SecurityScope.acquire`）

**新しくファイルパスを扱うコードを足すときは、`SecurityScope` を通すこと。**
生の `URL(fileURLWithPath:)` で組んだパスは、ユーザーが許可した祖先の配下でない限り
サンドボックスに拒否される。

## リリース

Mac App Store へのリリースはリポジトリルートの `scripts/do-release-mas.sh` を使う。
メタデータは `fastlane/metadata/`（日英）で git 管理している。詳細は `TODO.md` を参照。

## ポリシー（CLI と共通）

- ファイル削除は `FileManager.trashItem`（ゴミ箱）のみ。`removeItem` 禁止
- すべてのファイル移動は `BTimeUtils.safeMove`、コピーは `BTimeUtils.safeCopy` 経由で btime を保全
- 詳細はリポジトリルートの `CLAUDE.md` を参照
