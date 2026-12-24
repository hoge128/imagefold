import SwiftUI

// MARK: - BeforeAfterView
// 状態に応じてパネル背景を 3 色で塗り分ける。
//
//   実行前:   移動元=白(active)  移動先=ややグレー(preview)
//   実行後:   移動元=グレー(done) 移動先=白(active)
//   Undo後:   移動元=白(active)  移動先=ややグレー(preview)  ← 実行前と同じ

// パネル背景の 3 段階をライト/ダークモード両対応のアダプティブカラーで定義
private func panelColor(light: Double, dark: Double) -> Color {
    Color(NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: dark, alpha: 1)
            : NSColor(white: light, alpha: 1)
    })
}
/// 白（アクティブ・注目状態）
private let panelActive   = panelColor(light: 1.00, dark: 0.18)
/// ややグレー（プレビュー・まだ実行していない）。白に近い控えめなグレー。
private let panelPreview  = panelColor(light: 0.96, dark: 0.15)
/// グレー（無効感・実行済みで役目が終わった）
private let panelDisabled = panelColor(light: 0.86, dark: 0.10)

struct BeforeAfterView: View {
    @Environment(OrganizeStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    let plan: OrganizePlan
    let didExecute: Bool

    // 実行前後で展開ポリシーはそのまま維持する
    @State private var sourceExpansion = TreeExpansionModel(policy: .all)
    @State private var destExpansion = TreeExpansionModel(policy: .foldersOnly)
    // 「入力を追加」ボックスへのドラッグ中ハイライト
    @Environment(\.fileDropLocation) private var dropLocation
    /// 追加エリアの位置（FileDropTarget の座標系）。ドラッグ位置と比べて強調表示する。
    @State private var addControlFrame: CGRect = .zero
    private var isAddTargeted: Bool { dropLocation.map(addControlFrame.contains) ?? false }

    // 移動元は複数入力をタブで切替える。選択中の入力ユニット。
    @State private var selectedUnitID: InputUnit.ID?

    // タブから対象セクションへスクロールするための要求 ID（更新でジャンプ）
    @State private var scrollTargetID: InputUnit.ID?

    // 選択中の入力ユニット（未選択・削除済みなら先頭にフォールバック）
    private var selectedUnit: InputUnit? {
        if let id = selectedUnitID,
           let unit = store.inputUnits.first(where: { $0.id == id }) {
            return unit
        }
        return store.inputUnits.first
    }

    private var isCopy: Bool { settings.transferMode == .copy }
    /// 途中で止めた（移動先に見せているのは、処理した分だけ）
    private var wasStopped: Bool { didExecute && store.lastResult?.stoppedAfter != nil }
    /// 移動した後の移動元は、もう中身が無い。コピーや途中で止めたときは写真が残っているので薄くしない
    private var isSourceRetired: Bool { didExecute && !isCopy && !wasStopped }

    // 実行後は移動元を無効化色、移動先をアクティブ色に切り替える
    private var sourcePanelFill: Color { isSourceRetired ? panelDisabled : panelActive }
    private var destPanelFill: Color   { didExecute ? panelActive   : panelPreview }

    private var sourceTotal: Int { store.inputUnits.reduce(0) { $0 + $1.targetCount } }
    /// 対象外（移動されない）の合計件数
    private var sourceSkipped: Int { store.inputUnits.reduce(0) { $0 + $1.skippedCount } }
    /// 全入力ユニットの対象外ファイル一覧
    private var allSkipped: [SkippedFile] { store.inputUnits.flatMap { $0.scan.skipped } }

    /// 対象外一覧ポップオーバーの表示状態
    @State private var showSkippedList = false
    private var destTotal: Int { plan.moveCount }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            sourcePanel

            Image(systemName: "arrow.right")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .padding(.top, 60)

            destPanel
        }
        .padding(12)
    }

    // MARK: - 適用前パネル（N 入力ユニット・実ディスク構造 → 白背景）

    private var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            panelHeader(isCopy ? String(localized: "コピー元") : String(localized: "移動元"), systemImage: "tray.full",
                        count: sourceTotal, skipped: sourceSkipped)
            expandButtons(sourceExpansion)

            // 複数入力はルートディレクトリ名のタブで一覧・削除・ジャンプ。
            if store.inputUnits.count > 1 {
                sourceTabBar
            }

            // 全入力ユニットのツリーを縦に積み、スクロールで全部たどれるようにする。
            // タブのタップで該当セクションへジャンプ（scrollTargetID → scrollTo）。
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(store.inputUnits) { unit in
                            VStack(alignment: .leading, spacing: 6) {
                                sourcePathRow(unit)
                                    .frame(minHeight: Self.pathRowMinHeight)
                                unitTree(unit)
                            }
                            .id(unit.id)
                        }
                        addControl
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    // 実行後の移動元は「役目を終えた履歴」。彩度を落とし（アーカイブ感）+
                    // 軽くフェードして無効感を出す。背景は solid のまま。
                    .saturation(isSourceRetired ? 0 : 1)
                    .opacity(isSourceRetired ? 0.55 : 1)
                }
                .onChange(of: scrollTargetID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(sourcePanelFill))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            .animation(.easeInOut(duration: 0.25), value: didExecute)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 入力が増えたら新しいタブを選択し、そのセクションへスクロール。
        .onChange(of: store.inputUnits.count) { old, new in
            if new > old, let last = store.inputUnits.last?.id {
                selectedUnitID = last
                scrollTargetID = last
            }
        }
    }

    // 移動元の入力タブ（ルートディレクトリ名）。追加フォルダが増えても
    // 横スクロールで全て辿れるよう、スクロールバーを常時表示する。
    private var sourceTabBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(store.inputUnits) { unit in
                    sourceTab(unit)
                }
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.visible)
    }

    private func sourceTab(_ unit: InputUnit) -> some View {
        let isSelected = unit.id == (selectedUnit?.id)
        return HStack(spacing: 4) {
            Image(systemName: "folder")
                .font(.caption2)
            Text(unit.rootURL.lastPathComponent)
                .font(.caption)
                .lineLimit(1)
            if !didExecute {
                Button {
                    store.removeInput(unit.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(String(localized: "この入力を削除"))
                .accessibilityLabel(String(format: String(localized: "%@を外す"), unit.rootURL.lastPathComponent))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.clear))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.6)
                                         : Color.secondary.opacity(0.3),
                              lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            selectedUnitID = unit.id
            scrollTargetID = unit.id
        }
        .help(unit.rootURL.path)
    }

    // 移動先パネルのパス行と縦位置を揃えるための行高（ヘッダ位置のパス表示に適用）。
    private static let pathRowMinHeight: CGFloat = 24

    // 移動元ルートパス行。単一入力時にヘッダ位置（スクロール外）へ出す。
    private func sourcePathRow(_ unit: InputUnit) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "tray")
                .foregroundStyle(.secondary)
            Text(unit.rootURL.path)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer()
            if !didExecute {
                Button {
                    store.removeInput(unit.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "この入力を削除"))
                .accessibilityLabel(String(format: String(localized: "%@を外す"), unit.rootURL.lastPathComponent))
            }
        }
    }

    // 選択中入力のツリー本体（ルートパスはヘッダ位置の sourcePathRow に集約済み）。
    private func unitTree(_ unit: InputUnit) -> some View {
        FolderTreeView(tree: unit.tree, expansion: sourceExpansion)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(.background))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }

    // 「入力を追加」ボックス。移動元の幅いっぱいの点線枠。
    // クリックで Finder のフォルダ選択、ドロップはこのボックス範囲だけが反応する。
    @ViewBuilder
    private var addControl: some View {
        if !didExecute {
            VStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(isAddTargeted ? Color.accentColor : .secondary)
                Text("ファイル / フォルダを追加")
                    .font(.callout)
                    .foregroundStyle(isAddTargeted ? Color.accentColor : .secondary)
                Text("クリックで選択（複数可）、またはここにドロップ")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 110)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isAddTargeted ? Color.accentColor.opacity(0.08) : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isAddTargeted ? Color.accentColor : Color.secondary.opacity(0.5),
                                  style: StrokeStyle(lineWidth: 2, dash: [8])))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture {
                let urls = Self.pickInputs()
                if !urls.isEmpty { store.handleDrop(urls) }
            }
            // ドロップ自体は ContentView の FileDropTarget が受ける
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(FileDropTarget.coordinateSpace))
            } action: { addControlFrame = $0 }
        }
    }

    /// 入力追加用の Finder 選択。ファイル・フォルダを複数選択できる。
    private static func pickInputs() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }

    private var destTitle: String {
        if wasStopped {
            return isCopy ? String(localized: "コピー先（途中まで）") : String(localized: "移動先（途中まで）")
        }
        return finishedOrPlannedTitle
    }

    private var finishedOrPlannedTitle: String {
        switch (isCopy, didExecute) {
        case (false, false): String(localized: "移動先")
        case (false, true):  String(localized: "移動先（完了）")
        case (true, false):  String(localized: "コピー先")
        case (true, true):   String(localized: "コピー先（完了）")
        }
    }

    // MARK: - 適用後パネル（プレビュー/振り分け後の構造 → グレー背景）

    private var destPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            panelHeader(
                destTitle,
                systemImage: wasStopped ? "stop.circle" : didExecute ? "checkmark.circle" : "folder.badge.gearshape",
                count: destTotal)
            expandButtons(destExpansion)

            DestinationMenu(
                settings: settings,
                destRoots: plan.destRoots,
                editable: !didExecute)
                .frame(minHeight: Self.pathRowMinHeight)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(store.destTrees) { tree in
                        VStack(alignment: .leading, spacing: 6) {
                            // 出力先が分かれるときは、どのフォルダの中かを示す
                            if store.destTrees.count > 1 { destPathRow(tree.rootURL) }
                            FolderTreeView(tree: tree, expansion: destExpansion)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(destPanelFill))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            .animation(.easeInOut(duration: 0.25), value: didExecute)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func destPathRow(_ url: URL) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "tray")
                .foregroundStyle(.secondary)
            Text(url.path)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .help(url.path)
    }

    // MARK: - 共通パーツ

    private func panelHeader(_ title: String, systemImage: String,
                             count: Int, skipped: Int = 0) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            Text(String(format: String(localized: "合計 %d 件"), count))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if skipped > 0 {
                // クリックで対象外ファイルの一覧を表示
                Button {
                    showSkippedList = true
                } label: {
                    HStack(spacing: 3) {
                        Text(String(format: String(localized: "対象外 %d 件"), skipped))
                            .font(.caption.monospacedDigit())
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .help(String(localized: "振り分け対象外のファイル一覧を表示（その場に残ります）"))
                .popover(isPresented: $showSkippedList, arrowEdge: .bottom) {
                    skippedListView
                }
            }
            Spacer()
        }
    }

    // MARK: - 対象外ファイル一覧

    private var skippedListView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(String(localized: "対象外のファイル"), systemImage: "nosign")
                    .font(.headline)
                Text(String(format: String(localized: "%d 件"), allSkipped.count))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text("これらは振り分け対象外のため、元の場所にそのまま残ります。")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(allSkipped, id: \.url) { item in
                        skippedRow(item)
                    }
                }
            }
            .frame(maxHeight: 300)
        }
        .padding(12)
        .frame(width: 460)
    }

    private func skippedRow(_ item: SkippedFile) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc")
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.lastPathComponent)
                    .font(.callout.monospaced())
                Text(item.url.deletingLastPathComponent().path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: 8)

            Text(Self.reasonText(item.reason))
                .font(.caption2)
                .foregroundStyle(.orange)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Finder で表示"))
            .accessibilityLabel(String(format: String(localized: "%@を Finder で表示"), item.url.lastPathComponent))
        }
        .padding(.vertical, 3)
    }

    private static func reasonText(_ reason: SkipReason) -> String {
        switch reason {
        case .noExif:          String(localized: "EXIF なし")
        case .unreadable:      String(localized: "読み取れません")
        case .unsupportedType: String(localized: "非対応の種類")
        }
    }

    private func expandButtons(_ model: TreeExpansionModel) -> some View {
        HStack(spacing: 6) {
            Button(String(localized: "折りたたむ")) { model.apply(.none) }
                .help(String(localized: "表示だけが変わります。写真やフォルダは動きません"))
            Button(String(localized: "フォルダだけ表示")) { model.apply(.foldersOnly) }
                .help(String(localized: "表示だけが変わります。写真やフォルダは動きません"))
            Button(String(localized: "ファイルまで表示")) { model.apply(.all) }
                .help(String(localized: "表示だけが変わります。写真やフォルダは動きません"))
            Spacer()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
