import AppKit

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class PanelSurface: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

final class LimitsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let width: CGFloat = 392
    private static let inset: CGFloat = 18
    private let state: AppState
    private let header = NSStackView()
    private let summary = NSStackView()
    private let summaryScroll = NSScrollView()
    private let picker = NSView()
    private let pickerHeading = NSStackView()
    private let pickerFooter = NSStackView()
    private let resetTable = NSTableView()
    private let resetTableScroll = NSScrollView()
    private let titleLabel = panelLabel("Codex limits", size: 16, weight: .semibold)
    private let planLabel = panelLabel(size: 12, color: .secondaryLabelColor)
    private let freshness = panelLabel(size: 12, color: .secondaryLabelColor, wraps: true)
    private let refresh = NSButton()
    private let more = NSPopUpButton(frame: .zero, pullsDown: true)
    private let refreshProblem = panelLabel(color: .systemRed, wraps: true)
    private let openSettings = NSButton()
    private lazy var openSettingsRow = panelRow([openSettings, panelSpacer()])
    private let usageBlock = panelLabel(weight: .medium, wraps: true)
    private let noUsage = panelLabel(color: .secondaryLabelColor, wraps: true)
    private let fiveHour = UsageMeter()
    private let weekly = UsageMeter()
    private var otherMeters: [UsageMeter] = []
    private let spending = UsageMeter()
    private let resetSection = NSStackView()
    private let resetCount = panelValue()
    private let resetDetail = panelLabel(size: 12, color: .secondaryLabelColor, wraps: true)
    private let resetFeedback = panelLabel(size: 12, wraps: true)
    private let reviewResets = NSButton()
    private lazy var resetHeading = panelRow([panelLabel("Banked resets", weight: .semibold), panelSpacer(), resetCount])
    private lazy var resetAction = panelRow([resetDetail, panelSpacer(), reviewResets])
    private let creditsSection = NSStackView()
    private let creditBalance = panelValue()
    private let resetSeparator = NSBox()
    private let creditsSeparator = NSBox()
    private let back = NSButton()
    private let pickerDetail = panelLabel(size: 12, color: .secondaryLabelColor, wraps: true)
    private let pickerFeedback = panelLabel(size: 12, wraps: true)
    private let useReset = NSButton()
    private var countdownTimer: Timer?
    private var displayedCredits: [ResetCredit] = []
    private var selectedCreditID: String?
    private var pickerAccountID: String?
    private var updatingSelection = false
    private var selectionNotice: String?
    private var announcedFeedback: AppState.ResetFeedback?
    private var intervalLabel: NSTextField?
    private(set) var isShowingResetPicker = false

    var onSnapshotChanged: ((UsageSnapshot?) -> Void)?
    var onSettingsChanged: (() -> Void)?
    var onPreferredPanelSizeChanged: ((NSSize) -> Void)?

    init(state: AppState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
        state.onChange = { [weak self] in
            guard let self else { return }
            self.update()
            self.onSnapshotChanged?(self.state.snapshot)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = PanelSurface(frame: NSRect(x: 0, y: 0, width: Self.width, height: 330))
        configureHeader()
        configureSummary()
        configurePicker()
        let divider = NSBox()
        divider.boxType = .separator
        for child in [header, divider, summaryScroll, picker] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.inset),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.inset),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            summaryScroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            summaryScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            summaryScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            summaryScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            picker.topAnchor.constraint(equalTo: divider.bottomAnchor),
            picker.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            picker.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        picker.isHidden = true
        view = root
        update()
    }

    func prepareForDisplay() {
        if state.snapshot == nil || state.now().timeIntervalSince(state.snapshot?.fetchedAt ?? .distantPast) > 60 {
            state.refresh()
        }
        countdownTimer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.updateTimes()
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
        _ = view
        update()
    }

    func didHide() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        showSummary(restoreFocus: false)
    }

    private func configureHeader() {
        configureButton(refresh, title: "Refresh", action: #selector(refreshPressed))
        refresh.toolTip = "Read the latest Codex usage"
        refresh.keyEquivalent = "r"
        refresh.keyEquivalentModifierMask = [.command]

        more.addItems(withTitles: ["More", "Settings…", "Quit Codex Meter"])
        more.setAccessibilityLabel("More options")
        more.toolTip = "Settings and Quit"
        more.setContentCompressionResistancePriority(.required, for: .horizontal)
        more.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
        more.item(at: 1)?.target = self
        more.item(at: 1)?.action = #selector(settingsPressed)
        more.item(at: 2)?.target = self
        more.item(at: 2)?.action = #selector(quitPressed)

        planLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let identity = panelRow([titleLabel, planLabel], spacing: 7)
        let toolbar = panelRow([identity, panelSpacer(), refresh, more], spacing: 6)

        configureColumn(header, spacing: 4)
        setRows([toolbar, freshness], in: header)
    }

    private func configureSummary() {
        configureButton(openSettings, title: "Open Settings…", action: #selector(settingsPressed))
        configureButton(reviewResets, title: "Review Resets…", action: #selector(showResetPicker))
        reviewResets.bezelColor = .controlAccentColor
        resetSeparator.boxType = .separator
        creditsSeparator.boxType = .separator

        configureColumn(resetSection, spacing: 5)
        configureColumn(creditsSection, spacing: 7)
        setRows([panelRow([panelLabel("AI credits", weight: .semibold), panelSpacer(), creditBalance])],
                in: creditsSection)

        let document = FlippedDocumentView()
        configureColumn(summary, spacing: 11)
        summary.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(summary)
        configureScroll(summaryScroll)
        summaryScroll.documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: summaryScroll.contentView.widthAnchor),
            summary.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: Self.inset),
            summary.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -Self.inset),
            summary.topAnchor.constraint(equalTo: document.topAnchor, constant: 11),
            summary.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -15)
        ])

        resetDetail.preferredMaxLayoutWidth = 225
        setRows([resetHeading], in: resetSection)
    }

    private func configurePicker() {
        configureButton(back, title: "Back", action: #selector(backPressed))
        configureButton(useReset, title: "Use Reset…", action: #selector(confirmSelectedReset))
        useReset.isEnabled = false

        configureColumn(pickerHeading, spacing: 6)
        setRows([panelRow([back, panelLabel("Banked resets", size: 14, weight: .semibold)]), pickerDetail],
                in: pickerHeading)
        configureColumn(pickerFooter, spacing: 6)
        setRows([pickerFeedback, panelRow([panelSpacer(), useReset])], in: pickerFooter)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("reset"))
        column.resizingMask = .autoresizingMask
        resetTable.addTableColumn(column)
        resetTable.headerView = nil
        resetTable.rowHeight = 43
        resetTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        resetTable.usesAlternatingRowBackgroundColors = true
        resetTable.delegate = self
        resetTable.dataSource = self
        resetTable.setAccessibilityLabel("Available banked resets")
        configureScroll(resetTableScroll)
        resetTableScroll.borderType = .bezelBorder
        resetTableScroll.documentView = resetTable

        for child in [pickerHeading, resetTableScroll, pickerFooter] {
            child.translatesAutoresizingMaskIntoConstraints = false
            picker.addSubview(child)
            child.leadingAnchor.constraint(equalTo: picker.leadingAnchor, constant: Self.inset).isActive = true
            child.trailingAnchor.constraint(equalTo: picker.trailingAnchor, constant: -Self.inset).isActive = true
        }
        NSLayoutConstraint.activate([
            pickerHeading.topAnchor.constraint(equalTo: picker.topAnchor, constant: 11),
            resetTableScroll.topAnchor.constraint(equalTo: pickerHeading.bottomAnchor, constant: 8),
            resetTableScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            pickerFooter.topAnchor.constraint(equalTo: resetTableScroll.bottomAnchor, constant: 8),
            pickerFooter.bottomAnchor.constraint(equalTo: picker.bottomAnchor, constant: -14)
        ])
    }

    private func update() {
        guard isViewLoaded else { return }
        let snapshot = state.snapshot
        let date = state.now()
        let summaryOffset = summaryScroll.contentView.bounds.origin
        planLabel.stringValue = snapshot?.planDisplayName.map { "\($0) plan" } ?? ""
        refresh.isEnabled = !state.isSubmittingReset

        var rows: [NSView] = []
        if let error = state.refreshError {
            refreshProblem.stringValue = error.localizedDescription
            rows.append(refreshProblem)
            if case .codexNotFound? = error as? CodexMeterError {
                rows.append(openSettingsRow)
            }
        }
        if let message = snapshot?.blockedUsageMessage {
            usageBlock.stringValue = message
            rows.append(usageBlock)
        }
        if let snapshot {
            if let window = snapshot.fiveHour {
                fiveHour.setUsage(window)
                rows.append(fiveHour)
            }
            if let window = snapshot.weekly {
                weekly.setUsage(window)
                rows.append(weekly)
            }
            let otherWindows = snapshot.windows.filter { $0.kind == .other }
            while otherMeters.count < otherWindows.count {
                otherMeters.append(UsageMeter())
            }
            for (window, meter) in zip(otherWindows, otherMeters) {
                meter.setUsage(window)
                rows.append(meter)
            }

            if snapshot.windows.isEmpty && !snapshot.isWorkspacePlan && snapshot.credits == nil &&
                snapshot.individualLimit == nil && snapshot.blockedUsageMessage == nil {
                noUsage.stringValue = "No usage limits are available for this account."
                rows.append(noUsage)
            }

            if !snapshot.isWorkspacePlan || (state.pendingResetCount ?? snapshot.availableResetCount ?? 0) > 0 ||
                snapshot.resetCredits?.contains(where: \.isAvailable) == true || state.resetFeedback != nil {
                if !rows.isEmpty { rows.append(resetSeparator) }
                rows.append(resetSection)
            }

            if snapshot.isWorkspacePlan || snapshot.credits != nil || snapshot.individualLimit != nil {
                if !rows.isEmpty { rows.append(creditsSeparator) }
                creditBalance.stringValue = balanceText(snapshot.credits)
                rows.append(creditsSection)
                if let limit = snapshot.individualLimit {
                    spending.set(title: "Your spending limit", percent: limit.clampedRemainingPercent,
                                 resetsAt: limit.resetsAt, details: "\(limit.formattedUsed) of \(limit.limit) credits used")
                    rows.append(spending)
                }
            }
        } else if state.pendingResetCount != nil {
            rows.append(resetSection)
        } else if state.refreshError == nil && !state.isRefreshing {
            noUsage.stringValue = "Select Refresh to read your Codex usage."
            rows.append(noUsage)
        }

        let focused = view.window?.firstResponder
        let needsFocus = (focused === reviewResets && rows.allSatisfy { $0 !== resetSection }) ||
            (focused === openSettings && rows.allSatisfy { $0 !== openSettingsRow })
        setRows(rows, in: summary)
        if needsFocus {
            view.window?.makeFirstResponder(refresh.isEnabled ? refresh : more)
        }
        updateTimes(at: date)
        view.layoutSubtreeIfNeeded()
        summaryScroll.contentView.scroll(to: summaryOffset)
        summaryScroll.reflectScrolledClipView(summaryScroll.contentView)
        announceResetFeedback()
    }

    func updateTimes() {
        guard isViewLoaded else { return }
        updateTimes(at: state.now())
    }

    private func updateTimes(at date: Date) {
        if state.isRefreshing {
            freshness.stringValue = state.snapshot == nil ? "Reading Codex usage…" : "Updating…"
        } else if state.refreshError != nil {
            if let snapshot = state.snapshot {
                freshness.stringValue = "Refresh failed · Showing data from \(panelDate(snapshot.fetchedAt, now: date))"
            } else {
                freshness.stringValue = "Usage unavailable"
            }
        } else if let snapshot = state.snapshot {
            if state.isSnapshotStale {
                freshness.stringValue = "Stale · Updated \(panelDate(snapshot.fetchedAt, now: date))"
            } else if date.timeIntervalSince(snapshot.fetchedAt) < 60 {
                freshness.stringValue = "Updated just now"
            } else {
                freshness.stringValue = "Updated \(panelDate(snapshot.fetchedAt, now: date))"
            }
        } else {
            freshness.stringValue = "Waiting for first update"
        }
        let exactUpdate = state.snapshot?.fetchedAt.panelTimestamp
        freshness.toolTip = exactUpdate.map { "Last successful update: \($0)" }
        freshness.setAccessibilityLabel(exactUpdate.map { "\(freshness.stringValue). Last successful update: \($0)" }
                                         ?? freshness.stringValue)

        for meter in [fiveHour, weekly, spending] + otherMeters {
            meter.updateTime(date)
        }

        updateResets(at: date)
        updatePreferredSize()
    }

    private func updateResets(at date: Date) {
        let snapshot = state.snapshot
        let count = state.pendingResetCount ?? snapshot?.availableResetCount
        var seenIDs: Set<String> = []
        let credits = state.usableResetCredits(at: date).filter {
            seenIDs.insert($0.id).inserted
        }.sorted { first, second in
            let firstExpiry = first.expiresAt ?? .distantFuture
            let secondExpiry = second.expiresAt ?? .distantFuture
            return firstExpiry == secondExpiry ? first.id < second.id : firstExpiry < secondExpiry
        }

        resetCount.stringValue = count.map { "\($0) available" } ?? "Count unavailable"
        let capped = (count ?? 0) > credits.count && !credits.isEmpty
        if state.pendingResetCount != nil {
            resetDetail.stringValue = "Checking reset details…"
        } else if let expiry = credits.first?.expiresAt {
            let prefix = capped ? "Next shown reset expires" : "Next expires"
            resetDetail.stringValue = "\(prefix) \(panelDate(expiry, now: date))"
        } else if !credits.isEmpty {
            resetDetail.stringValue = "Expiry unavailable"
        } else if count == 0 {
            resetDetail.stringValue = ""
        } else {
            resetDetail.stringValue = "Reset details are unavailable."
        }
        resetFeedback.stringValue = state.resetFeedback?.message ?? ""
        resetFeedback.textColor = state.resetFeedback == .applied ? .labelColor : .systemRed

        let hadReviewFocus = view.window?.firstResponder === reviewResets
        reviewResets.isHidden = credits.isEmpty
        let showsDetail = !resetDetail.stringValue.isEmpty || !credits.isEmpty
        setRows([resetHeading] + (showsDetail ? [resetAction] : []) +
                (resetFeedback.stringValue.isEmpty ? [] : [resetFeedback]), in: resetSection)

        if pickerAccountID != snapshot?.accountID || snapshot == nil {
            pickerAccountID = snapshot?.accountID
            if selectedCreditID != nil { postSelectionNotice("Choose a reset for the current account.") }
            selectedCreditID = nil
        }
        if let selectedCreditID, !credits.contains(where: { $0.id == selectedCreditID }) {
            self.selectedCreditID = nil
            postSelectionNotice("The selected reset is no longer available.")
        }
        let selectedRow = credits.firstIndex { $0.id == selectedCreditID }
        let rowsChanged = credits != displayedCredits
        if rowsChanged || resetTable.selectedRow != (selectedRow ?? -1) {
            let offset = resetTableScroll.contentView.bounds.origin
            updatingSelection = true
            if rowsChanged {
                displayedCredits = credits
                resetTable.reloadData()
            }
            if let row = selectedRow {
                resetTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                resetTable.deselectAll(nil)
            }
            updatingSelection = false
            resetTableScroll.contentView.scroll(to: offset)
            resetTableScroll.reflectScrolledClipView(resetTableScroll.contentView)
        }
        if state.pendingResetCount != nil {
            pickerDetail.stringValue = "Checking reset details…"
        } else if capped, let count {
            pickerDetail.stringValue = "Showing \(credits.count) of \(count) reported resets."
        } else if credits.isEmpty {
            pickerDetail.stringValue = count == 0 ? "No banked resets available." : "Reset details are unavailable."
        } else {
            pickerDetail.stringValue = resetCount.stringValue
        }
        pickerFeedback.stringValue = state.isSubmittingReset ? "Applying reset…" :
            state.resetFeedback?.message ?? selectionNotice ?? ""
        pickerFeedback.textColor = state.resetFeedback == nil ? .secondaryLabelColor : resetFeedback.textColor
        useReset.isEnabled = selectedCreditID.map { state.canUseReset(creditID: $0) } ?? false
        if credits.isEmpty {
            if hadReviewFocus {
                view.window?.makeFirstResponder(refresh.isEnabled ? refresh : more)
            } else if isShowingResetPicker && view.window?.firstResponder === resetTable {
                view.window?.makeFirstResponder(back)
            }
        }
    }

    private func updatePreferredSize() {
        let headerHeight = header.fittingSize.height + 26
        let contentHeight: CGFloat
        if isShowingResetPicker {
            let rowHeight = resetTable.rowHeight + resetTable.intercellSpacing.height
            let tableHeight = rowHeight * CGFloat(max(1, min(displayedCredits.count, 6))) + 4
            contentHeight = pickerHeading.fittingSize.height + pickerFooter.fittingSize.height + tableHeight + 41
        } else {
            contentHeight = summary.fittingSize.height + 26
        }
        let desired = NSSize(width: Self.width, height: ceil(headerHeight + contentHeight))
        if preferredContentSize != desired {
            preferredContentSize = desired
            onPreferredPanelSizeChanged?(desired)
        }
    }

    @objc func showResetPicker() {
        guard !displayedCredits.isEmpty else { return }
        isShowingResetPicker = true
        summaryScroll.isHidden = true
        picker.isHidden = false
        updatePreferredSize()
        view.window?.recalculateKeyViewLoop()
        view.window?.makeFirstResponder(resetTable)
    }

    private func showSummary(restoreFocus: Bool) {
        guard isViewLoaded, isShowingResetPicker else { return }
        isShowingResetPicker = false
        picker.isHidden = true
        summaryScroll.isHidden = false
        updatePreferredSize()
        view.window?.recalculateKeyViewLoop()
        if restoreFocus {
            view.window?.makeFirstResponder(reviewResets.isHidden ? more : reviewResets)
        }
    }

    @objc private func backPressed() {
        showSummary(restoreFocus: true)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        displayedCredits.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let credit = displayedCredits[row]
        let title = credit.title ?? "Banked reset"
        let expiry = credit.expiresAt.map { "Expires \($0.panelTimestamp)" } ?? "Expiry unavailable"
        let cell = NSTableCellView()
        let labels = NSStackView()
        configureColumn(labels, spacing: 2)
        setRows([panelLabel(title, weight: .medium), panelLabel(expiry, size: 12, color: .secondaryLabelColor)], in: labels)
        labels.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(labels)
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            labels.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        cell.setAccessibilityLabel("Reset \(row + 1) of \(displayedCredits.count), \(title), \(expiry)")
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingSelection else { return }
        let row = resetTable.selectedRow
        selectedCreditID = displayedCredits.indices.contains(row) ? displayedCredits[row].id : nil
        selectionNotice = nil
        updateTimes()
    }

    @objc private func confirmSelectedReset() {
        guard let id = selectedCreditID, state.canUseReset(creditID: id),
              let credit = displayedCredits.first(where: { $0.id == id }) else { return }
        let accountID = state.snapshot?.accountID
        let alert = NSAlert()
        alert.messageText = "Use one banked reset?"
        let title = credit.title ?? "Banked reset"
        let expiry = credit.expiresAt.map { " Expires \($0.panelTimestamp)." } ?? ""
        alert.informativeText = "\(title). This spends one banked reset and changes your reset schedule.\(expiry)"
        alert.alertStyle = .warning
        let confirm = alert.addButton(withTitle: "Use Reset")
        let cancel = alert.addButton(withTitle: "Cancel")
        confirm.keyEquivalent = ""
        cancel.keyEquivalent = "\u{1B}"
        alert.window.defaultButtonCell = nil
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard selectedCreditID == id, state.snapshot?.accountID == accountID, state.useReset(creditID: id) else {
            postSelectionNotice("Check the selected reset and try again.")
            updateTimes()
            return
        }
    }

    private func postSelectionNotice(_ notice: String) {
        selectionNotice = notice
        if isShowingResetPicker { announce(notice) }
    }

    private func announceResetFeedback() {
        let feedback = state.resetFeedback
        guard feedback != announcedFeedback else { return }
        announcedFeedback = feedback
        if let feedback, view.window?.isVisible == true {
            announce(feedback.message)
        }
    }

    private func announce(_ message: String) {
        NSAccessibility.post(element: view, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    @objc private func refreshPressed() {
        state.refresh()
    }

    @objc private func intervalChanged(_ sender: NSStepper) {
        intervalLabel?.stringValue = "\(sender.integerValue) min"
    }

    @objc private func settingsPressed() {
        let alert = NSAlert()
        alert.messageText = "Settings"
        alert.informativeText = "Choose alert thresholds as percent used. Notifications require macOS permission."
        alert.alertStyle = .informational
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "Auto-detect Codex CLI path"
        field.stringValue = state.codexPath
        let fiveHour = NSPopUpButton()
        let weekly = NSPopUpButton()
        for popup in [fiveHour, weekly] {
            popup.addItems(withTitles: ["Off", "80%", "90%", "95%"])
        }
        fiveHour.selectItem(withTitle: state.fiveHourAlert == 0 ? "Off" : "\(state.fiveHourAlert)%")
        weekly.selectItem(withTitle: state.weeklyAlert == 0 ? "Off" : "\(state.weeklyAlert)%")
        let menu = NSPopUpButton()
        menu.addItems(withTitles: ["5-hour", "Weekly"])
        menu.selectItem(withTitle: state.menuWindow)
        let stepper = NSStepper()
        stepper.minValue = 1
        stepper.maxValue = 60
        stepper.increment = 1
        stepper.integerValue = state.refreshIntervalMinutes
        stepper.target = self
        stepper.action = #selector(intervalChanged(_:))
        stepper.setAccessibilityLabel("Refresh interval in minutes")
        let intervalValue = makeLabel("\(stepper.integerValue) min")
        intervalLabel = intervalValue
        let intervalRow = NSStackView(views: [intervalValue, stepper])
        intervalRow.orientation = .horizontal
        intervalRow.spacing = 8
        let options = NSStackView(views: [
            makeLabel("Codex CLI path"), field,
            makeLabel("Refresh interval"), intervalRow,
            makeLabel("5-hour alert"), fiveHour,
            makeLabel("Weekly alert"), weekly,
            makeLabel("Menu-bar window"), menu
        ])
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing = 6
        options.frame = NSRect(x: 0, y: 0, width: 360, height: 270)
        field.widthAnchor.constraint(equalToConstant: 360).isActive = true
        alert.accessoryView = options
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        state.codexPath = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        state.fiveHourAlert = Int(fiveHour.titleOfSelectedItem?.replacingOccurrences(of: "%", with: "") ?? "") ?? 0
        state.weeklyAlert = Int(weekly.titleOfSelectedItem?.replacingOccurrences(of: "%", with: "") ?? "") ?? 0
        state.menuWindow = menu.titleOfSelectedItem ?? "5-hour"
        state.refreshIntervalMinutes = stepper.integerValue
        onSettingsChanged?()
        state.refresh()
    }

    @objc private func quitPressed() {
        NSApplication.shared.terminate(nil)
    }

    private func configureButton(_ button: NSButton, title: String, action: Selector) {
        button.title = title
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
    }

    private func configureScroll(_ scroll: NSScrollView) {
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
    }

    private func makeLabel(_ text: String) -> NSTextField {
        panelLabel(text)
    }

    private func balanceText(_ credits: UsageCredits?) -> String {
        if credits?.unlimited == true { return "Unlimited" }
        if let balance = credits?.balance { return "\(balance) credits" }
        if credits?.hasCredits == true { return "Available, balance unavailable" }
        if credits?.hasCredits == false { return "No credits available" }
        return "Balance unavailable"
    }
}

private final class UsageMeter: NSStackView {
    private let name = panelLabel(weight: .semibold)
    private let value = panelValue()
    private let progress = NSProgressIndicator()
    private let details = panelLabel(size: 12, color: .secondaryLabelColor, wraps: true)
    private let timing = panelLabel(size: 12, color: .secondaryLabelColor, wraps: true)
    private var resetDate: Date?
    private lazy var heading = panelRow([name, panelSpacer(), value])

    init() {
        super.init(frame: .zero)
        configureColumn(self, spacing: 3)
        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 100
        progress.controlSize = .small
        setRows([heading, progress, timing], in: self)
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setUsage(_ window: LimitWindow) {
        let title: String
        if window.kind == .other, let duration = window.durationMinutes, duration > 0 {
            title = "\(duration)-minute limit"
        } else {
            title = window.kind == .other ? "Usage limit" : window.kind.rawValue
        }
        set(title: title, percent: window.remainingPercent, resetsAt: window.resetsAt)
    }

    func set(title: String, percent: Int, resetsAt: Date?, details description: String? = nil) {
        name.stringValue = title
        value.stringValue = "\(percent)% left"
        value.textColor = percent < 15 ? .systemRed : .labelColor
        progress.doubleValue = Double(percent)
        progress.setAccessibilityLabel("\(title) remaining")
        resetDate = resetsAt
        details.stringValue = description ?? ""
        setRows([heading, progress] + (description == nil ? [] : [details]) + [timing], in: self)
    }

    func updateTime(_ now: Date) {
        if let resetDate, resetDate <= now {
            timing.stringValue = "Reset due · Waiting for update"
        } else if let resetDate {
            let countdown = resetDate.timeIntervalSince(now).compactCountdown
            timing.stringValue = "Resets in \(countdown) · \(panelDate(resetDate, now: now))"
        } else {
            timing.stringValue = "Reset time unavailable"
        }
    }
}

private func panelLabel(
    _ text: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular,
    color: NSColor = .labelColor, wraps: Bool = false
) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
    if wraps {
        label.maximumNumberOfLines = 0
        label.preferredMaxLayoutWidth = 350
    }
    return label
}

private func panelValue() -> NSTextField {
    let label = panelLabel(weight: .medium)
    label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    return label
}

private func panelRow(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
    let row = NSStackView(views: views)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = spacing
    return row
}

private func panelSpacer() -> NSView {
    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return spacer
}

private func configureColumn(_ stack: NSStackView, spacing: CGFloat) {
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
}

private func setRows(_ rows: [NSView], in stack: NSStackView) {
    for old in stack.arrangedSubviews where !rows.contains(where: { $0 === old }) {
        stack.removeArrangedSubview(old)
        old.removeFromSuperview()
    }
    for (index, row) in rows.enumerated() {
        if stack.arrangedSubviews.indices.contains(index), stack.arrangedSubviews[index] === row { continue }
        if stack.arrangedSubviews.contains(where: { $0 === row }) {
            stack.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        stack.insertArrangedSubview(row, at: index)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

private func panelDate(_ date: Date, now: Date) -> String {
    if Calendar.current.isDate(date, inSameDayAs: now) {
        return "today at \(date.formatted(date: .omitted, time: .shortened))"
    }
    return date.panelTimestamp
}

private extension Date {
    var panelTimestamp: String { formatted(date: .abbreviated, time: .shortened) }
}
