import SwiftUI
import UIKit

@main
struct GoodNotesBetaV182App: App {
    var body: some Scene {
        WindowGroup {
            NotebookSurface()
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

    // V181 (#11): The bottom edge must NOT defer the system gesture — iPadOS
    // treated the app like a full-screen game and required two swipes to close
    // (once to reveal the home indicator, once to leave). Keeping the side edges
    // deferred preserves Pencil edge delivery; the bottom edge closes on a single
    // pull again.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.left, .right] }
    override var prefersStatusBarHidden: Bool { false }
}

private struct NotebookSurface: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> NotebookHostViewController {
        NotebookHostViewController()
    }

    func updateUIViewController(_ uiViewController: NotebookHostViewController, context: Context) {}
}
