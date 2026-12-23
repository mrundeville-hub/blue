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
