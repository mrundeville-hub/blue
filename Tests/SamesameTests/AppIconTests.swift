import AppKit
import Testing
@testable import Samesame

/// A name in the settings without its picture would leave the Dock with the usual icon.
@Test func everyAppIconHasItsPicture() throws {
    let resources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources").standardized
    for icon in AppIcon.allCases { #expect(NSImage(contentsOf: resources.appending(path: icon.file)) != nil, "\(icon)") }
    let files = try FileManager.default.contentsOfDirectory(atPath: resources.appending(path: "appicons").path)
    #expect(files.count == AppIcon.allCases.count - 1)
}
