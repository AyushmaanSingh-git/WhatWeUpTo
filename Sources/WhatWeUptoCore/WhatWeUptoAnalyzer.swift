import Foundation

public struct WhatWeUptoAnalyzer: Sendable {
    private let parser = WhatsAppParser()
    private let filter = NoiseFilter()
    private let localExtractor = LocalExtractor()
    private let llmExtractor = LLMExtractor()

    public init() {}

    public func analyze(
        officialText: String,
        unofficialText: String,
        config: LLMConfig = LLMConfig()
    ) async -> AnalysisReport {
        let officialMessages = officialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : parser.parse(officialText, group: .official)
        let unofficialMessages = unofficialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : parser.parse(unofficialText, group: .unofficial)

        return await analyze(messages: officialMessages + unofficialMessages, config: config)
    }

    public func analyze(
        messages: [ChatMessage],
        config: LLMConfig = LLMConfig()
    ) async -> AnalysisReport {
        let classified = filter.classify(messages)
        let baseline = localExtractor.extract(from: classified)
        let signals = classified.filter { $0.decision == .signal }

        return await llmExtractor.enhanceReport(signals: signals, baseline: baseline, config: config)
    }

    public func formatMarkdown(_ report: AnalysisReport) -> String {
        var out: [String] = []
        out.append("# WhatWeUpTo! Summary")
        out.append("")
        out.append("- Total messages scanned: **\(report.stats.totalMessages)** (Official: \(report.stats.officialMessages), Unofficial: \(report.stats.unofficialMessages))")
        out.append("- Signal kept: **\(report.stats.signalMessages)** | Noise/BS removed: **\(report.stats.noiseDropped)** (\(report.stats.noiseReductionPercent)% noise filtered)")
        out.append("- Unread checklist items: **\(report.unreadFeedItems.count)**")
        out.append("- Extractor: `\(report.stats.providerUsed)`")
        out.append("")

        out.append("## Deadlines Manager (\(report.deadlines.count))")
        if report.deadlines.isEmpty {
            out.append("_No deadlines detected._")
        } else {
            for d in report.deadlines {
                out.append("- **[\(d.priority.rawValue.uppercased())]** [\(d.category)] **\(d.subject)**: \(d.title) — Due: **\(d.dueText)** _(\(d.sourceGroup.displayName))_")
            }
        }
        out.append("")

        out.append("## To-Do List (\(report.todos.count))")
        if report.todos.isEmpty {
            out.append("_No action items detected._")
        } else {
            for t in report.todos {
                let mark = t.isCompleted ? "x" : " "
                out.append("- [\(mark)] **\(t.subject)** (\(t.priority.rawValue)): \(t.title) _via \(t.sender) [\(t.sourceGroup.rawValue)]_")
            }
        }
        out.append("")

        out.append("## Updates Menu (\(report.updates.count))")
        if report.updates.isEmpty {
            out.append("_No updates detected._")
        } else {
            for u in report.updates {
                out.append("- **[\(u.category)]** \(u.title) — \(u.summary) _(\(u.sourceGroup.displayName))_")
            }
        }
        out.append("")

        out.append("## Study Material Organiser (\(report.studyMaterials.count))")
        if report.studyMaterials.isEmpty {
            out.append("_No study links or files detected._")
        } else {
            for m in report.studyMaterials {
                out.append("- **[\(m.subject) / \(m.materialType)]** \(m.title): \(m.urlOrAttachment) _(shared by \(m.sharedBy))_")
            }
        }
        out.append("")

        out.append("## BS Removed From Unofficial Group (Sample)")
        let unofficialNoise = report.droppedNoiseSamples.filter { $0.message.group == .unofficial }.prefix(10)
        if unofficialNoise.isEmpty {
            out.append("_None_")
        } else {
            for n in unofficialNoise {
                out.append("- `\(n.message.sender)`: \"\(n.message.text.replacingOccurrences(of: "\n", with: " "))\" — _\(n.reasons.joined(separator: ", "))_")
            }
        }

        return out.joined(separator: "\n")
    }
}
