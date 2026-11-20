# GoodNotes-Beta – Versionsverlauf

**Aktuelle Version: 2** (`VERSION` ist maßgeblich).

| Version | Swift-Playgrounds-App | PR | Inhalt |
| --- | --- | --- | --- |
| 1 | `GoodNotesBetaV1.swiftpm` | [#5](https://github.com/merta-studios/GoodNotes/pull/5) | Erste benannte Beta-Version: schlankere Leisten, glattere Striche, Zoom-Gummiband und leere schwebende Zusatzleiste. |
| 2 | `GoodNotesBetaV2.swiftpm` | [#6](https://github.com/merta-studios/GoodNotes/pull/6) | Statusabstand, echte Eckrundungen, konstante Pencil-Schattenbreite mit neigungsabhängiger Spitze und neu proportionierte leere weiße Bar. |

Eine Version ist der **gemergte PR-Stand**, nicht ein frei erfundener Tag. Zur Wiederherstellung die tatsächliche PR-Nummer und ihren Merge-Commit über `gh pr view <Nummer> --json mergeCommit` ermitteln und dessen Dateistand auf dem *aktuellen* Arbeitsbranch als neuen PR gegen `main` bringen. Die Versionszahl und der Projektname werden dabei zurückgesetzt; die spätere Git-Historie bleibt zur Nachvollziehbarkeit erhalten. Doppelt vergebene Versionsnummern nach einer Wiederherstellung werden durch ihre PR-Nummern unterschieden.
