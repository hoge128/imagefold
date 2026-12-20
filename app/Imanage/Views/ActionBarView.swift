import SwiftUI

/// 画面下部の操作バー: 実行 / クリア / Undo / 進捗・結果表示
struct ActionBarView: View {
    @Environment(OrganizeStore.self) private var store
    @Environment(SettingsStore.self) private var settings

    private var isCopy: Bool { settings.transferMode == .copy }

    var body: some View {
        @Bindable var settings = settings

        HStack(spacing: 12) {
            if store.isExecuting {
                ProgressView(value: Double(store.progressDone),
                             total: Double(max(store.progressTotal, 1)))
                    .frame(maxWidth: 200)
                Text(verbatim: "\(store.progressDone) / \(store.progressTotal)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if let message = store.statusMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(store.didExecute ? .green : .secondary)
                    .lineLimit(2)
                    .help(message)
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
                    Picker(String(localized: "振り分け方"), selection: $settings.transferMode) {
                        Text("移動").tag(TransferMode.move)
                        Text("コピー").tag(TransferMode.copy)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(store.isExecuting)
                    .help(String(localized: "移動: 写真を出力先へ移します\nコピー: 元の写真を残して、出力先に複製します"))

                    Button(String(localized: "クリア")) {
                        store.reset()
                    }
                    .disabled(store.isExecuting)

                    Button {
                        store.execute()
                    } label: {
                        Label(isCopy ? String(localized: "コピーを実行") : String(localized: "振り分けを実行"),
                              systemImage: isCopy ? "plus.square.on.square" : "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.isExecuting || store.isScanning || store.plan?.isEmpty != false)
                }
            }
        }
        .padding(12)
        .background(.bar)
    }
}
