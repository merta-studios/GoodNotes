import SwiftUI

@main
struct GoodNotesBetaV12App: App {
    var body: some Scene {
        WindowGroup {
            NotebookSurface()
                .ignoresSafeArea()
                .statusBarHidden()
        }
    }
}

private struct NotebookSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> NotebookView { NotebookView(frame: .zero) }
    func updateUIView(_ view: NotebookView, context: Context) {}
}
