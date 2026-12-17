import Charts
import SwiftUI

/// Claude Code's tokens on this Mac, read from its transcripts and put under
/// the account that answered each conversation.
final class TokenUsageCenter: ObservableObject {
    enum Period: String, CaseIterable, Identifiable {
        case today, week, month, all
        var id: Self { self }

        var title: String {
            switch self {
            case .today: return "Today"
            case .week: return "7 Days"
            case .month: return "30 Days"
            case .all: return "All Time"
            }
        }

        func start(now: Date = Date(), calendar: Calendar = .current) -> Date? {
            let today = calendar.startOfDay(for: now)
            switch self {
            case .today: return today
            case .week: return calendar.date(byAdding: .day, value: -6, to: today)
            case .month: return calendar.date(byAdding: .day, value: -29, to: today)
            case .all: return nil
            }
        }
    }

    /// Switching shows a report already made: every period's is made at
    /// once with each reading, so a change never waits on one.
    @Published var period: Period = .month {
        didSet { if period != oldValue { report = reports[period] ?? TokenReport() } }
    }
    @Published private(set) var report = TokenReport()
    private var reports: [Period: TokenReport] = [:]
    /// Extra usage avoided by day, and the seats the period paid for.
    @Published private(set) var savings = TokenSavings()
    @Published private(set) var seats = Seats(main: SeatWeek(account: .unknown), others: [])

    /// The main account and the secondary accounts.
    struct Seats: Equatable {
        var main: SeatWeek
        var others: [SeatWeek]
        var count: Int { 1 + others.count }
    }

    static func seats(pool: UsagePoolController, usage: UsageMonitor = Shared.usage) -> Seats {
        let mainKey = MainAccount.key
        let mainPlan = MainAccount.isCommandLineOnly ? nil : usage.entry(for: Graft.mainProfile)?.plan
        let main = SeatWeek(account: .account(pool.accountUuid(of: mainKey) ?? mainKey), plan: mainPlan)
        let others = pool.accounts.map { account -> SeatWeek in
            SeatWeek(account: .account(pool.accountUuid(of: account.id) ?? account.id),
                     plan: pool.entry(forAccount: account.id)?.plan)
        }
        return Seats(main: main, others: others)
    }
    @Published private(set) var reading = false
    @Published private(set) var readAt: Date?

    private let ledger: TokenLedger?
    /// User-initiated, not utility: macOS holds back a utility thread's disk
    /// reads while other work keeps the disk busy, and walking the
    /// transcripts' folders then took 290 s instead of 1 s.
    private let queue = DispatchQueue(label: "graft.token-usage", qos: .userInitiated)

    static var cacheFile: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "graft.claude-graft/token-usage.json")
    }

    init() {
        ledger = TokenLedger(projects: Graft.claudeProjects, cacheFile: Self.cacheFile)
    }

    /// The screenshots', which read no transcripts.
    init(sample: TokenReport, savings: TokenSavings = TokenSavings(), seats: Seats? = nil) {
        ledger = nil
        report = sample
        self.savings = savings
        if let seats { self.seats = seats }
        readAt = Date()
    }

    /// When the page is shown or refreshed, never on a timer: the first
    /// reading goes through every transcript there is.
    typealias Done = (_ reports: [Period: TokenReport], _ savings: TokenSavings, _ seats: Seats) -> Void
    /// Callers that asked while a reading was under way, told when it ends:
    /// the daily report was skipped whenever the Analytics page was reading.
    private var waiting: [Done] = []

    /// `done` gets every period's report, from this reading or from the one
    /// already under way.
    func refresh(pool: UsagePoolController, then done: Done? = nil) {
        guard let ledger else { return }
        guard !reading else {
            if let done { waiting.append(done) }
            return
        }
        let seats = Self.seats(pool: pool)
        reading = true
        var heard = pool.sharing.holders?.mapValues(\.to) ?? [:]
        for session in pool.status?.sessions ?? [] {
            if let served = session.servedBy { heard[session.id] = served }
        }
        var accounts: [String: String] = [:]
        for key in pool.claudes + pool.accounts.map(\.id) {
            if let uuid = pool.accountUuid(of: key) { accounts[key] = uuid }
        }
        queue.async { [weak self] in
            guard let self else { return }
            ledger.refresh(holders: heard)
            let answers = ledger.answers()
            if let file = Self.recordsFile { Graft.loadRecordCache(from: file) }
            let attribution = TokenAttribution(holders: ledger.holders.mapValues { accounts[$0] ?? $0 },
                                               records: TokenAttribution.readRecords(),
                                               login: Graft.commandLineLogin()?.account)
            if let file = Self.recordsFile { Graft.saveRecordCache(to: file) }
            let now = Date()
            let made = TokenReport.make(answers, periods: Period.allCases.map { $0.start(now: now) },
                                        attribution: attribution)
            let reports = Dictionary(uniqueKeysWithValues: zip(Period.allCases, made))
            let savings = TokenSavings.make(answers, attribution: attribution, recorded: FallbackLedger.read())
            DispatchQueue.main.async {
                self.reports = reports
                self.report = reports[self.period] ?? TokenReport()
                self.savings = savings
                self.seats = seats
                self.reading = false
                self.readAt = now
                done?(reports, savings, seats)
                let waiting = self.waiting
                self.waiting = []
                for next in waiting { next(reports, savings, seats) }
            }
            ledger.saveIfDue()
        }
    }

    /// The sessions each Claude's records speak for. The records are mostly
    /// connector settings, 1.3 GB of them on a busy Mac and 8 s to parse, so
    /// what they said is kept between launches against each file's date and size.
    static var recordsFile: URL? {
        cacheFile?.deletingLastPathComponent().appending(path: "session-records.json")
    }
}

struct TokenUsageView: View {
    @ObservedObject var center: TokenUsageCenter
    @ObservedObject private var pool = Shared.usagePool
    @State private var breakdown = Breakdown.accounts

    enum Breakdown: String, CaseIterable, Identifiable {
        case accounts, models
        var id: Self { self }
        var title: String {
            switch self {
            case .accounts: return "By account"
            case .models: return "By model"
            }
        }
    }

    static var explanation: String {
        L10n.format("""
            Personal counts the transcripts Claude Code keeps on this Mac: the \
            Code tab of every Claude, and Claude Code in a terminal. The Chat tab \
            writes none, so it is not counted. Team adds up what every Graft at \
            TradeEngage reports.

            Usage at API prices is what the same tokens would cost at \
            Anthropic's API prices of %@.

            Paid for seats is what the Claude accounts cost over the period: \
            the seats times %@ a month, for the period's share of a month.

            Extra usage avoided is the API price of every answer Graft relays \
            while the connected accounts together have used more than one \
            account holds: their 5-hour windows added up, their weeks added \
            up, or for Fable their Fable weeks added up, past 100%. One account \
            alone would have paid for these answers as extra usage. Graft \
            records them as they happen, so the figure starts on the day this \
            Mac began recording, and on the Team tab on the first day any Mac did.

            Net savings is extra usage avoided less what the seats cost over \
            the same days.

            Once an hour Graft sends TradeEngage its totals, anonymously: a \
            random id for this Mac, daily figures, and each account's plan \
            under a one-way hash. Never names, addresses, prompts, files, \
            projects or logins.
            """, TokenPricing.asOf.formatted(.dateTime.month(.wide).year()), Self.dollars(Shared.teamData.seatPrice))
    }

    enum Scope: String, CaseIterable, Identifiable {
        case personal, team
        var id: Self { self }
        var title: String { self == .personal ? "Personal" : "Team" }
    }

    @ObservedObject private var team: TeamData
    @State private var scope: Scope

    init(center: TokenUsageCenter, team: TeamData = Shared.teamData, scope: Scope = .team) {
        self.center = center
        self.team = team
        _scope = State(initialValue: scope)
    }

    var body: some View {
        VStack(spacing: 0) {
            if scope == .team {
                teamContent
            } else if center.readAt == nil {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Reading Claude Code's transcripts…")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .identified("analytics.reading")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
        }
        .pageHeader(L10n.text("Analytics"), icon: "chart.bar", info: Self.explanation, id: "analytics") {
            controls
        }
        .onAppear {
            center.refresh(pool: pool)
            team.load()
        }
    }

    // MARK: - The controls

    private var controls: some View {
        Picker(L10n.text("Scope"), selection: $scope) {
            ForEach(Scope.allCases) { Text(L10n.text($0.title)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .identified("analytics.scope")
    }

    /// The period and the refresh, on a row of their own above the figures:
    /// in the toolbar they read as one more segment of the tabs.
    private var periodBar: some View {
        HStack(spacing: 10) {
            Picker(L10n.text("Period"), selection: $center.period) {
                ForEach(TokenUsageCenter.Period.allCases) { Text(L10n.text($0.title)).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .identified("analytics.period")
            Spacer()
            Button {
                if scope == .personal { center.refresh(pool: pool) } else { team.load() }
            } label: {
                if scope == .personal ? center.reading : team.loading {
                    ProgressView().controlSize(.small)
                } else {
                    Label(L10n.text("Refresh"), systemImage: "arrow.clockwise")
                }
            }
            .disabled(scope == .personal ? center.reading : team.loading)
            .help(scope == .personal ? "Read what Claude Code has written since" : "Fetch the team's latest figures")
            .identified("analytics.refresh")
        }
    }

    /// "12 seats × $125 a month, 7 days": how Paid for seats was worked out.
    private func seatNote(seats: Int, price: Double, days: Double) -> String {
        L10n.format("%lld seats × %@ a month, %lld days", seats, Self.dollars(price), Int(days.rounded()))
    }

    // MARK: - Personal

    /// Days the period covers, for what the seats cost over it.
    private var periodDays: Double {
        switch center.period {
        case .today: return 1
        case .week: return 7
        case .month: return 30
        case .all:
            guard let first = center.report.days.first?.day else { return 0 }
            return max(1, Date().timeIntervalSince(first) / 86_400)
        }
    }

    private var content: some View {
        let total = center.report.total
        let paid = Double(center.seats.count) * team.seatPrice * periodDays / 30.44
        let start = center.period.start()
        let extra = center.savings.extra(since: start)
        let since = center.savings.since.flatMap { center.savings.beginsLater(than: start) ? $0 : nil }
        // The seats over the days extra usage avoided covers, not the whole period.
        let recorded = since.map { min(periodDays, max(1, Date().timeIntervalSince(Calendar.current.startOfDay(for: $0)) / 86_400)) }
        let net = extra.map { $0 - paid * (recorded ?? periodDays) / periodDays }
        return VStack(alignment: .leading, spacing: 14) {
            periodBar
            FigureTiles(value: total.cost, paid: paid,
                        paidNote: seatNote(seats: center.seats.count, price: team.seatPrice, days: periodDays),
                        extra: extra, extraSince: since, net: net, id: "analytics")
            Text(summary(total))
                .font(.callout)
                .foregroundStyle(.secondary)
                .identified("analytics.summary")
            if total.answers == 0 {
                Text("No Claude Code use in this period.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .identified("analytics.empty")
            } else {
                HStack(alignment: .top, spacing: 16) {
                    chartBlock("Tokens by day") { dayChart(.tokens) }
                    chartBlock("API equivalent by day") { dayChart(.cost) }
                }
                .frame(height: 170)
                legendRow
                HStack {
                    Picker(L10n.text("Show"), selection: $breakdown) {
                        ForEach(Breakdown.allCases) { Text(L10n.text($0.title)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .identified("analytics.breakdown")
                    Spacer()
                }
                switch breakdown {
                case .accounts: accountRows(total: total.cost)
                case .models: modelRows(total: total.cost)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Team

    /// The team's days inside the chosen period.
    private func teamDays(_ figures: TeamData.Figures) -> [TeamData.Day] {
        let days = figures.days ?? []
        guard let start = center.period.start() else { return days }
        let first = TeamReport.dayString(start)
        return days.filter { $0.date >= first }
    }

    private var teamContent: some View {
        Group {
            if let figures = team.figures {
                let days = teamDays(figures)
                let value = days.reduce(0) { $0 + $1.value }
                let extraSince = figures.extraSince.flatMap(Self.dayDate)
                let extra = extraSince.map { _ in days.reduce(0) { $0 + ($1.extra ?? 0) } }
                let lateStart = extraSince.flatMap { since in
                    center.period.start().map { $0 < since } ?? true ? since : nil
                }
                let tokens = days.reduce(0) { $0 + $1.tokens }
                let seats = figures.seats ?? figures.months.first?.seats ?? 0
                // Only the days the figures cover: they start on 1 December, so 30
                // days of seats against 13 days of use would overstate it.
                let covered = Double(max(1, days.count))
                let paid = Double(seats) * figures.seatPrice * covered / 30.44
                // The seats over the days extra usage avoided covers.
                let recorded = figures.extraSince.map { first in Double(max(1, days.filter { $0.date >= first }.count)) }
                let net = extra.map { $0 - paid * (recorded ?? covered) / covered }
                VStack(alignment: .leading, spacing: 14) {
                    periodBar
                    FigureTiles(value: value, paid: paid,
                                paidNote: seatNote(seats: seats, price: figures.seatPrice, days: covered),
                                extra: extra, extraSince: lateStart, net: net, team: true, id: "analytics.team")
                    Text(L10n.format("%lld Macs reporting · %lld seats · %@ tokens",
                                     figures.installs ?? figures.months.first?.installs ?? 0, seats, Self.tokens(tokens)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if days.contains(where: { $0.tokens > 0 }) {
                        HStack(alignment: .top, spacing: 16) {
                            chartBlock("Tokens by day") { teamDayChart(days, .tokens) }
                            chartBlock("API equivalent by day") { teamDayChart(days, .cost) }
                        }
                        .frame(height: 150)
                        .padding(.top, 4)
                    }
                    Text("By month").font(.title3.weight(.semibold)).padding(.top, 4)
                    monthRows(figures.months, extraSince: figures.extraSince)
                    Text("""
                         Every Graft at TradeEngage reports once an hour, anonymously, from December 1, 2026. \
                         \(extraSince.map { L10n.format("Extra usage avoided is counted from %@. ", Self.longDay($0)) } ?? "")\
                         A seat costs \(Self.dollars(figures.seatPrice)) a month here.
                         """)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if team.loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(team.failed ? "The team's figures could not be fetched." : "No team figures yet.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .identified("analytics.team.empty")
            }
        }
    }

    private func teamDayChart(_ days: [TeamData.Day], _ measure: Measure) -> some View {
        Chart(days) { day in
            BarMark(x: .value(L10n.text("Day"), Self.dayDate(day.date) ?? Date(), unit: .day),
                    y: .value(L10n.text(measure.axis), measure == .tokens ? Double(day.tokens) : day.value))
                .foregroundStyle(Color.accentColor)
        }
        .chartYAxis { measure.axisMarks }
        .accessibilityLabel(L10n.text(measure == .tokens ? "Team tokens by day" : "Team API equivalent by day"))
        .identified(measure == .tokens ? "analytics.team.days.tokens" : "analytics.team.days.cost")
    }

    // MARK: - Charts

    /// What a day chart counts: the two pages each show both, side by side.
    enum Measure {
        case tokens, cost

        var axis: String { self == .tokens ? "Tokens" : "API equivalent" }

        func value(_ totals: TokenTotals) -> Double {
            self == .tokens ? Double(totals.counts.total) : totals.cost
        }

        @AxisContentBuilder var axisMarks: some AxisContent {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(self == .tokens ? TokenUsageView.tokens(Int(number)) : TokenUsageView.dollars(number))
                    }
                }
            }
        }
    }

    private func chartBlock<C: View>(_ title: String, @ViewBuilder chart: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text(title)).font(.headline)
            chart()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// "Since Dec 16", under a figure whose period began before it was recorded.
    static func sinceNote(_ date: Date) -> String {
        L10n.format("Since %@", date.formatted(.dateTime.month(.abbreviated).day()))
    }

    static func longDay(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).day().year())
    }

    static func dayDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }

    /// A month before extra usage avoided was recorded shows none, not $0.
    private func monthRows(_ months: [TeamData.Month], extraSince: String?) -> some View {
        List {
            HStack {
                Text("Month").frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    Text("Usage"); Text("Paid"); Text("Extra avoided")
                }
                .frame(width: 110, alignment: .trailing)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            ForEach(months) { month in
                HStack {
                    Text(Self.monthTitle(month.month, soFar: false)).frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        Text(Self.dollars(month.value))
                        Text(Self.dollars(month.paid))
                        Text(extraSince.map { month.month >= $0.prefix(7) } ?? false
                             ? Self.dollars(month.extra) : "–").fontWeight(.semibold)
                    }
                    .monospacedDigit()
                    .frame(width: 110, alignment: .trailing)
                }
                .identified("analytics.team.month.\(month.month)")
            }
        }
        .listStyle(.inset)
    }

    /// "December 2026", or "December 2026 so far".
    static func monthTitle(_ month: String, soFar: Bool) -> String {
        var parts = DateComponents()
        let pieces = month.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 2 else { return month }
        parts.year = pieces[0]
        parts.month = pieces[1]
        parts.day = 15
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return month }
        let name = date.formatted(.dateTime.month(.wide).year())
        return soFar ? L10n.format("%@ so far", name) : name
    }

    private func summary(_ total: TokenTotals) -> String {
        var parts = [L10n.format("Tokens: %@", Self.tokens(total.counts.total)),
                     L10n.format("Sessions: %lld", center.report.sessions)]
        if let share = total.cacheShare {
            parts.append(L10n.format("From the cache: %@", share.formatted(.percent.precision(.fractionLength(0)))))
        }
        if total.unpriced > 0 {
            parts.append(L10n.format("Not priced: %@", Self.tokens(total.unpriced)))
        }
        return parts.joined(separator: " · ")
    }

    private func accountRows(total: Double) -> some View {
        List {
            ForEach(Array(center.report.accounts.enumerated()), id: \.offset) { place, row in
                Row(name: name(of: row.account), detail: detail(of: row.account),
                    colour: colour(of: row.account), totals: row.totals,
                    share: total > 0 ? row.totals.cost / total : 0)
                    .identified("analytics.account.\(place)")
            }
        }
        .listStyle(.inset)
    }

    private func modelRows(total: Double) -> some View {
        List {
            ForEach(Array(center.report.models.enumerated()), id: \.offset) { place, row in
                Row(name: row.model, detail: nil, colour: nil, totals: row.totals,
                    share: total > 0 ? row.totals.cost / total : 0)
                    .identified("analytics.model.\(place)")
            }
        }
        .listStyle(.inset)
    }

    private func dayChart(_ measure: Measure) -> some View {
        Chart(Array(center.report.days.enumerated()), id: \.offset) { _, day in
            BarMark(x: .value(L10n.text("Day"), day.day, unit: .day),
                    y: .value(L10n.text(measure.axis), measure.value(day.totals)))
                .foregroundStyle(by: .value(L10n.text("Account"), name(of: day.account)))
        }
        .chartForegroundStyleScale(domain: legend.map { $0.name }, range: legend.map { $0.colour })
        .chartYAxis { measure.axisMarks }
        .chartLegend(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(L10n.text(measure == .tokens ? "Tokens by day" : "API equivalent by day"))
        .identified(measure == .tokens ? "analytics.days.tokens" : "analytics.days.cost")
    }

    /// One legend for both charts: they colour the same accounts the same way.
    private var legendRow: some View {
        HStack(spacing: 14) {
            ForEach(legend, id: \.name) { entry in
                HStack(spacing: 5) {
                    Circle().fill(entry.colour).frame(width: 8, height: 8)
                    Text(entry.name).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .identified("analytics.legend")
    }

    /// One entry a name: two keys that turned out to be one account would
    /// otherwise give the scale the same name twice.
    private var legend: [(name: String, colour: Color)] {
        var named: Set<String> = []
        return center.report.accounts.compactMap { row -> (name: String, colour: Color)? in
            let label = self.name(of: row.account)
            return named.insert(label).inserted ? (label, colour(of: row.account) ?? .secondary) : nil
        }
    }

    // MARK: - Naming accounts

    /// Claudes on one account are one allowance, so they share a row.
    private func claudes(on account: String) -> [String] {
        pool.claudes.filter { $0 == account || pool.accountUuid(of: $0) == account }
    }

    private func signedIn(as account: String) -> PoolAccount? {
        pool.accounts.first { $0.id == account || pool.accountUuid(of: $0.id) == account }
    }

    func name(of account: TokenAccount) -> String {
        switch account {
        case .otherProvider: return L10n.text("Other providers")
        case .unknown: return L10n.text("Not matched to an account")
        case .account(let id):
            let names = claudes(on: id).map(pool.name(of:))
            if !names.isEmpty { return names.joined(separator: ", ") }
            if let account = signedIn(as: id) { return pool.name(of: account.id) }
            return L10n.format("Account %@", String(id.prefix(8)))
        }
    }

    private func detail(of account: TokenAccount) -> String? {
        guard case .account(let id) = account else { return nil }
        let key = claudes(on: id).first ?? signedIn(as: id)?.id
        // An account signed in here is already named by its address.
        return key.flatMap(pool.address(of:)).flatMap { $0 == name(of: account) ? nil : $0 }
    }

    private func colour(of account: TokenAccount) -> Color? {
        guard case .account(let id) = account else { return nil }
        guard let key = claudes(on: id).first ?? signedIn(as: id)?.id else { return nil }
        return Color(nsColor: pool.preset(of: key).accentColor)
    }

    // MARK: - Numbers

    static func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }

    /// Whole dollars: cents say nothing at these sizes.
    static func dollars(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }

}

/// The figures both tabs lead with.
private struct FigureTiles: View {
    let value: Double
    let paid: Double
    let paidNote: String
    let extra: Double?
    /// When extra usage avoided began to be recorded, if the period began
    /// earlier: the tile then says "Since Dec 16", in orange, and why.
    var extraSince: Date? = nil
    /// Extra usage avoided less the seats over the days it covers.
    let net: Double?
    var team = false
    let id: String

    private var netHelp: String? {
        extraSince.map {
            L10n.format("Net savings compares extra usage avoided with the seats over the same days, since %@.",
                        TokenUsageView.longDay($0))
        }
    }

    private var sinceHelp: String? {
        extraSince.map {
            L10n.format(team
                        ? "Extra usage avoided has only been tracked since %@, when the first Mac on Graft began recording it. Answers from earlier in this period are not counted."
                        : "Extra usage avoided has only been tracked since %@, when Graft on this Mac began recording it. Answers from earlier in this period are not counted.",
                        TokenUsageView.longDay($0))
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Tile(title: "Usage at API prices", value: TokenUsageView.dollars(value), id: "\(id).cost")
            Tile(title: "Paid for seats", value: TokenUsageView.dollars(paid), id: "\(id).paid", note: paidNote)
            Tile(title: "Extra usage avoided", value: extra.map(TokenUsageView.dollars) ?? "–", id: "\(id).extra",
                 note: extraSince.map(TokenUsageView.sinceNote), warning: sinceHelp,
                 help: extra == nil
                    ? L10n.text("Counted once Graft's relay has started since this update. If the menu says Lending paused, open the keychain.")
                    : nil)
            Tile(title: "Net savings", value: net.map(TokenUsageView.dollars) ?? "–", id: "\(id).net",
                 strong: true, note: extraSince.map(TokenUsageView.sinceNote) ?? L10n.text("Avoided less seats"),
                 warning: netHelp)
        }
    }
}

private struct Tile: View {
    let title: String
    let value: String
    let id: String
    var strong = false
    var note: String? = nil
    /// Behind the note, which turns orange and opens it on hover or click:
    /// the figure leaves out part of the period.
    var warning: String? = nil
    /// A tooltip on the figure.
    var help: String? = nil

    var body: some View {
        // Title and figure are one element to VoiceOver. The note stays
        // outside it: an element that ignores its children drops their
        // tooltips, and the "Since" note's never showed.
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text(title))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(value)
                    .font(.title.weight(strong ? .semibold : .regular))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .spoken(L10n.text(title), value: value)
            .help(help ?? "")
            if let note, let warning {
                InfoButton(warning, about: title, id: "\(id).since", label: note, colour: .orange)
                    .font(.callout)
            } else if let note {
                Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        .identified(id)
    }
}

private struct Row: View {
    let name: String
    let detail: String?
    let colour: Color?
    let totals: TokenTotals
    /// Of the period's API equivalent.
    var share: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
            Circle()
                .fill(colour ?? Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            Text(breakdown)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Text(TokenUsageView.dollars(totals.cost))
                .monospacedDigit()
                .frame(minWidth: 70, alignment: .trailing)
            Text(share.formatted(.percent.precision(.fractionLength(0))))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, alignment: .trailing)
        }
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule().fill(colour ?? Color.accentColor)
                    .frame(width: max(2, geometry.size.width * min(max(share, 0), 1)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .spoken(name, value: L10n.format("%@ tokens, %@ at API prices",
                                         TokenUsageView.tokens(totals.counts.total),
                                         TokenUsageView.dollars(totals.cost)))
    }

    private var breakdown: String {
        L10n.format("%@ in · %@ out · %@ cache", TokenUsageView.tokens(totals.counts.input),
                    TokenUsageView.tokens(totals.counts.output),
                    TokenUsageView.tokens(totals.counts.cacheWrite + totals.counts.cacheRead))
    }
}
