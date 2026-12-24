import SwiftUI

/// 画面下部の操作バー: 実行 / クリア / Undo / 進捗・結果表示
struct ActionBarView: View {
    @Environment(OrganizeStore.self) private var store
    @Environment(SettingsStore.self) private var settings

    private var isCopy: Bool { settings.transferMode == .copy }
    /// 直前の実行で振り分けられなかった写真
    private var errors: [OrganizeError] { store.lastResult?.errors ?? [] }

    private var wasStopped: Bool { store.lastResult?.stoppedAfter != nil }

    private var messageColor: Color {
        guard store.didExecute else { return .secondary }
        if !errors.isEmpty || store.lastResult?.lostVolume != nil { return .orange }
        return wasStopped ? .primary : .green
    }

    var body: some View {
        HStack(spacing: 12) {
            if store.isExecuting {
                ProgressView(value: Double(store.progressDone),
                             total: Double(max(store.progressTotal, 1)))
                    .frame(maxWidth: 200)
                Text(verbatim: "\(store.progressDone) / \(store.progressTotal)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                if store.isOrganizing { stopButton }
            } else if let message = store.statusMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(messageColor)
                    .lineLimit(2)
                    .help(message)
                if !errors.isEmpty {
                    ErrorListButton(errors: errors)
                }
            }

            Spacer()

            // 標準ボタンスタイルを使う。macOS 26 ではツールバー等の適切な場所で
            // システムが自動的に新デザインを適用するため、手動の glass 化はしない。
            // 完了状態: 元に戻す（強調）+ 新規
            if store.didExecute {
                Button {
                    store.reset()
                } label: {
                    Label(String(localized: "新規"), systemImage: "plus")
                }
                .disabled(store.isExecuting)

                Button {
                    store.undo()
                } label: {
                    Label(String(localized: "元に戻す"), systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.canUndo || store.isExecuting)
                .help(isCopy ? String(localized: "コピーをゴミ箱へ移します（元の写真はそのまま）")
                             : String(localized: "この振り分けを取り消します"))
            } else {
                // プレビュー / 初期状態: 元に戻す（前回の操作）
                Button {
                    store.undo()
                } label: {
                    Label(String(localized: "元に戻す"), systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.canUndo || store.isExecuting)
                .help(String(localized: "直前の振り分け操作を取り消します"))

                if store.plan != nil {
                    Button(String(localized: "クリア")) {
                        store.reset()
                    }
                    .disabled(store.isExecuting)

                    executeButton
                }
            }
        }
        .padding(12)
    }

    // MARK: - 止めるボタン

    /// 進捗の横に置く。実行ボタンと同じ場所に出すと、ダブルクリックしただけで止まってしまう。
    private var stopButton: some View {
        Button {
            store.stop()
        } label: {
            Label(store.isStopping ? String(localized: "止めています…") : String(localized: "止める"),
                  systemImage: "stop.fill")
        }
        .keyboardShortcut(.cancelAction)
        .disabled(!store.canStop)
        .fixedSize()
        .help(String(localized: "残りをやめます。済んだ分はそのまま残り、後から元に戻せます"))
    }

    // MARK: - 実行ボタン

    /// 左側を押すと実行、▾ を押すと移動とコピーを選ぶ。選ぶだけでは実行せず、ボタンの名前が変わる。
    /// Menu(primaryAction:) は macOS では borderedProminent や tint を無視して灰色になるため、2 つのボタンをつなげて作る。
    private var executeButton: some View {
        HStack(spacing: 1) {
            Button {
                store.execute()
            } label: {
                Label(isCopy ? String(localized: "コピーを実行") : String(localized: "移動を実行"),
                      systemImage: isCopy ? "plus.square.on.square" : "play.fill")
            }
            .buttonStyle(SplitButtonStyle(part: .action))
            .keyboardShortcut(.defaultAction)

            Menu {
                modeItem(.move, title: String(localized: "移動"),
                         detail: String(localized: "写真を移動先へ移します"))
                modeItem(.copy, title: String(localized: "コピー（複製）"),
                         detail: String(localized: "元の写真を残して、同じものを作ります"))
            } label: {
                Label(String(localized: "移動とコピーを切り替える"), systemImage: "chevron.down")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 10, weight: .bold))
            }
            .menuStyle(.button)
            .buttonStyle(SplitButtonStyle(part: .menu))
            .menuIndicator(.hidden)
            // メニューの中身は一度作られると更新されず、チェック印が前の選択のまま残る。選び直すたびに作り直す。
            .id(settings.transferMode)
            .help(String(localized: "移動とコピーを切り替える"))
        }
        .fixedSize()
        .disabled(store.isExecuting || store.isScanning || store.plan?.isEmpty != false)
    }

    private func modeItem(_ mode: TransferMode, title: String, detail: String) -> some View {
        // Toggle にすると、選んでいる方にチェック印が付く
        Toggle(isOn: Binding(get: { settings.transferMode == mode },
                             set: { _ in settings.transferMode = mode })) {
            Text(title)
            Text(detail)
        }
    }
}

// MARK: - ErrorListButton

/// 振り分けられなかった写真の名前と理由を一覧で見せるボタン
private struct ErrorListButton: View {
    let errors: [OrganizeError]
    @State private var isShown = false

    var body: some View {
        Button(String(localized: "エラーの内容を見る")) { isShown = true }
            .fixedSize()
            .popover(isPresented: $isShown, arrowEdge: .top) {
                ErrorListView(errors: errors)
            }
    }
}

private struct ErrorListView: View {
    let errors: [OrganizeError]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(String(localized: "振り分けられなかった写真"), systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(String(format: String(localized: "%d 件"), errors.count))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text("Imagefold は、これらの写真を動かしていません。")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                        row(error)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 300)
        }
        .padding(12)
        .frame(width: 460)
    }

    private func row(_ error: OrganizeError) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let file = error.file {
                Text(file.lastPathComponent)
                    .font(.callout.monospaced())
                Text(file.deletingLastPathComponent().path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Text(error.reason)
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textSelection(.enabled)
    }
}

// MARK: - SplitButtonStyle

/// 「実行 | ▾」をひとつながりの青いボタンに見せる。大きさと色は標準の borderedProminent に合わせる。
private struct SplitButtonStyle: ButtonStyle {
    enum Part { case action, menu }
    let part: Part

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appearsActive) private var appearsActive

    private static let radius: CGFloat = 6

    private var shape: UnevenRoundedRectangle {
        let left = part == .action ? Self.radius : 0
        let right = part == .menu ? Self.radius : 0
        return UnevenRoundedRectangle(topLeadingRadius: left, bottomLeadingRadius: left,
                                      bottomTrailingRadius: right, topTrailingRadius: right)
    }

    func makeBody(configuration: Configuration) -> some View {
        // 標準のボタンと同じく、使えないときとウィンドウが奥にあるときは灰色にする
        let isProminent = isEnabled && appearsActive
        configuration.label
            .padding(.horizontal, part == .action ? 12 : 8)
            .frame(height: 24)
            .foregroundStyle(isProminent ? AnyShapeStyle(.white)
                                         : AnyShapeStyle(isEnabled ? .primary : .tertiary))
            .background(isProminent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: shape)
            .overlay { shape.fill(.black.opacity(configuration.isPressed ? 0.15 : 0)) }
            .contentShape(shape)
    }
}
