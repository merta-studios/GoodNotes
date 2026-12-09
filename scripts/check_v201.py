#!/usr/bin/env python3
"""Regression contract for lazy-load recovery when a page manifest is unavailable."""
from pathlib import Path

source = Path(__file__).resolve().parents[1] / "GoodNotesBetaV201.swiftpm/Sources/DocumentLibraryStore.swift"
text = source.read_text()
start = text.index("func loadDocumentPageSkeletons(")
end = text.index("/// Loads a single page asynchronously", start)
loader = text[start:end]
missing_manifest = loader.index("guard let mData = try? Data(contentsOf: mURL)")
recovery = loader.index("self.readPagesFromDisk(for: documentID)", missing_manifest)
completion = loader.index("completion(LazyDocumentLoadResult(pages: recovered, unloadedPageIDs: []))", missing_manifest)
assert missing_manifest < recovery < completion
assert "let fallback = [NotebookPage(strokes: [], template: .defaultBlankA5)]" not in loader[:loader.index("let total = manifest.pageIDs.count")]
assert "func readPersistedPages(for documentID: UUID) -> [NotebookPage]?" in text
assert "manifest.json missing/corrupt" in text
print("OK: lazy page loading recovers persisted page files instead of substituting a blank A5 page")
