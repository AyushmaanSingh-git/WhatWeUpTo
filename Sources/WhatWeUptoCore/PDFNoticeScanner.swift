import Foundation
#if canImport(PDFKit)
import PDFKit
#endif
#if canImport(Vision) && canImport(AppKit)
import Vision
import AppKit
#endif

public enum PDFInspectionResult: Sendable, Equatable {
    /// Confirmed notice/circular PDF — safe to summarize for deadlines and instructions.
    case notice(text: String)
    /// Marks sheet, student list, notes, or any non-notice PDF — do NOT dump rows into AI.
    case nonNotice(displayName: String, summary: String)
}

public struct PDFNoticeScanner: Sendable {
    public init() {}

    /// Inspects a PDF locally and ONLY returns full extracted text when its filename
    /// or main header/title explicitly references a notice/circular/notification
    /// (and is NOT a marks sheet, absentee list, or student roster table).
    public func inspect(url: URL, displayName: String? = nil, maxPages: Int = 6, maxCharacters: Int = 4000) -> PDFInspectionResult {
        let rawName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = url.lastPathComponent
        let cleanName = readableDisplayName(rawName?.isEmpty == false ? rawName! : fallbackName)

        let lowerName = cleanName.lowercased()
        let nonNoticeNameCues = [
            "mark", "marks", "marklist", "marksheet", "sessional", "result", "grade",
            "absentee", "attendance", "defaulter", "assig", "submission", "list",
            "roster", "roll", "seating", "revision", "notes", "slides", "ppt", "pyq",
            "syllabus", "manual", "lab", "sheet", "score"
        ]
        if nonNoticeNameCues.contains(where: { lowerName.contains($0) }) && !lowerName.contains("notice") {
            return .nonNotice(displayName: cleanName, summary: nonNoticeSummary(for: cleanName, lowerName: lowerName))
        }

        guard let extracted = extractText(from: url, maxPages: maxPages, maxCharacters: maxCharacters) else {
            return .nonNotice(displayName: cleanName, summary: "Check \(cleanName) in WhatsApp for full details.")
        }

        let lines = extracted
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let titleHeader = lines.prefix(12).joined(separator: " ").lowercased()

        // Detect tabular student lists / marks sheets even if named with a random UUID
        if looksLikeStudentTableOrMarksSheet(lines: lines, header: titleHeader) {
            return .nonNotice(
                displayName: cleanName,
                summary: nonNoticeSummary(for: cleanName, lowerName: "\(lowerName) \(titleHeader)")
            )
        }

        // Only scan full contents when the filename OR main title/header references a notice/circular
        let noticeTitleCues = [
            "notice", "circular", "office order", "notification", "corrigendum",
            "addendum", "announcement", "public notice", "academic notice",
            "examination notice", "exam notice", "important notice", "official notice"
        ]
        let isNotice = noticeTitleCues.contains(where: { lowerName.contains($0) || titleHeader.contains($0) })
        guard isNotice else {
            return .nonNotice(displayName: cleanName, summary: "Check \(cleanName) in WhatsApp for full details.")
        }

        return .notice(text: extracted)
    }

    /// Raw text extractor used for explicitly imported PDFs or internal inspection.
    public func extractText(from url: URL, maxPages: Int = 10, maxCharacters: Int = 6000) -> String? {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        #if canImport(PDFKit)
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { return nil }

        let limit = min(doc.pageCount, maxPages)
        var chunks: [String] = []
        var totalChars = 0

        for idx in 0..<limit {
            guard let page = doc.page(at: idx) else { continue }
            var pageText = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if pageText.isEmpty && idx < 4 {
                pageText = ocrText(from: page) ?? ""
            }

            if !pageText.isEmpty {
                chunks.append(pageText)
                totalChars += pageText.count
                if totalChars >= maxCharacters { break }
            }
        }

        let joined = chunks.joined(separator: "\n\n")
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !joined.isEmpty else { return nil }
        if joined.count > maxCharacters {
            let endIdx = joined.index(joined.startIndex, offsetBy: maxCharacters)
            return String(joined[..<endIdx]) + "..."
        }
        return joined
        #else
        return nil
        #endif
    }

    private func looksLikeStudentTableOrMarksSheet(lines: [String], header: String) -> Bool {
        let tableHeaderCues = [
            "roll no", "student id", "studentid", "student name", "sessional test",
            "absentee", "have not submitted", "following students", "marks sheet",
            "marksheet", "marks obtained", "total marks", "ass1", "ass2", "(/50)", "(/100)"
        ]
        if tableHeaderCues.contains(where: { header.contains($0) }) {
            return true
        }
        // Count rows containing student roll numbers / IDs (6-12 digit sequences)
        let idPattern = #"\b\d{6,12}\b"#
        guard let regex = try? NSRegularExpression(pattern: idPattern) else { return false }
        var tableRowCount = 0
        for line in lines.prefix(60) {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if regex.numberOfMatches(in: line, range: range) >= 1 {
                tableRowCount += 1
            }
        }
        return tableRowCount >= 4
    }

    private func nonNoticeSummary(for displayName: String, lowerName: String) -> String {
        if lowerName.contains("mark") || lowerName.contains("sessional") || lowerName.contains("score") || lowerName.contains("result") {
            return "Marks sheet shared (\(displayName)) — open this PDF in WhatsApp to check your marks."
        }
        if lowerName.contains("not submitted") || lowerName.contains("defaulter") || lowerName.contains("assig") || lowerName.contains("absent") || lowerName.contains("attendance") {
            return "Student status list shared (\(displayName)) — open this PDF in WhatsApp to check your name/status."
        }
        return "Check \(displayName) in WhatsApp for full details."
    }

    private func readableDisplayName(_ name: String) -> String {
        let stem = name.lowercased().hasSuffix(".pdf")
            ? String(name.dropLast(4))
            : name
        // Replace ugly raw UUID filenames (e.g. `5ef8ec1a-71ee-42e0-9868-41d331165461`)
        let uuidPattern = #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#
        if stem.range(of: uuidPattern, options: .regularExpression) != nil {
            return "attached PDF"
        }
        return name
    }

    #if canImport(PDFKit) && canImport(Vision) && canImport(AppKit)
    private func ocrText(from page: PDFPage) -> String? {
        let image = page.thumbnail(of: NSSize(width: 1400, height: 1800), for: .mediaBox)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        var recognizedLines: [String] = []
        let request = VNRecognizeTextRequest { req, _ in
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            recognizedLines = observations.compactMap { $0.topCandidates(1).first?.string }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        let joined = recognizedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }
    #endif
}
