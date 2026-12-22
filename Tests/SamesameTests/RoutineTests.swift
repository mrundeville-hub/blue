import Foundation
import Testing
@testable import Samesame

@Test func routinesComeDue() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = try #require(TimeZone(identifier: "Asia/Almaty"))
    func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! } // the 22nd is a Tuesday
    var r = Routine(prompt: "News", hour: 9, minute: 30, last: at(22, 8))
    #expect(!r.isDue(now: at(22, 9, 29), cal) && r.isDue(now: at(22, 9, 30), cal) && r.isDue(now: at(22, 15), cal))
    #expect(r.isDue(now: at(22, 23), cal) && r.isDue(now: at(25, 8), cal)) // missed while Blue was closed: once, later
    r.last = at(22, 9, 31)
    #expect(!r.isDue(now: at(22, 9, 32), cal) && r.isDue(now: at(23, 9, 30), cal))
    r.days = [2] // Mondays
    #expect(!r.isDue(now: at(23, 9, 30), cal) && r.isDue(now: at(28, 9, 31), cal))
    r.on = false
    #expect(!r.isDue(now: at(28, 9, 31), cal))
    // Late in the evening, noticed after midnight: the day it belongs to counts.
    let late = Routine(prompt: "x", hour: 23, minute: 50, days: [3], last: at(22, 12))
    #expect(late.isDue(now: at(23, 0, 5), cal))
    #expect(late.isDue(now: at(26, 12), cal) && !Routine(prompt: "x", hour: 23, minute: 50, days: [3], last: at(23, 0, 6)).isDue(now: at(26, 12), cal))
    let often = Routine(prompt: "x", last: at(22, 8), every: 2)
    #expect(!often.isDue(now: at(22, 9, 58), cal) && often.isDue(now: at(22, 10), cal))
}

@Test func routinesInWords() {
    func w(_ s: String) -> String? { Routine.when(s).map { "\($0.every ?? 0) \($0.hour):\($0.minute) \($0.days.sorted())" } }
    #expect(w("weekdays 9:00") == "0 9:0 [2, 3, 4, 5, 6]" && w("daily 8") == "0 8:0 []" && w("mon,thu 8:15") == "0 8:15 [2, 5]" && w("hourly") == "1 9:0 []")
    #expect(w("Every 2h") == "2 9:0 []" && w("7:30 pm") == "0 19:30 []" && w("weekends at 12am") == "0 0:0 [1, 7]" && w("Monday Friday 10") == "0 10:0 [2, 6]")
    for bad in ["", "sometimes", "25:00", "9:61", "every 0h", "foo 9:00", "13 pm"] { #expect(w(bad) == nil, "\(bad)") }
}

@MainActor @Test func skillsByName() {
    defer { Routines.skills = [] }
    Routines.skills = [Skill(name: "prices", prompt: "Compare prices."), Skill(name: "почта", prompt: "Mail.")]
    #expect(Routines.expanded("/prices in tenge") == "Compare prices.\n\nin tenge" && Routines.expanded("/Почта") == "Mail.")
    #expect(Routines.expanded("/unknown x") == "/unknown x" && Routines.expanded("prices") == "prices" && Routines.expanded("/") == "/")
    #expect(Routines.matching("/pr").count == 1 && Routines.matching("/").count == 2 && Routines.matching("/prices ").isEmpty && Routines.matching("pr").isEmpty)
}
