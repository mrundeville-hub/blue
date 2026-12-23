import Foundation
import JavaScriptCore
import Testing

/// The translator follows the voice (and never rests) only for those who asked it to.
@Test func theTranslatorRests() throws {
    let shim = try String(contentsOf: URL(filePath: #filePath).appending(path: "../../../Resources/vot/shim.js").standardizedFileURL, encoding: .utf8)
    for (before, after) in [("{}", "false"), ("{ enabledSmartDucking: true }", "true"), ("{ enabledSmartDucking: false }", "false")] {
        let ctx = try #require(JSContext())
        ctx.evaluateScript("""
            const kept = \(before); globalThis.fetch = () => {};
            globalThis.browser = { runtime: { sendNativeMessage: async () => 'ru' }, storage: { local: { get: async () => ({ ...kept }), set: async v => { Object.assign(kept, v) } } } };
            """)
        ctx.evaluateScript(shim)
        #expect(ctx.exception == nil)
        #expect(ctx.evaluateScript("String(kept.enabledSmartDucking)").toString() == after, "\(before)")
    }
}

/// Into the user's language, and only that one is left alone; what was picked in VOT's menu stays. Blue hears when it's in place.
@Test func theTranslatorsLanguage() throws {
    let shim = try String(contentsOf: URL(filePath: #filePath).appending(path: "../../../Resources/vot/shim.js").standardizedFileURL, encoding: .utf8)
    for (before, after) in [("{}", "ru|ru|true"), ("{ responseLanguage: 'kk' }", "kk|kk|true"), ("{ responseLanguage: 'ru', dontTranslateLanguages: [] }", "ru||true")] {
        let ctx = try #require(JSContext())
        ctx.evaluateScript("""
            const kept = \(before); let ready; globalThis.fetch = () => {};
            globalThis.browser = { runtime: { sendNativeMessage: async (_, m) => { if (m.ready) ready = !!kept.responseLanguage && 'enabledSmartDucking' in kept; return 'ru' } }, storage: { local: { get: async () => ({ ...kept }), set: async v => { Object.assign(kept, v) } } } };
            """)
        ctx.evaluateScript(shim)
        #expect(ctx.evaluateScript("[kept.responseLanguage, kept.dontTranslateLanguages, ready].join('|')").toString() == after, "\(before)")
    }
}

/// Into a page already open WebKit puts scripts in the manifest's order: VOT's page part needs its prelude before it.
@Test func theTranslatorsScriptsAreInOrder() throws {
    let data = try Data(contentsOf: URL(filePath: #filePath).appending(path: "../../../Resources/vot/manifest.json").standardizedFileURL)
    let scripts = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["content_scripts"] as? [[String: Any]]).flatMap { $0["js"] as? [String] ?? [] }
    let last = try #require(scripts.lastIndex(of: "content-scripts/prelude.js")), first = try #require(scripts.firstIndex(of: "content-scripts/content.js"))
    #expect(last < first)
}
