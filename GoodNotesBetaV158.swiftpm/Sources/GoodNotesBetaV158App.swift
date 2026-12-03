import SwiftUI
import UIKit

@main
struct GoodNotesBetaV158App: App {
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
/// buffering delay (V88 #9), and acts as the authoritative parent VC for Bar 3 panels (V90).
private final class NotebookHostViewController: UIViewController {
    private let notebookView = NotebookView(frame: .zero)

    override func loadView() {
        notebookView.hostViewController = self
        view = notebookView
        // V116 (#13): temporary demo-only console output (see DevConsoleTheater.swift).
        DevConsoleTheater.startSession()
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
