import Foundation
import Testing
@testable import UsageCore

@Suite("Wire dates")
struct WireDateTests {
    @Test func unsetValues() {
        #expect(WireDate.parse(nil) == nil)
        #expect(WireDate.parse("") == nil)
        #expect(WireDate.parse("0001-01-01T00:00:00Z") == nil)
        #expect(WireDate.parse("1970-01-01T00:00:00Z") == nil)
        #expect(WireDate.parse("not a date") == nil)
    }

    @Test func offsetsAndFractions() {
        #expect(WireDate.parse("2026-11-22T13:00:00+01:00") == date("2026-11-22T12:00:00Z"))
        let nanos = WireDate.parse("2026-11-22T12:00:00.5Z")
        #expect(nanos == date("2026-11-22T12:00:00.500Z"))
    }
}
