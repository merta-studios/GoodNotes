import SwiftUI
import UIKit

@main
struct GoodNotesBetaV88App: App {
    var body: some Scene {
        WindowGroup {
            NotebookSurface()
                .ignoresSafeArea()
                .statusBarHidden()
        }
    }
}

/// Hosts `NotebookView` inside a UIViewController that defers all system screen-edge
/// gestures so iPadOS delivers Apple Pencil contact immediately without edge-gesture
/// buffering delay (V88 #9).
private final class NotebookHostViewController: UIViewController {
    private let notebookView = NotebookView(frame: .zero)

    override func loadView() {
        view = notebookView
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var prefersStatusBarHidden: Bool { true }
}

private struct NotebookSurface: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> NotebookHostViewController {
        NotebookHostViewController()
    }

    func updateUIViewController(_ uiViewController: NotebookHostViewController, context: Context) {}
}
