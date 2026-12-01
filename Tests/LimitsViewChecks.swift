import AppKit

@main
struct LimitsViewChecks {
    private static let fixtureRetryFailureVariable = "CODEX_METER_VIEW_CHECKS_RETRY_FAILS"

    static func main() {
        if CommandLine.arguments.dropFirst().first == "app-server" {
            runAppServerFixture()
            return
        }

        _ = NSApplication.shared
        checkResetDetailRefresh(retryFails: false)
        checkResetDetailRefresh(retryFails: true)
        checkSummaryAndPicker()
        checkWorkspaceViews()
        checkSettings()
    }

    private static func checkSummaryAndPicker() {
        let now = Date()
        var displayDate = now
        let state = AppState(now: { displayDate })

        func fixture(credits: [String], account: String = "test-account") -> UsageSnapshot {
            try! CodexAppServerClient.parseUsage(["result": [
                "accountId": account,
                "rateLimits": [
                    "planType": "plus",
                    "primary": ["usedPercent": 18, "windowDurationMins": 300,
                                "resetsAt": now.addingTimeInterval(1_200).timeIntervalSince1970],
                    "secondary": ["usedPercent": 10, "windowDurationMins": 10_080,
                                  "resetsAt": now.addingTimeInterval(432_000).timeIntervalSince1970],
                    "credits": ["balance": "0", "hasCredits": false, "unlimited": false]
                ],
                "rateLimitResetCredits": [
                    "availableCount": credits.count,
                    "credits": credits.enumerated().map { index, id -> [String: Any] in
                        [
                            "id": id, "resetType": "codexRateLimits", "status": "available",
                            "grantedAt": now.addingTimeInterval(-86_400).timeIntervalSince1970,
                            "expiresAt": now.addingTimeInterval(10_000 + Double(index) * 86_400).timeIntervalSince1970,
                            "title": "Full reset (Weekly + 5 hr)"
                        ]
                    }
                ]
            ]])
        }

        state.snapshot = fixture(credits: ["soon", "middle", "last"])
        let controller = LimitsViewController(state: state)
        _ = controller.view
        let size = controller.preferredContentSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentViewController = controller
        window.contentView?.layoutSubtreeIfNeeded()

        let labels = labelTexts(controller.view)
        precondition(labels.contains("82% left") && labels.contains("90% left"))
        precondition(labels.contains("3 available") && labels.contains("0 credits"))
        precondition(labels.contains { $0.hasPrefix("Next expires ") })
        precondition(labels.contains("Updated just now"))
        let controls = visibleDescendants(controller.view).compactMap { $0 as? NSButton }
        let refresh = controls.first { $0.title == "Refresh" }!
        let review = controls.first { $0.title == "Review Resets…" }!
        let options = controls.compactMap { $0 as? NSPopUpButton }.first!
        precondition(options.itemTitles == ["More", "Settings…", "Quit Codex Meter"])
        precondition(controls.allSatisfy { $0.frame.height >= 26 })
        let scroll = visibleDescendants(controller.view).compactMap { $0 as? NSScrollView }.first!
        precondition(scroll.documentView!.isFlipped)
        precondition(scroll.documentView!.frame.height <= scroll.contentView.bounds.height + 1,
                     "Summary should fit without scrolling")
        precondition(size.height < 450)
        print("PASS: both limits, next reset, and utility controls fit the compact summary")

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            window.contentView?.layoutSubtreeIfNeeded()
            saveScreenshot(controller.view, name: "limits-\(appearance.rawValue)")
        }
        let smallState = AppState(now: { now })
        smallState.snapshot = state.snapshot
        let smallController = LimitsViewController(state: smallState)
        let smallView = smallController.view
        let host = NSView(frame: NSRect(x: 0, y: 0, width: size.width, height: 190))
        smallView.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(smallView)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: size.width),
            host.heightAnchor.constraint(equalToConstant: 190),
            smallView.topAnchor.constraint(equalTo: host.topAnchor),
            smallView.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            smallView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            smallView.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        host.layoutSubtreeIfNeeded()
        let smallScroll = visibleDescendants(smallView).compactMap { $0 as? NSScrollView }.first!
        precondition(smallScroll.documentView!.frame.height > smallScroll.contentView.bounds.height,
                     "Small panel must scroll: \(smallView.frame), \(smallScroll.frame), \(smallScroll.documentView!.frame)")
        let smallControls = visibleDescendants(smallView).compactMap { $0 as? NSButton }
        for control in smallControls where ["Refresh", "More"].contains(control.title) {
            precondition(smallView.bounds.contains(control.convert(control.bounds, to: smallView)))
        }

        _ = window.makeFirstResponder(review)
        displayDate = now.addingTimeInterval(1_300)
        controller.updateTimes()
        precondition(window.firstResponder === review)
        precondition(labelTexts(controller.view).contains("Reset due · Waiting for update"))
        displayDate = now
        state.isRefreshing = true
        state.onChange?()
        precondition(window.firstResponder === review && refresh.isEnabled)
        print("PASS: countdown ticks preserve control identity and show overdue resets")

        review.performClick(nil)
        precondition(controller.isShowingResetPicker)
        let table = visibleDescendants(controller.view).compactMap { $0 as? NSTableView }.first!
        let use = visibleDescendants(controller.view).compactMap { $0 as? NSButton }
            .first { $0.title == "Use Reset…" }!
        precondition(table.numberOfRows == 3 && !use.isEnabled)
        precondition(window.firstResponder === table)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        state.isRefreshing = false
        state.onChange?()
        precondition(use.isEnabled)

        state.snapshot = fixture(credits: ["middle", "last", "soon"])
        state.onChange?()
        precondition(table.selectedRow == 0 && use.isEnabled)
        precondition(window.firstResponder === table)

        let back = visibleDescendants(controller.view).compactMap { $0 as? NSButton }.first { $0.title == "Back" }!
        back.performClick(nil)
        precondition(window.firstResponder === review)
        review.performClick(nil)
        precondition(table.selectedRow == 0 && use.isEnabled)
        window.setContentSize(controller.preferredContentSize)
        window.contentView?.layoutSubtreeIfNeeded()
        saveScreenshot(controller.view, name: "resets-dark")

        state.snapshot = fixture(credits: ["soon", "last"])
        state.onChange?()
        precondition(table.selectedRow == -1 && !use.isEnabled)
        precondition(labelTexts(controller.view).contains("The selected reset is no longer available."))
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        state.snapshot = fixture(credits: ["soon", "last"], account: "other-account")
        state.onChange?()
        precondition(table.selectedRow == -1 && !use.isEnabled)
        print("PASS: picker keeps selection by ID and invalidates it on removal or account change")

        back.performClick(nil)
        state.resetFeedback = .failed("Reset failed")
        state.onChange?()
        precondition(!state.isSnapshotStale)
        state.refreshError = CodexMeterError.rpc("Refresh failed")
        state.onChange?()
        precondition(state.isSnapshotStale)
        precondition(labelTexts(controller.view).contains { $0.hasPrefix("Refresh failed · Showing data from ") })
        precondition(labelTexts(controller.view).contains("Reset failed"))
        state.refreshError = nil
        state.onChange?()
        precondition(!state.isSnapshotStale)
        precondition(labelTexts(controller.view).contains("Reset failed"))
        print("PASS: refresh and reset feedback stay independent")

        state.snapshot = nil
        state.refreshError = CodexMeterError.codexNotFound
        state.onChange?()
        let errorButtons = visibleDescendants(controller.view).compactMap { $0 as? NSButton }
        let openSettings = errorButtons.first { $0.title == "Open Settings…" && $0.isEnabled }!
        var settingsRequested = false
        controller.onRequestSettings = { settingsRequested = true }
        openSettings.performClick(nil)
        precondition(settingsRequested)
        precondition(options.isEnabled)
        print("PASS: Settings and the utility menu remain available without a snapshot")
    }

    private static func saveScreenshot(_ view: NSView, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"],
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let output = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        try! bitmap.representation(using: .png, properties: [:])!.write(to: output)
        print("Rendered: \(output.path)")
    }

    private static func checkResetDetailRefresh(retryFails: Bool) {
        let defaults = UserDefaults.standard
        let argumentDomain = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var fixtureDomain = argumentDomain
        fixtureDomain["codexPath"] = URL(fileURLWithPath: CommandLine.arguments[0]).path
        defaults.setVolatileDomain(fixtureDomain, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(argumentDomain, forName: UserDefaults.argumentDomain) }
        setenv(fixtureRetryFailureVariable, retryFails ? "1" : "0", 1)
        defer { unsetenv(fixtureRetryFailureVariable) }

        let state = AppState()
        state.snapshot = try! CodexAppServerClient.parseUsage(["result": [
            "rateLimits": ["planType": "plus"],
            "rateLimitResetCredits": ["availableCount": 3, "credits": NSNull()]
        ]])
        var confirmReset = false
        var confirmations = 0
        let controller = LimitsViewController(state: state) { alert in
            confirmations += 1
            precondition(alert.messageText == "Use one banked reset?")
            precondition(alert.informativeText.contains("This spends one banked reset"))
            precondition(alert.buttons[0].keyEquivalent.isEmpty && alert.window.defaultButtonCell == nil)
            precondition(alert.buttons[1].keyEquivalent == "\u{1B}")
            return confirmReset ? .alertFirstButtonReturn : .alertSecondButtonReturn
        }
        precondition(labelTexts(controller.view).contains("3 available"))
        precondition(!visibleDescendants(controller.view).contains { ($0 as? NSButton)?.title == "Review Resets…" })

        var observedDetailRetry = false
        let render = state.onChange
        state.onChange = { [weak state] in
            observedDetailRetry = observedDetailRetry || state?.pendingResetCount == 3
            render?()
        }
        state.refresh()
        let deadline = Date().addingTimeInterval(5)
        while state.isLoading && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        let review = visibleDescendants(controller.view).compactMap { $0 as? NSButton }
            .first { $0.title == "Review Resets…" && $0.isEnabled }
        let labels = labelTexts(controller.view)
        precondition(labels.contains("3 available"))
        precondition(observedDetailRetry && state.pendingResetCount == nil)
        precondition(state.refreshError == nil)
        if retryFails {
            precondition(review == nil)
            precondition(labels.contains("Reset details are unavailable."))
            print("PASS: failed detail retry preserves the reported reset count")
            return
        }
        precondition(review != nil, "Refresh must recover reset rows after a count-only reply")
        precondition(labels.contains { $0.hasPrefix("Next expires ") })
        precondition(!labels.contains("Reset details are unavailable."))
        controller.showResetPicker()
        let table = visibleDescendants(controller.view).compactMap { $0 as? NSTableView }.first!
        precondition(table.numberOfRows == 3)
        print("PASS: automatic refresh recovers reset expirations and picker rows")

        let use = visibleDescendants(controller.view).compactMap { $0 as? NSButton }
            .first { $0.title == "Use Reset…" }!
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        precondition(use.isEnabled)
        use.performClick(nil)
        precondition(confirmations == 1 && !state.isLoading && state.resetFeedback == nil)

        confirmReset = true
        use.performClick(nil)
        precondition(confirmations == 2 && state.isSubmittingReset && !use.isEnabled)
        use.performClick(nil)
        precondition(confirmations == 2)
        let resetDeadline = Date().addingTimeInterval(5)
        while state.isLoading && Date() < resetDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(!state.isLoading && state.refreshError == nil)
        precondition(state.resetFeedback == .applied)
        precondition(!state.canUseReset(creditID: "sample-1"))
        precondition(labelTexts(controller.view).contains("Reset applied."))
        print("PASS: cancellation sends no reset and confirmation starts one reset")
        print("PASS: reset feedback survives the follow-up refresh")
    }

    private static func runAppServerFixture() {
        let retryFails = ProcessInfo.processInfo.environment[fixtureRetryFailureVariable] == "1"
        var usageReads = 0
        while let line = readLine() {
            let request = try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            guard let id = request["id"] else { continue }
            var envelope: [String: Any] = ["id": id]
            switch request["method"] as? String {
            case "initialize":
                envelope["result"] = [String: Any]()
            case "account/rateLimits/read":
                usageReads += 1
                precondition(usageReads <= 2, "Refresh must retry at most once")
                if usageReads == 2 && retryFails {
                    envelope["error"] = ["code": -32603, "message": "Read failed"]
                    break
                }
                var resetSummary: [String: Any] = ["availableCount": 3, "credits": NSNull()]
                if usageReads == 2 {
                    resetSummary["credits"] = (1...3).map { index -> [String: Any] in
                        [
                            "id": "sample-\(index)", "resetType": "codexRateLimits", "status": "available",
                            "grantedAt": 1_800_000_000, "expiresAt": 1_900_000_000 + index
                        ]
                    }
                }
                envelope["result"] = [
                    "rateLimits": ["planType": "plus"],
                    "rateLimitResetCredits": resetSummary
                ]
            case "account/rateLimitResetCredit/consume":
                let params = request["params"] as? [String: String]
                precondition(params?["creditId"] == "sample-1")
                precondition(params?["idempotencyKey"].flatMap(UUID.init(uuidString:)) != nil)
                envelope["result"] = ["outcome": "reset"]
            default:
                preconditionFailure("Unexpected app-server request")
            }
            var response = try! JSONSerialization.data(withJSONObject: envelope)
            response.append(0x0A)
            FileHandle.standardOutput.write(response)
        }
    }

    private static func checkWorkspaceViews() {
        let state = AppState()
        let controller = LimitsViewController(state: state)
        state.snapshot = try! CodexAppServerClient.parseUsage(["result": ["rateLimits": [
            "planType": "self_serve_business_usage_based",
            "credits": ["balance": "1234.50", "hasCredits": true, "unlimited": false],
            "individualLimit": [
                "limit": "500", "used": "125.256789", "remainingPercent": 75,
                "resetsAt": 1_800_000_000
            ]
        ]]])
        state.onChange?()
        let businessLabels = labelTexts(controller.view)
        precondition(businessLabels.contains("Business plan"))
        precondition(businessLabels.contains("AI credits"))
        precondition(businessLabels.contains("1234.50 credits"))
        precondition(businessLabels.contains("Your spending limit"))
        precondition(businessLabels.contains("125.26 of 500 credits used"))
        precondition(!businessLabels.contains("125.256789 of 500 credits used"))
        precondition(businessLabels.contains("75% left"))
        precondition(businessLabels.contains { $0.hasPrefix("Resets in ") || $0.hasPrefix("Reset due ") })
        precondition(!businessLabels.contains("Banked resets"))
        precondition(!businessLabels.contains("No rate-limit windows were returned by this account."))
        let progress = visibleDescendants(controller.view).compactMap { $0 as? NSProgressIndicator }
        precondition(progress.contains { !$0.isIndeterminate && $0.doubleValue == 75 })
        print("PASS: Business AI credits and individual spending limit are separate from banked resets")

        let creditStates: [([String: Any], String)] = [
            (["hasCredits": true, "unlimited": true, "balance": "0"], "Unlimited"),
            (["hasCredits": true, "unlimited": false], "Available, balance unavailable"),
            (["hasCredits": false, "unlimited": false], "No credits available"),
            ([:], "Balance unavailable")
        ]
        for (credits, expectedText) in creditStates {
            state.snapshot = try! CodexAppServerClient.parseUsage(["result": ["rateLimits": [
                "planType": "enterprise_cbp_usage_based", "credits": credits
            ]]])
            state.onChange?()
            let labels = labelTexts(controller.view)
            precondition(labels.contains("Enterprise plan"))
            precondition(labels.contains(expectedText))
            precondition(!labels.contains("No AI credits available."), "Unlimited takes precedence over a zero balance")
            precondition(!labels.contains("Your spending limit"))
        }
        print("PASS: unlimited, available, depleted, and unknown credit states")

        state.snapshot = try! CodexAppServerClient.parseUsage(["result": ["rateLimits": [
            "planType": "enterprise", "spendControlReached": true,
            "rateLimitReachedType": "workspace_member_usage_limit_reached"
        ]]])
        state.onChange?()
        let missingLabels = labelTexts(controller.view)
        precondition(missingLabels.contains("Balance unavailable"))
        precondition(missingLabels.contains("Your spending limit has been reached. Contact your workspace owner."))
        precondition(!missingLabels.contains("0 credits"))
        print("PASS: unavailable balances and spending restrictions are explicit")

        state.snapshot = try! CodexAppServerClient.parseUsage(["result": [
            "rateLimits": [
                "planType": "business",
                "primary": ["usedPercent": 20, "windowDurationMins": 300]
            ],
            "rateLimitResetCredits": ["availableCount": 1, "credits": [[
                "id": "workspace-reset", "resetType": "codexRateLimits", "status": "available",
                "grantedAt": 1_700_000_000
            ]]]
        ]])
        state.onChange?()
        let mixedLabels = labelTexts(controller.view)
        precondition(mixedLabels.contains("5-hour"))
        precondition(mixedLabels.contains("80% left"))
        precondition(mixedLabels.contains("Banked resets"))
        precondition(visibleDescendants(controller.view).compactMap { $0 as? NSButton }.contains {
            $0.title == "Review Resets…" && $0.isEnabled
        })
        print("PASS: workspace accounts retain returned rate windows and usable banked resets")
    }

    private static func checkSettings() {
        let suite = "CodexMeterSettingsChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.fiveHourAlert = 90
        state.refreshIntervalMinutes = 5
        var saves = 0
        let settings = SettingsWindowController(state: state) { saves += 1 }
        let window = settings.window!
        let content = window.contentView!
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            saveScreenshot(content, name: "settings-\(appearance.rawValue)")
        }
        let controls = visibleDescendants(content).compactMap { $0 as? NSControl }
        let interval = controls.first { $0.accessibilityLabel() == "Refresh interval in minutes" } as! NSTextField
        let path = controls.first { $0.accessibilityLabel() == "Codex CLI path" } as! NSTextField
        let threshold = controls.first { $0.accessibilityLabel() == "5-hour alert" } as! NSPopUpButton
        let autoDetect = controls.compactMap { $0 as? NSButton }.first { $0.title == "Auto-detect Codex CLI" }!
        let save = controls.compactMap { $0 as? NSButton }.first { $0.title == "Save" }!
        precondition(content.bounds.contains(save.convert(save.bounds, to: content)))
        precondition(threshold.titleOfSelectedItem == "10% remaining")
        precondition(autoDetect.state == .on && !path.isEnabled)

        interval.stringValue = "61"
        save.performClick(nil)
        precondition(labelTexts(content).contains("Enter a refresh interval from 1 to 60 minutes."))
        precondition(saves == 0 && state.refreshIntervalMinutes == 5)

        interval.stringValue = "12"
        autoDetect.performClick(nil)
        precondition(autoDetect.state == .off && path.isEnabled)
        path.stringValue = "/bin"
        save.performClick(nil)
        precondition(labelTexts(content).contains("Enter the full path to an executable Codex CLI file."))
        precondition(saves == 0 && state.codexPath.isEmpty)

        path.stringValue = " /bin/zsh "
        threshold.selectItem(withTitle: "5% remaining")
        save.performClick(nil)
        precondition(saves == 1 && state.refreshIntervalMinutes == 12 && state.codexPath == "/bin/zsh")
        precondition(state.fiveHourAlert == 95)
        print("PASS: native Settings validates input and preserves alert preference values")
    }

    private static func labelTexts(_ view: NSView) -> [String] {
        visibleDescendants(view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private static func visibleDescendants(_ view: NSView) -> [NSView] {
        guard !view.isHidden else { return [] }
        return [view] + view.subviews.flatMap { visibleDescendants($0) }
    }
}
