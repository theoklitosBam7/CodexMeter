import Foundation

final class AppState {
    static let alertThresholds = [80, 90, 95]

    enum ResetFeedback: Equatable {
        case applied
        case failed(String)
        case unknown

        var message: String {
            switch self {
            case .applied: return "Reset applied."
            case .failed(let reason): return reason
            case .unknown: return "Could not confirm the reset. Check your usage before trying again."
            }
        }
    }

    private let defaults: UserDefaults
    let now: () -> Date
    private var configurationRevision = 0
    private var appliedResetIDs: Set<String> = []

    var snapshot: UsageSnapshot?
    var isRefreshing = false
    private(set) var isSubmittingReset = false
    private(set) var pendingResetCount: Int?
    var refreshError: Error?
    var resetFeedback: ResetFeedback?

    var onChange: (() -> Void)?
    var onUsageFetched: ((UsageSnapshot) -> Void)?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    var isLoading: Bool { isRefreshing || isSubmittingReset }

    var fiveHourAlert: Int {
        get { alertThreshold(forKey: "fiveHourAlert") }
        set { defaults.set(newValue, forKey: "fiveHourAlert") }
    }

    var weeklyAlert: Int {
        get { alertThreshold(forKey: "weeklyAlert") }
        set { defaults.set(newValue, forKey: "weeklyAlert") }
    }

    private func alertThreshold(forKey key: String) -> Int {
        let value = defaults.integer(forKey: key)
        return Self.alertThresholds.contains(value) ? value : 0
    }

    var refreshIntervalMinutes: Int {
        get {
            let value = defaults.integer(forKey: "refreshIntervalMinutes")
            return value > 0 ? min(value, 60) : 1
        }
        set { defaults.set(max(1, min(newValue, 60)), forKey: "refreshIntervalMinutes") }
    }

    var isSnapshotStale: Bool {
        guard let snapshot else { return false }
        return refreshError != nil || now().timeIntervalSince(snapshot.fetchedAt) > Double(refreshIntervalMinutes * 120)
    }

    var menuWindow: String {
        get { defaults.string(forKey: "menuWindow") == "Weekly" ? "Weekly" : "5-hour" }
        set { defaults.set(newValue, forKey: "menuWindow") }
    }

    var codexPath: String {
        get { defaults.string(forKey: "codexPath") ?? "" }
        set {
            guard newValue != codexPath else { return }
            defaults.set(newValue, forKey: "codexPath")
            configurationRevision += 1
            snapshot = nil
            pendingResetCount = nil
            refreshError = nil
            resetFeedback = nil
            appliedResetIDs.removeAll()
            onChange?()
        }
    }

    func refresh() {
        guard !isLoading else { return }
        isRefreshing = true
        onChange?()

        let customPath = codexPath
        let revision = configurationRevision
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result: Result<UsageSnapshot, Error>
            do {
                guard let path = CodexLocator.locate(customPath: customPath) else {
                    throw CodexMeterError.codexNotFound
                }
                result = .success(try CodexAppServerClient(codexPath: path).fetchUsage { count in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.configurationRevision == revision else { return }
                        self.pendingResetCount = count
                        self.onChange?()
                    }
                })
            } catch {
                result = .failure(error)
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshing = false
                self.pendingResetCount = nil
                guard self.configurationRevision == revision else {
                    self.refresh()
                    return
                }
                switch result {
                case .success(let value):
                    if let previous = self.snapshot, previous.accountID != value.accountID {
                        self.resetFeedback = nil
                        self.appliedResetIDs.removeAll()
                    }
                    self.snapshot = value
                    self.refreshError = nil
                    self.onUsageFetched?(value)
                case .failure(let error):
                    self.refreshError = error
                }
                self.onChange?()
            }
        }
    }

    func usableResetCredits(at date: Date) -> [ResetCredit] {
        (snapshot?.resetCredits ?? []).filter { $0.isAvailable(at: date) && !appliedResetIDs.contains($0.id) }
    }

    func canUseReset(creditID: String) -> Bool {
        !isLoading && !isSnapshotStale && usableResetCredits(at: now()).contains { $0.id == creditID }
    }

    @discardableResult
    func useReset(creditID: String) -> Bool {
        guard canUseReset(creditID: creditID) else { return false }
        resetFeedback = nil
        isSubmittingReset = true
        onChange?()

        let customPath = codexPath
        let revision = configurationRevision
        let idempotencyKey = UUID().uuidString

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: Result<Void, Error>
            do {
                guard let path = CodexLocator.locate(customPath: customPath) else {
                    throw CodexMeterError.codexNotFound
                }
                try CodexAppServerClient(codexPath: path).consumeReset(
                    creditID: creditID,
                    idempotencyKey: idempotencyKey
                )
                result = .success(())
            } catch {
                result = .failure(error)
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isSubmittingReset = false
                if self.configurationRevision == revision {
                    switch result {
                    case .success:
                        self.appliedResetIDs.insert(creditID)
                        self.resetFeedback = .applied
                    case .failure(let error):
                        switch error as? CodexMeterError {
                        case .codexNotFound, .resetOutcome("nothingToReset"), .resetOutcome("noCredit"):
                            self.resetFeedback = .failed(error.localizedDescription)
                        default:
                            self.resetFeedback = .unknown
                        }
                    }
                }
                self.refresh()
            }
        }
        return true
    }
}
