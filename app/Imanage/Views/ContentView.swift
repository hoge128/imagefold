import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(OrganizeStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(WatcherStore.self) private var watcher
    @State private var dropLocation: CGPoint?
    /// 候補フィールドを縦に広げて、すべて見せているか
    @State private var showsAllCandidates = false

    var body: some View {
        @Bindable var settings = settings

        VStack(spacing: 0) {
            // 上部: 振り分け階層エディタ（適用 / 候補）。出力先の切替は移動先パネルへ集約。
            // zIndex: チップの説明カード（オーバーレイ）が下のプレビュー領域に
            // はみ出しても隠れないようにする。
            HierarchyBarView(settings: settings, showsAllCandidates: $showsAllCandidates)
                // 低いウィンドウでも候補の行が切れないよう、縮めるのは下の一覧の方にする
                .fixedSize(horizontal: false, vertical: true)
                .zIndex(1)
            Divider()

            if let plan = store.plan {
                BeforeAfterView(plan: plan, didExecute: store.didExecute)
            } else {
                DropZoneView()
            }
            ActionBarView()
        }
        // 候補を広げている間は、下の一覧が狭くなりすぎないよう最小の高さを上げる
        .frame(minWidth: 720, minHeight: showsAllCandidates ? 600 : 520)
        // ファイルのドロップはウィンドウ全体で受ける（追加エリアの強調は位置で判定）
        .coordinateSpace(.named(FileDropTarget.coordinateSpace))
        .environment(\.fileDropLocation, dropLocation)
        .overlay {
            FileDropTarget(location: $dropLocation) { store.handleDrop($0) }
        }
        .overlay { ScanProgressView() }
        .alert(String(format: String(localized: "ディスク「%@」がつながっていません"), store.blockedUndo?.volume ?? ""),
               isPresented: Binding(get: { store.blockedUndo != nil },
                                    set: { if !$0 { store.blockedUndo = nil } }),
               presenting: store.blockedUndo) { blocked in
            Button(String(localized: "閉じる"), role: .cancel) {}
            Button(String(localized: "この操作をとばす"), role: .destructive) {
                store.skipBlockedUndo(blocked)
            }
        } message: { _ in
            Text("つないでから、もう一度「元に戻す」を押してください。\n\nもうつながない場合は、この操作をとばすと、それより前の操作を取り消せます。とばした操作は、後から取り消せません。")
        }
        // 階層・出力先が変わったらプレビューを再計算（EXIF は再読込しない）
        .onChange(of: settings.hierarchy) { _, _ in store.recomputePlan() }
        .onChange(of: settings.destinationMode) { _, _ in store.recomputePlan() }
        .onChange(of: settings.fixedDestinationPath) { _, _ in store.recomputePlan() }
    }
}

// MARK: - ScanProgressView
// 進捗は頻繁に変わる。ContentView で読むと画面全体が描き直しになるため、別のビューに分ける。

private struct ScanProgressView: View {
    @Environment(OrganizeStore.self) private var store

    var body: some View {
        let scans = store.scans
        if scans.isActive {
            VStack(spacing: 10) {
                Text("EXIF を解析中…")
                // 総数が確定するまで（ファイル収集中）は不確定表示
                if scans.total > 0 {
                    ProgressView(value: Double(scans.done), total: Double(scans.total))
                        .frame(width: 240)
                    Text(verbatim: "\(scans.done) / \(scans.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
