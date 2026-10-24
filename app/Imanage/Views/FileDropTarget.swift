import SwiftUI
import AppKit

// MARK: - FileDropTarget
// Finder からのファイル / フォルダのドロップを AppKit（NSDraggingDestination）で受ける。
//
// SwiftUI の dropDestination ではドラッグ画像の見え方を制御できず、大量のファイルを
// ドロップすると Finder 上の並びのままの大きな塊が、離した瞬間に拡大しながら消える。
// ここでは
// - ウィンドウに入った時点で件数バッジ付きの山（.pile）にまとめ、
// - 離した瞬間はドロップ位置へ吸い込まれるように縮めて消す（animatesToDestination）。
//
// マウス操作は下の SwiftUI へ素通しする（hitTest = nil）。ドラッグ先の判定は登録済みの
// ドラッグタイプで行われるため、ファイル以外のドラッグ（階層チップの並べ替え）にも干渉しない。

/// ドラッグ中のカーソル位置（ドロップ先ビューの左上原点座標）。ドラッグしていない間は nil。
extension EnvironmentValues {
    @Entry var fileDropLocation: CGPoint? = nil
}

struct FileDropTarget: NSViewRepresentable {
    /// ドロップ先ビューの座標空間名。fileDropLocation はこの座標系で表される。
    static let coordinateSpace = "fileDropTarget"

    @Binding var location: CGPoint?
    let onDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> DropView {
        let view = DropView()
        view.registerForDraggedTypes([.fileURL])
        return view
    }

    func updateNSView(_ view: DropView, context: Context) {
        view.onLocationChange = { location = $0 }
        view.onDrop = onDrop
    }

    final class DropView: NSView {
        var onLocationChange: (CGPoint?) -> Void = { _ in }
        var onDrop: ([URL]) -> Void = { _ in }

        private static let readOptions: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]

        // SwiftUI と同じ左上原点にして、ドラッグ位置をそのまま frame(in:) と比較できるようにする
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard sender.draggingPasteboard.canReadObject(
                forClasses: [NSURL.self], options: Self.readOptions) else { return [] }
            sender.draggingFormation = .pile
            return track(sender)
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            track(sender)
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            onLocationChange(nil)
        }

        override func draggingEnded(_ sender: NSDraggingInfo) {
            onLocationChange(nil)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: Self.readOptions) as? [URL] ?? []
            guard !urls.isEmpty else { return false }

            // 各ドラッグ画像の行き先をドロップ位置の小さな矩形にして、吸い込まれるように消す
            let point = convert(sender.draggingLocation, from: nil)
            let sink = NSRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)
            sender.animatesToDestination = true
            sender.enumerateDraggingItems(
                options: [], for: self, classes: [NSURL.self], searchOptions: Self.readOptions
            ) { item, _, _ in
                item.draggingFrame = sink
            }

            // 重い処理はドラッグセッションの完了後に回す
            let onDrop = onDrop
            DispatchQueue.main.async { onDrop(urls) }
            return true
        }

        private func track(_ sender: NSDraggingInfo) -> NSDragOperation {
            onLocationChange(convert(sender.draggingLocation, from: nil))
            return .copy
        }
    }
}
