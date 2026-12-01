# Codex Meter

Codex Meter is a native macOS menu-bar app that shows usage limits, AI credits, and banked resets for the Codex CLI account on your Mac. It supports personal plans and Business, Enterprise, and Edu workspace plans. You can also use the app to consume an available banked reset.

## Requirements

- macOS 13 or later
- Codex CLI installed and set up for your account
- Apple Command Line Tools with `swiftc`, `xcrun`, and `codesign`

## Build and run

From the repository directory, run:

```zsh
./build.sh
open "build/Codex Meter.app"
```

The build script compiles for the current Mac architecture and creates a locally signed app at `build/Codex Meter.app`.

## Use

Select the gauge icon in the menu bar to open the limits panel. Codex Meter displays the 5-hour and weekly usage windows, reset times, and banked resets when the Codex CLI provides that data.

The separate **AI credits** section shows the reported balance or credit availability, including unlimited status. If Codex returns an individual spending limit, the app shows credits used, the limit, the remaining percentage, and the reset time. Messages distinguish depleted workspace or member credits from workspace or member spending limits.

The app reads only the data returned by your signed-in Codex CLI. It does not fetch workspace billing data or calculate a shared workspace balance. Missing balances and spending limits remain unknown. AI credits can appear without 5-hour or weekly limits. For workspace plans, the app hides the banked-resets section unless resets are available. Update Codex CLI if your version does not return credit or spending-limit data.

The menu bar labels the remaining percentage by window. The default is **5h**. To show **Week**, open **More** and select **Settings**. If the selected window is unavailable, only the icon appears. A warning icon marks stale data.

Codex Meter refreshes at launch and at the interval set in **Settings**. The default is one minute. You can set an interval from 1 to 60 minutes. It also refreshes when you open the panel if the last successful update is more than one minute old. Select **Refresh** or press Command-R in the panel to start a refresh. The header shows refresh status and the time of the last successful update. Data becomes stale after twice the configured interval or after a refresh error. Countdown labels update while the panel is open.

In **Settings**, you can enable separate alerts for the 5-hour and weekly windows at 20%, 10%, or 5% remaining. Alerts are off by default and require macOS notification permission. Settings shows the permission status and can open System Settings when permission is off. Codex Meter checks usage at each refresh, so it must be running to send alerts. It sends an alert once per window, reset period, and threshold during an app session, and can alert again after a restart. If Codex does not provide a reset time, an alert can fire again after the remaining usage rises above its threshold and falls back to it.

The panel shows the banked-reset count and the next known expiry. If the CLI reports available banked resets without details, Codex Meter retries the read once. If details are still unavailable, the panel shows the reported count.

To spend a banked reset, select **Review Resets**, choose a reset, and select **Use Reset**. The confirmation shows which reset you selected. Using it spends one banked reset and changes your reset schedule. Codex Meter refreshes the usage data and keeps the reset result visible.

## Codex CLI path

Codex Meter checks these paths in order:

- `~/.local/bin/codex`
- `~/.bun/bin/codex`
- `~/.npm-global/bin/codex`
- `/opt/homebrew/bin/codex`
- `/usr/local/bin/codex`
- `/usr/bin/codex`
- Each directory in `PATH`

To use a different executable, open **More** and select **Settings**. Under **Advanced**, clear **Auto-detect Codex CLI**, enter the full path, and select **Save**. Settings shows the executable in use and checks a custom path before saving it.

Codex Meter starts `codex app-server --listen stdio://` to read usage data and process reset requests.

## Troubleshooting

If the build fails, check that the Command Line Tools are selected and that the macOS SDK is available:

```zsh
xcode-select -p
xcrun --sdk macosx --show-sdk-path
xcrun swiftc --version
```

If Codex Meter cannot find Codex CLI, confirm that the executable exists and is executable, or set its full path in **Settings**.
