import SwiftUI

struct BoardRepresentable: NSViewRepresentable {
    let controller: BoardController

    func makeNSView(context: Context) -> BoardScrollView { controller.scrollView }
    func updateNSView(_ nsView: BoardScrollView, context: Context) {}
}
