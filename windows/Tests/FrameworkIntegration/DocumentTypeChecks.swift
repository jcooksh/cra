import Foundation
import UniformTypeIdentifiers

func checkDocumentTypes() throws -> [(Bool, String)] {
    let remote = URL(string: "https://example.invalid/misleading.PDF")!
    let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: local, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: local) }
    let html = local.appendingPathComponent("Document.HTM")
    try Data("<!doctype html>".utf8).write(to: html)

    return [
        (AskOnPageDocument.kind(url: remote, mimeType: " Image/SVG+XML; charset=UTF-8 ") == .image,
         "original Ask on Page gives browser MIME priority over a misleading URL"),
        (AskOnPageDocument.kind(url: remote, mimeType: "application/x-cra-unmapped-document") == .other,
         "an unmapped browser MIME cannot become a PDF by its URL suffix"),
        (AskOnPageDocument.kind(url: remote) == .pdf && AskOnPageDocument.kind(url: html) == .html,
         "original Ask on Page classifies suffixes and local files without a network lookup"),
        (UTType(fileURL: local) == .folder && UTType(fileURL: local.appendingPathComponent("missing.html")) == nil,
         "local metadata distinguishes directories and missing files"),
        (UTType(filenameExtension: "JPG") == .jpeg && UTType(mimeType: "image/jpg") == .jpeg &&
            UTType.jpeg.conforms(to: .image) && UTType.jpeg.conforms(to: .data),
         "standard aliases share the same identifier and transitive conformance"),
        (UTType(filenameExtension: "ISO")?.conforms(to: .diskImage) == true &&
            UTType(filenameExtension: "7z")?.conforms(to: .archive) == true &&
            UTType(filenameExtension: "mp3")?.conforms(to: .audio) == true &&
            UTType(filenameExtension: "crx")?.identifier == "org.chromium.extension",
         "original download and extension-picker type categories are available"),
        (UTType(filenameExtension: "cra_unmapped_8096") == nil && UTType(mimeType: "image") == nil,
         "unmapped extensions and invalid MIME tags do not invent classifications"),
    ]
}
