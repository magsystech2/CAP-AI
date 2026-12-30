import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// The words of a script someone wrote elsewhere.
enum ScriptFile {
    static let types: [UTType] = [.plainText, .rtf, .pdf]

    struct Problem: LocalizedError { let errorDescription: String? }

    static func read(_ url: URL) throws -> String {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 20_000_000 { throw Problem(errorDescription: "That file is too large for a script.") }
        let type = UTType(filenameExtension: url.pathExtension) ?? .plainText
        var text = ""
        if type.conforms(to: .pdf) { text = PDFDocument(url: url)?.string ?? "" }
        else if type.conforms(to: .rtf) { text = (try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string) ?? "" }
        else {
            var used = String.Encoding.utf8
            text = (try? String(contentsOf: url, usedEncoding: &used)) ?? (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .windowsCP1252)) ?? ""
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem(errorDescription: "No words could be read from that file. Try a text, RTF or PDF file.") }
        return String(text.prefix(60_000))
    }
}
