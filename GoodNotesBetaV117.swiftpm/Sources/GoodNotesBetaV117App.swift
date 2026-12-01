import SwiftUI
import UIKit

@main
struct GoodNotesBetaV117App: App {
    var body: some Scene {
        WindowGroup {
            NotebookSurface()
                // V117: the system status bar (clock, battery, connectivity) must stay VISIBLE —
                // Bar 1 draws its own darker backdrop behind it. Hiding it left Bar 1 empty in
                // the installed .ipa even though the layout reserved `resolvedStatusInset()`.
                .ignoresSafeArea()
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
    // V117: never hide the system status bar — it has to stay visible above Bar 1.
    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
}

private struct NotebookSurface: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> NotebookHostViewController {
        NotebookHostViewController()
    }

    func updateUIViewController(_ uiViewController: NotebookHostViewController, context: Context) {}
}
