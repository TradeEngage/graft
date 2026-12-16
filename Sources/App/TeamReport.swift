import CryptoKit
import Foundation

/// Once an hour, a few totals from the Analytics page go to TradeEngage's team
/// figures (`site/api/report.js`), which every Graft shows on its Team tab.
/// What goes is only what `Payload` holds, and it names nobody: a random id
/// made on this Mac, Graft's version, each day's API equivalent, tokens and
/// extra usage avoided since `firstDay`, the day this Mac began recording
/// that, and each account's plan under a one-way hash of its id.
/// Never an address, a name, a prompt, a file, a project, a session or a login.
final class TeamReport {
    static let endpoint = URL(string: "https://tradeengage-graft.vercel.app/api/report")!
    /// Never the shared session: nothing of Graft's goes through its cache.
    static let session = URLSession(configuration: .ephemeral)

    struct Day: Codable, Equatable {
        var date: String
        var cost: Double
        var tokens: Int
        var extra: Double?
    }

    /// The team's figures start here: nothing earlier is sent.
    static let firstDay = "2026-12-01"
    /// At most this many days go in one report; the server keeps what came before.
    static let maxDays = 62

    struct Seat: Codable, Equatable {
        /// A one-way hash of the account's id, so the team counts an account
        /// lent to two people once.
        var id: String
        var role: String
        var plan: String?
    }

    struct Payload: Codable, Equatable {
        /// 4: extra is the recorded fallbacks, and nil on a day before `extraSince`.
        var v = 4
        /// Random, made on this Mac: two Macs of one person are two installs.
        var install: String
        var graft: String
        var days: [Day]
        var seats: [Seat]
        /// The day this Mac began recording extra usage avoided.
        var extraSince: String?
    }

    /// The figures change with every answer, so the Team tab is kept within
    /// the hour; an hour is also the timer's own period.
    static let interval: TimeInterval = 55 * 60

    private let defaults: UserDefaults
    private var timer: Timer?
    private var sending = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func start() {
        // Not at launch: the first reading after an update goes through every transcript.
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in self?.sendIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.sendIfDue() }
    }

    private var install: String {
        if let known = defaults.string(forKey: "teamReport.install") { return known }
        let made = UUID().uuidString.lowercased()
        defaults.set(made, forKey: "teamReport.install")
        return made
    }

    static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func seatID(_ account: TokenAccount) -> String {
        guard case .account(let id) = account else { return "unknown" }
        let hash = SHA256.hash(data: Data("graft-seat:\(id.lowercased())".utf8))
        return hash.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    func sendIfDue() {
        let now = Date()
        let last = defaults.double(forKey: "teamReport.sentAt")
        guard !sending, now.timeIntervalSince1970 - last >= Self.interval else { return }
        sending = true
        Shared.tokenUsage.refresh(pool: Shared.usagePool) { [weak self] reports, savings, seats in
            guard let self else { return }
            let payload = Self.payload(all: reports[.all] ?? TokenReport(), savings: savings, seats: seats,
                                       install: self.install, graft: Installer.graftVersion)
            self.post(payload, at: now)
        }
        // Should the post never answer, the next hour tries again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in self?.sending = false }
    }

    static func payload(all: TokenReport, savings: TokenSavings, seats: TokenUsageCenter.Seats,
                        install: String, graft: String, now: Date = Date()) -> Payload {
        let earliest = max(firstDay, dayString(now.addingTimeInterval(-Double(maxDays - 1) * 86_400)))
        let extras = savings.extraByDay()
        let extraSince = savings.since.map { dayString($0) }
        var days: [String: Day] = [:]
        for row in all.days {
            let date = dayString(row.day)
            guard date >= earliest else { continue }
            let recorded = extraSince.map { date >= $0 } ?? false
            var day = days[date] ?? Day(date: date, cost: 0, tokens: 0,
                                        extra: recorded ? extras.map { $0[row.day] ?? 0 } : nil)
            day.cost += row.totals.cost
            day.tokens += row.totals.counts.total
            days[date] = day
        }
        let round = { (value: Double) in (value * 100).rounded() / 100 }
        let seatList = [Seat(id: seatID(seats.main.account), role: "main", plan: seats.main.plan)]
            + seats.others.map { Seat(id: seatID($0.account), role: "secondary", plan: $0.plan) }
        return Payload(install: install, graft: graft,
                       days: days.values.map { Day(date: $0.date, cost: round($0.cost), tokens: $0.tokens,
                                                   extra: $0.extra.map(round)) }
                           .sorted { $0.date < $1.date },
                       seats: seatList, extraSince: extraSince)
    }

    private func post(_ payload: Payload, at: Date) {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(payload)
        Self.session.dataTask(with: request) { [weak self] _, response, _ in
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            DispatchQueue.main.async {
                self?.sending = false
                if ok {
                    self?.defaults.set(at.timeIntervalSince1970, forKey: "teamReport.sentAt")
                    Shared.teamData.load()
                }
            }
        }.resume()
    }
}

/// The team's figures, as every Graft reads them back: anonymous totals by
/// month, and the seat price the team page uses.
final class TeamData: ObservableObject {
    static let endpoint = URL(string: "https://tradeengage-graft.vercel.app/api/team")!

    struct Month: Codable, Equatable, Identifiable {
        var month: String
        var value: Double
        var tokens: Int
        var extra: Double
        var paid: Double
        var seats: Int
        var installs: Int
        var id: String { month }
    }

    struct Day: Codable, Equatable, Identifiable {
        var date: String
        var value: Double
        var tokens: Int
        var extra: Double? = nil
        var installs: Int
        var id: String { date }
    }

    struct Figures: Codable, Equatable {
        /// Dollars a month one seat costs, set on the server.
        var seatPrice: Double
        /// Distinct seats and Macs reporting this month.
        var seats: Int? = nil
        var installs: Int? = nil
        var months: [Month]
        /// Every day since the team's figures start, oldest first.
        var days: [Day]? = nil
        /// The first day any Mac recorded extra usage avoided, "yyyy-MM-dd".
        var extraSince: String? = nil
        var updated: String?
    }

    @Published private(set) var figures: Figures?
    @Published private(set) var loading = false
    @Published private(set) var failed = false

    /// What a seat costs before the team's figures arrive.
    static let defaultSeatPrice = 125.0
    var seatPrice: Double { figures?.seatPrice ?? Self.defaultSeatPrice }

    /// The screenshots' figures, which a fetch would replace.
    private let sample: Bool

    init(sample: Figures? = nil) {
        figures = sample
        self.sample = sample != nil
    }

    func load() {
        guard !loading, !sample else { return }
        loading = true
        TeamReport.session.dataTask(with: URLRequest(url: Self.endpoint, timeoutInterval: 20)) { [weak self] data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let figures = ok ? data.flatMap { try? JSONDecoder().decode(Figures.self, from: $0) } : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                self.failed = figures == nil
                if let figures { self.figures = figures }
            }
        }.resume()
    }
}
