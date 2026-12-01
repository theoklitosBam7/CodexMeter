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
        let now = Date()
        let state = AppState()
        state.snapshot = UsageSnapshot(
            accountID: nil,
            ordinaryUsageAllowed: true,
            planType: "plus",
            windows: [
                LimitWindow(kind: .fiveHour, usedPercent: 34, durationMinutes: 300,
                            resetsAt: now.addingTimeInterval(10_000)),
                LimitWindow(kind: .weekly, usedPercent: 16, durationMinutes: 10_080,
                            resetsAt: now.addingTimeInterval(470_000))
            ],
            availableResetCount: 3,
            resetCredits: (0..<3).map { index in
                ResetCredit(id: "sample-\(index)", resetType: "full", status: "available",
                            grantedAt: now, expiresAt: now.addingTimeInterval(Double(index + 2) * 604_800),
                            title: "Full reset (Weekly + 5 hr)", detail: nil)
            },
            credits: UsageCredits(balance: "0", hasCredits: false, unlimited: false),
            individualLimit: nil,
            spendControlReached: nil,
            rateLimitReachedType: nil,
            fetchedAt: now
        )
        let controller = LimitsViewController(state: state)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentViewController = controller
        window.contentView?.layoutSubtreeIfNeeded()

        let buttons = descendants(controller.view).compactMap { $0 as? NSButton }
        precondition(buttons.filter { $0.title == "Use reset" }.count == 3)
        precondition(buttons.allSatisfy { $0.isEnabled && $0.bezelStyle == .rounded })
        precondition(buttons.allSatisfy { $0.frame.height >= 28 })
        let scroll = descendants(controller.view).compactMap { $0 as? NSScrollView }.first!
        precondition(scroll.documentView!.isFlipped)
        let document = scroll.documentView!
        scroll.contentView.scroll(to: NSPoint(
            x: 0, y: max(0, document.frame.height - scroll.contentView.bounds.height)
        ))
        scroll.reflectScrolledClipView(scroll.contentView)
        for button in buttons where ["Settings", "Quit"].contains(button.title) {
            let frame = document.convert(button.bounds, from: button)
            precondition(scroll.documentVisibleRect.contains(frame),
                         "Footer actions must be reachable by scrolling")
        }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        print("PASS: enabled actions have rounded bezels and larger click targets")
        print("PASS: scroll content starts at the top and footer actions remain reachable")

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            window.contentView?.layoutSubtreeIfNeeded()
            if let outputDirectory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"],
               let bitmap = controller.view.bitmapImageRepForCachingDisplay(in: controller.view.bounds) {
                controller.view.cacheDisplay(in: controller.view.bounds, to: bitmap)
                let output = URL(fileURLWithPath: outputDirectory)
                    .appendingPathComponent("limits-\(appearance.rawValue).png")
                try! bitmap.representation(using: .png, properties: [:])!.write(to: output)
                print("Rendered: \(output.path)")
            }
        }

        state.isRefreshing = true
        state.onChange?()
        let loadingButtons = descendants(controller.view).compactMap { $0 as? NSButton }
        precondition(loadingButtons.filter { ["Refresh", "Use reset"].contains($0.title) }.allSatisfy { !$0.isEnabled })
        precondition(loadingButtons.filter { ["Settings", "Quit"].contains($0.title) }.allSatisfy { $0.isEnabled })
        print("PASS: only data actions are disabled during loading")

        checkWorkspaceViews(state: state, controller: controller, window: window)

        state.resetFeedback = .failed("Reset failed")
        state.onChange?()
        precondition(!labelTexts(controller.view).contains { $0.hasPrefix("Stale · Updated ") })
        state.refreshError = CodexMeterError.rpc("Refresh failed")
        state.onChange?()
        precondition(labelTexts(controller.view).contains { $0.hasPrefix("Stale · Updated ") })
        precondition(labelTexts(controller.view).contains("Refresh failed"))
        precondition(labelTexts(controller.view).contains("Reset failed"))
        precondition(labelTexts(controller.view).contains { $0.hasPrefix("Stale · Updated ") })
        state.refreshError = nil
        state.onChange?()
        precondition(!labelTexts(controller.view).contains { $0.hasPrefix("Stale · Updated ") })
        print("PASS: freshness tracks refresh failures independently of reset errors")

        state.snapshot = nil
        state.isRefreshing = false
        state.refreshError = CodexMeterError.codexNotFound
        state.onChange?()
        let errorButtons = descendants(controller.view).compactMap { $0 as? NSButton }
        precondition(errorButtons.contains { $0.title == "Settings" && $0.isEnabled })
        precondition(errorButtons.contains { $0.title == "Quit" && $0.isEnabled })
        print("PASS: Settings and Quit remain available without a snapshot")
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
        let controller = LimitsViewController(state: state)
        precondition(labelTexts(controller.view).contains("3 available"))
        precondition(!descendants(controller.view).contains { ($0 as? NSButton)?.title == "Use reset" })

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

        let resetButtons = descendants(controller.view).compactMap { $0 as? NSButton }
            .filter { $0.title == "Use reset" && $0.isEnabled }
        let labels = labelTexts(controller.view)
        precondition(labels.contains("3 available"))
        precondition(observedDetailRetry && state.pendingResetCount == nil)
        precondition(state.refreshError == nil)
        if retryFails {
            precondition(resetButtons.isEmpty)
            precondition(labels.contains("Reset details are unavailable."))
            print("PASS: failed detail retry preserves the reported reset count")
            return
        }
        precondition(resetButtons.count == 3, "Refresh must recover reset rows after a count-only reply")
        precondition(labels.filter { $0.hasPrefix("Expires in ") }.count == 3)
        precondition(!labels.contains("Reset details are unavailable."))
        print("PASS: automatic refresh recovers reset rows, expiration dates, and buttons")

        precondition(state.useReset(creditID: "sample-1"))
        precondition(!state.useReset(creditID: "sample-1"))
        let resetDeadline = Date().addingTimeInterval(5)
        while state.isLoading && Date() < resetDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(!state.isLoading && state.refreshError == nil)
        precondition(state.resetFeedback == .applied)
        precondition(labelTexts(controller.view).contains("Reset applied."))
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

    private static func checkWorkspaceViews(state: AppState, controller: LimitsViewController, window: NSWindow) {
        state.isRefreshing = false
        state.snapshot = try! CodexAppServerClient.parseUsage(["result": ["rateLimits": [
            "planType": "self_serve_business_usage_based",
            "credits": ["balance": "1234.50", "hasCredits": true, "unlimited": false],
            "individualLimit": [
                "limit": "500", "used": "125.256789", "remainingPercent": 75,
                "resetsAt": 1_800_000_000
            ]
        ]]])
        state.onChange?()
        window.contentView?.layoutSubtreeIfNeeded()
        let businessLabels = labelTexts(controller.view)
        precondition(businessLabels.contains("Business plan"))
        precondition(businessLabels.contains("AI credits"))
        precondition(businessLabels.contains("1234.50 credits"))
        precondition(businessLabels.contains("Your spending limit"))
        precondition(businessLabels.contains("125.26 of 500 credits used"))
        precondition(!businessLabels.contains("125.256789 of 500 credits used"))
        precondition(businessLabels.contains("75% left"))
        precondition(businessLabels.contains { $0.hasPrefix("Resets in ") })
        precondition(!businessLabels.contains("Banked resets"))
        precondition(!businessLabels.contains("No rate-limit windows were returned by this account."))
        let progress = descendants(controller.view).compactMap { $0 as? NSProgressIndicator }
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
        precondition(missingLabels.contains("Codex CLI did not return AI credit data for this account."))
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
        precondition(descendants(controller.view).compactMap { $0 as? NSButton }.contains {
            $0.title == "Use reset" && $0.isEnabled
        })
        print("PASS: workspace accounts retain returned rate windows and usable banked resets")
    }

    private static func labelTexts(_ view: NSView) -> [String] {
        descendants(view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }
}
