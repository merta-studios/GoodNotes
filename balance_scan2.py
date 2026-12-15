#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Balance-Scanner v2: Syntax-/Struktur-Gesundheit SÄMTLICHER bearbeiteter Dateien.

v2-Fixes ggü. v1:
- Klammern in Strings ('...', "...") und Kommentaren (//..., /*...*/) werden
  NICHT mehr gezählt (v1 zählte sie → falsche Alarme).
- Prüft: runde/eckige/geschweifte Balance pro Datei, Balance pro Top-Level-Klasse
  (geschweift), verdächtige doppelte Deklarationen, Zeilen mit nur Whitespace+}
  am Dateiende, und kollabierte Zeilen (';}'-Muster).
"""
import re, sys, os

ROOT = "GoodNotesBetaV221.swiftpm/Sources"
FILES = [
    "NotebookView.swift",
    "DocumentLibraryStore.swift",
    "HomeScreenView.swift",
    "PageTemplatesFeature.swift",
    "PagesSidebarView.swift",
    "ZoomViewFeature.swift",
    "TextPopoversViewController.swift",
    "GlobeWindowView.swift",
    "MoreTemplatesOverlayView.swift",
    "CoverTemplatesFeature.swift",
    "HomeCreateNotebookModalOverlay.swift",
]

def strip_comments_and_strings(src: str) -> str:
    """Ersetzt Strings durch '' und Kommentare durch Leerzeichen (Zeilenstruktur bleibt)."""
    out = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        # Zeilenkommentar
        if c == '/' and i + 1 < n and src[i+1] == '/':
            j = src.find('\n', i)
            if j == -1: j = n
            out.append(' ' * (j - i))
            i = j
        # Blockkommentar
        elif c == '/' and i + 1 < n and src[i+1] == '*':
            j = src.find('*/', i + 2)
            if j == -1: j = n - 2
            seg = src[i:j+2]
            out.append(''.join(ch if ch == '\n' else ' ' for ch in seg))
            i = j + 2
        # String (einfach/doppelt; Swift \" escape; interpolierte \(...) NICHT verschachtelt gescannt)
        elif c in ('"', "'"):
            quote = c
            j = i + 1
            while j < n:
                if src[j] == '\\':
                    j += 2
                    continue
                if src[j] == quote:
                    j += 1
                    break
                j += 1
            seg = src[i:j]
            out.append(''.join(ch if ch == '\n' else ' ' for ch in seg))
            i = j
        else:
            out.append(c)
            i += 1
    return ''.join(out)

def balance(text: str):
    res = {}
    for open_c, close_c in (('(', ')'), ('[', ']'), ('{', '}')):
        depth = 0
        min_depth = 0
        for ch in text:
            if ch == open_c: depth += 1
            elif ch == close_c:
                depth -= 1
                min_depth = min(min_depth, depth)
        res[open_c + close_c] = (depth, min_depth)
    return res

problems = []
for fname in FILES:
    path = os.path.join(ROOT, fname)
    with open(path, encoding="utf-8") as f:
        src = f.read()
    clean = strip_comments_and_strings(src)
    lines = clean.split('\n')
    src_lines = src.split('\n')

    # 1) globale Balance
    for pair, (d, m) in balance(clean).items():
        if d != 0 or m < 0:
            problems.append(f"{fname}: globale {pair}-Balance = {d} (min {m})")

    # 2) Top-Level-Klassen/Structs/Enums: geschweift balanciert?
    class_pat = re.compile(r'^(?:@objc\s+|public\s+|final\s+|private\s+|internal\s+)*'
                           r'(?:class|struct|enum|extension)\s+\w+', re.M)
    for m in class_pat.finditer(clean):
        # zähle { ab m.start()
        depth = 0
        end = None
        for k in range(m.start(), len(clean)):
            ch = clean[k]
            if ch == '{': depth += 1
            elif ch == '}':
                depth -= 1
                if depth == 0:
                    end = k
                    break
        if end is None:
            line_no = clean[:m.start()].count('\n') + 1
            problems.append(f"{fname}:{line_no}: Typ {m.group(0)[-40:]} schließt nie (offene Klammer)")

    # 3) kollabierte Zeilen: '}' direkt nach Code ohne Whitespace davor + Statement danach
    for ln, line in enumerate(src_lines, 1):
        if re.search(r'\S;\}', line) or re.search(r'\}\S', line):
            if '//' in line.split('}')[0]:
                continue
            problems.append(f"{fname}:{ln}: verdächtig kollabierte Zeile: {line.strip()[:80]}")

    # 4) doppelte Funktions-Deklarationen im selben Typ-Umfang (grob: ganze Datei)
    seen = {}
    for ln, line in enumerate(src_lines, 1):
        mm = re.match(r'\s*(?:@objc\s+)?(?:private\s+|public\s+|internal\s+|fileprivate\s+)?'
                      r'(?:static\s+)?func\s+(\w+)', line)
        if mm:
            name = mm.group(1)
            # Setter/Getter/getter-Attribute überspringen
            if name in seen:
                problems.append(f"{fname}:{ln}: doppelte func {name} (1. bei {seen[name]})")
            else:
                seen[name] = ln

    # 5) Leerzeilen-Überhang am Dateiende
    if src.endswith('\n\n\n'):
        problems.append(f"{fname}: >1 Leerzeile am Dateiende")

print(f"=== Balance-Scanner v2: {len(FILES)} Dateien ===")
if problems:
    print(f"PROBLEME ({len(problems)}):")
    for p in problems:
        print("  -", p)
    sys.exit(1)
print("ALLE BALANCEN GRÜN — keine Strukturprobleme.")
