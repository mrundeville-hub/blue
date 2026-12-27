import AppKit
import Vision

/// Copy Text from Image in the page's menu: the words a picture shows, read on this Mac.
enum PictureText {
    /// Line by line, from top to bottom; empty when there are none.
    static func read(_ picture: CGImage) async throws -> String {
        var find = RecognizeTextRequest()
        find.recognitionLevel = .accurate
        find.automaticallyDetectsLanguage = true
        return try await find.perform(on: picture).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Below WebKit's own Copy Image, which also brings the picture here: it alone can take any the page shows, whatever site it is from.
    @MainActor static func extend(_ menu: NSMenu, _ browser: Browser) {
        guard let i = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierCopyImage" }), let action = menu.items[i].action else { return }
        let theirs = menu.items[i], target = theirs.target
        let ours = MenuAction.item(L("Copy Text from Image")) {
            let board = NSPasteboard.general, before = board.changeCount
            let held = (board.pasteboardItems ?? []).map { old in
                let new = NSPasteboardItem()
                for type in old.types { if let data = old.data(forType: type) { new.setData(data, forType: type) } }
                return new
            }
            NSApp.sendAction(action, to: target, from: theirs)
            Task {
                // The picture comes from the page's own process, a moment later.
                for _ in 0..<80 where board.changeCount == before || board.data(forType: .tiff) == nil { try? await Task.sleep(for: .milliseconds(25)) }
                guard board.changeCount != before else { return browser.show(L("Couldn't read this image")) }
                let after = board.changeCount
                let picture = board.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.cgImage }
                let text = if let picture { try? await read(picture) } else { String?.none }
                if let text, !text.isEmpty {
                    board.clearContents()
                    board.setString(text, forType: .string)
                    return browser.show(L("Text copied"))
                }
                if board.changeCount == after { // nothing to give: what was copied before comes back
                    board.clearContents()
                    board.writeObjects(held)
                }
                browser.show(text == nil ? L("Couldn't read this image") : L("No text in this image"))
            }
        }
        ours.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: nil)
        menu.insertItem(ours, at: i + 1)
    }
}
