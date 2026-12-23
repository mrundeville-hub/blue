import Foundation
import Testing
@testable import Samesame

@Test func notesAreSaidOnceAfterTheUpdate() throws {
    let name = "blue.test.\(UUID())", d = try #require(UserDefaults(suiteName: name))
    defer { d.removePersistentDomain(forName: name) }
    let json = #"{"tag_name":"v0.3.1","html_url":"https://github.com/a/b/releases/tag/v0.3.1","body":"- One\r\n- **Two**\r\n"}"#
    let r = try #require(Updates.release(Data(json.utf8)))
    #expect(r.notes == "- One\n- **Two**")
    #expect(Updates.arrived("0.3.1", in: d) == nil) // a first install has nothing to tell
    Updates.keep(r, in: d)
    #expect(Updates.arrived("0.3.0", in: d) == nil && Updates.arrived("", in: d) == nil) // started again before it got in
    #expect(Updates.arrived("0.3.1", in: d) == r)
    #expect(Updates.arrived("0.3.1", in: d) == nil) // once
    Updates.keep(r, in: d)
    #expect(Updates.arrived("0.3.2", in: d) == nil && Updates.arrived("0.3.1", in: d) == nil) // another one came by hand
    Updates.keep(.init(version: "0.3.3", page: r.page), in: d) // nothing written
    #expect(Updates.arrived("0.3.3", in: d) == nil)
}
