import AppKit
import UserNotifications

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static let width: CGFloat = 470
    private static let inset: CGFloat = 24
    private let state: AppState
    private let onSave: () -> Void
    private let interval = NSTextField()
    private let menuWindow = NSPopUpButton()
    private let fiveHourAlert = NSPopUpButton()
    private let weeklyAlert = NSPopUpButton()
    private let permissionStatus = NSTextField(wrappingLabelWithString: "Checking notification permission…")
    private let permissionButton = NSButton()
    private let autoDetect = NSButton()
    private let cliPath = NSTextField()
    private let effectivePath = NSTextField(wrappingLabelWithString: "")
    private let intervalError = NSTextField(wrappingLabelWithString: "")
    private let pathError = NSTextField(wrappingLabelWithString: "")
    private var intervalErrorRow: NSGridRow?

    init(state: AppState, onSave: @escaping () -> Void) {
        self.state = state
        self.onSave = onSave
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 410),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Codex Meter Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = makeForm()
        loadPreferences()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        if window?.isVisible != true { loadPreferences() }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                self?.showNotificationPermission(status)
            }
        }
    }

    private func makeForm() -> NSView {
        interval.placeholderString = "1–60"
        interval.widthAnchor.constraint(equalToConstant: 65).isActive = true
        menuWindow.addItems(withTitles: ["5-hour", "Weekly"])
        for popup in [fiveHourAlert, weeklyAlert] {
            popup.addItem(withTitle: "Off")
            for threshold in AppState.alertThresholds {
                popup.addItem(withTitle: "\(100 - threshold)% remaining")
                popup.item(at: popup.numberOfItems - 1)?.tag = threshold
            }
        }

        let form = NSGridView(views: [
            formRow("Menu-bar window", control: menuWindow),
            formRow("Refresh interval in minutes", control: interval),
            [NSGridCell.emptyContentView, intervalError],
            formRow("5-hour alert", control: fiveHourAlert),
            formRow("Weekly alert", control: weeklyAlert)
        ])
        let usableWidth = Self.width - 2 * Self.inset
        let controlWidth: CGFloat = 170
        form.column(at: 0).xPlacement = .leading
        form.column(at: 1).xPlacement = .leading
        form.columnSpacing = 10
        form.column(at: 0).width = usableWidth - controlWidth - form.columnSpacing
        form.column(at: 1).width = controlWidth
        form.rowSpacing = 8
        intervalErrorRow = form.row(at: 2)

        configureButton(permissionButton, title: "Open System Settings", action: #selector(openSystemSettings))
        permissionButton.isHidden = true
        permissionStatus.font = .systemFont(ofSize: 12)
        permissionStatus.textColor = .secondaryLabelColor

        autoDetect.setButtonType(.switch)
        autoDetect.title = "Auto-detect Codex CLI"
        autoDetect.target = self
        autoDetect.action = #selector(detectionChanged)
        cliPath.placeholderString = "/path/to/codex"
        cliPath.setAccessibilityLabel("Codex CLI path")

        for label in [effectivePath, intervalError, pathError] {
            label.font = .systemFont(ofSize: 12)
            label.preferredMaxLayoutWidth = usableWidth
        }
        intervalError.preferredMaxLayoutWidth = controlWidth
        effectivePath.lineBreakMode = .byCharWrapping
        effectivePath.isSelectable = true
        effectivePath.textColor = .secondaryLabelColor
        intervalError.textColor = .systemRed
        pathError.textColor = .systemRed

        let cancel = NSButton()
        configureButton(cancel, title: "Cancel", action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1B}"
        let save = NSButton()
        configureButton(save, title: "Save", action: #selector(savePressed))
        save.keyEquivalent = "\r"
        let divider = NSBox()
        divider.boxType = .separator
        let footer = row([NSView(), cancel, save])
        let cliStatus = NSStackView(views: [pathError, effectivePath])
        cliStatus.orientation = .vertical
        cliStatus.alignment = .leading
        cliStatus.spacing = 4

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        for child in [
            heading("Usage and alerts"), form, row([permissionStatus, permissionButton]),
            divider, heading("Advanced"), autoDetect, cliPath, cliStatus, footer
        ] {
            stack.addArrangedSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            if child !== form && child !== autoDetect {
                child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
        stack.setCustomSpacing(16, after: divider)
        stack.setCustomSpacing(16, after: cliStatus)

        let root = WindowBackgroundView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 21),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.inset),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.inset),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -21)
        ])
        return root
    }

    private func formRow(_ title: String, control: NSControl) -> [NSView] {
        let label = NSTextField(labelWithString: title)
        control.setAccessibilityLabel(title)
        return [label, control]
    }

    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        return label
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func configureButton(_ button: NSButton, title: String, action: Selector) {
        button.title = title
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func loadPreferences() {
        interval.stringValue = String(state.refreshIntervalMinutes)
        menuWindow.selectItem(withTitle: state.menuWindow)
        fiveHourAlert.selectItem(withTag: state.fiveHourAlert)
        weeklyAlert.selectItem(withTag: state.weeklyAlert)
        cliPath.stringValue = state.codexPath
        autoDetect.state = state.codexPath.isEmpty ? .on : .off
        showIntervalError(nil)
        showPathError(nil)
        detectionChanged()
        if let executable = CodexLocator.locate(customPath: state.codexPath) {
            effectivePath.stringValue = "Current executable: \(executable)"
        } else {
            effectivePath.stringValue = "Codex CLI unavailable"
        }
        if !state.codexPath.isEmpty, CodexLocator.validatedCustomPath(state.codexPath) == nil {
            showPathError("The saved path is not an executable file.")
        }
    }

    private func showNotificationPermission(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional:
            permissionStatus.stringValue = "Notifications allowed"
            permissionButton.isHidden = true
        case .denied:
            permissionStatus.stringValue = "Notifications off"
            permissionButton.isHidden = false
        case .notDetermined:
            permissionStatus.stringValue = "Permission required for alerts"
            permissionButton.isHidden = false
        default:
            permissionStatus.stringValue = "Notification permission unavailable"
            permissionButton.isHidden = false
        }
    }

    @objc private func detectionChanged() {
        cliPath.isEnabled = autoDetect.state == .off
        if !cliPath.isEnabled { showPathError(nil) }
    }

    private func showIntervalError(_ message: String?) {
        intervalError.stringValue = message ?? ""
        intervalErrorRow?.isHidden = message == nil
    }

    private func showPathError(_ message: String?) {
        pathError.stringValue = message ?? ""
        pathError.isHidden = message == nil
    }

    @objc private func openSystemSettings() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func cancelPressed() {
        close()
    }

    @objc private func savePressed() {
        window?.makeFirstResponder(nil)
        showIntervalError(nil)
        showPathError(nil)
        let input = interval.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let minutes = Int(input), (1...60).contains(minutes) else {
            showIntervalError("Enter a refresh interval from 1 to 60 minutes.")
            window?.makeFirstResponder(interval)
            return
        }

        let path: String
        if autoDetect.state == .on {
            path = ""
        } else if let custom = CodexLocator.validatedCustomPath(cliPath.stringValue) {
            path = custom
        } else {
            showPathError("Enter the full path to an executable Codex CLI file.")
            window?.makeFirstResponder(cliPath)
            return
        }

        state.refreshIntervalMinutes = minutes
        state.menuWindow = menuWindow.titleOfSelectedItem ?? "5-hour"
        state.fiveHourAlert = fiveHourAlert.selectedItem?.tag ?? 0
        state.weeklyAlert = weeklyAlert.selectedItem?.tag ?? 0
        state.codexPath = path
        onSave()
        close()
    }
}
