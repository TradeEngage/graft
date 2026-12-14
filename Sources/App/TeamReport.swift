import CryptoKit
import Foundation

/// Once a day, a few totals from the Analytics page go to TradeEngage's team
/// figures (`site/api/report.js`), which every Graft shows on its Team tab.
/// What goes is only what `Payload` holds, and it names nobody: a random id
/// made on this Mac, Graft's version, the last seven days' API equivalent and
/// tokens, the last six weeks' API equivalent and extra usage avoided, what
/// one seat covers, and each account's plan under a one-way hash of its id.
/// Never an address, a name, a prompt, a file, a project, a session or a login.
final class TeamReport {
    static let endpoint = URL(string: "https://tradeengage-graft.vercel.app/api/report")!
    /// Never the shared session: nothing of Graft's goes through its cache.
    static let session = URLSession(configuration: .ephemeral)

    struct Day: Codable, Equatable {
        var date: String
        var cost: Double
        var tokens: Int
    }

    struct Week: Codable, Equatable {
        /// The day the main account's week ends.
        var end: String
        var value: Double
        var extra: Double?
    }

    struct Seat: Codable, Equatable {
        /// A one-way hash of the account's id, so the team counts an account
        /// lent to two people once.
        var id: String
        var role: String
        var plan: String?
    }

    struct Payload: Codable, Equatable {
        var v = 2
        /// Random, made on this Mac: two Macs of one person are two installs.
        var install: String
        var graft: String
        var days: [Day]
        var weeks: [Week]
        var seats: [Seat]
        var capacity: Double?
    }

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
        let today = Self.dayString(Date())
        guard !sending, defaults.string(forKey: "teamReport.sent") != today else { return }
        sending = true
        Shared.tokenUsage.refresh(pool: Shared.usagePool) { [weak self] reports, savings, seats in
            guard let self else { return }
            let payload = Self.payload(week: reports[.week] ?? TokenReport(), savings: savings, seats: seats,
                                       install: self.install, graft: Installer.graftVersion)
            self.post(payload, day: today)
        }
        // A reading already under way never calls back; the next hour tries again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in self?.sending = false }
    }

    static func payload(week: TokenReport, savings: TokenSavings, seats: TokenUsageCenter.Seats,
                        install: String, graft: String) -> Payload {
        var days: [String: Day] = [:]
        for row in week.days {
            let date = dayString(row.day)
            var day = days[date] ?? Day(date: date, cost: 0, tokens: 0)
            day.cost += row.totals.cost
            day.tokens += row.totals.counts.total
            days[date] = day
        }
        let round = { (value: Double) in (value * 100).rounded() / 100 }
        let weeks = savings.windows.prefix(6).map {
            Week(end: dayString($0.end), value: round($0.value), extra: $0.extra.map(round))
        }
        let seatList = [Seat(id: seatID(seats.main.account), role: "main", plan: seats.main.plan)]
            + seats.others.map { Seat(id: seatID($0.account), role: "secondary", plan: $0.plan) }
        return Payload(install: install, graft: graft,
                       days: days.values.map { Day(date: $0.date, cost: round($0.cost), tokens: $0.tokens) }
                           .sorted { $0.date < $1.date },
                       weeks: Array(weeks), seats: seatList, capacity: savings.capacity.map(round))
    }

    private func post(_ payload: Payload, day: String) {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(payload)
        Self.session.dataTask(with: request) { [weak self] _, response, _ in
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            DispatchQueue.main.async {
                self?.sending = false
                if ok {
                    self?.defaults.set(day, forKey: "teamReport.sent")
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
        var installs: Int
        var id: String { date }
    }

    struct Figures: Codable, Equatable {
        /// Dollars a month one seat costs, set on the server.
        var seatPrice: Double
        var months: [Month]
        /// The last 30 days, oldest first.
        var days: [Day]? = nil
        var updated: String?
    }

    @Published private(set) var figures: Figures?
    @Published private(set) var loading = false
    @Published private(set) var failed = false

    /// What a seat costs before the team's figures arrive.
    static let defaultSeatPrice = 125.0
    var seatPrice: Double { figures?.seatPrice ?? Self.defaultSeatPrice }

    init(sample: Figures? = nil) {
        figures = sample
    }

    func load() {
        guard !loading else { return }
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
