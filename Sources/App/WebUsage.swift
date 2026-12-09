import Foundation

/// The figures of an account whose login here cannot ask the usage endpoint,
/// read through its claude.ai sign-in instead: the answer claude.ai's own
/// usage page draws, each model's week included.
enum WebUsage {
    struct Held: Equatable {
        var reading: UsageAPI.Reading
        var fetched: Date
    }

    /// A page of claude.ai is loaded to ask from, so this is asked while
    /// somebody is looking and never on a clock.
    static let rest: TimeInterval = 5 * 60
    static let pressedRest: TimeInterval = 30

    static func path(organization: String) -> String {
        "/api/organizations/\(organization)/usage?skip_spend=1"
    }

    static func mayAsk(last: Date?, pressed: Bool, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= (pressed ? pressedRest : rest)
    }
}
