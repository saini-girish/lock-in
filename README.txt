LOCK-IN v1.5 — ENERGY OPTIMIZED — macOS 13 or later

UPGRADE
End the old session and quit Lock-in before running Install.command. The same bundle identifier and settings keys are retained, so existing study history should survive. The installer builds locally and replaces ~/Applications/Lock-in.app. If double-click fails, type bash followed by a space in Terminal, drag Install.command into Terminal, then press Return.

ONE-TIME SETUP
1. System Settings > Focus > turn OFF Share across devices (this affects all Focus synchronization). Open Do Not Disturb, not the old custom Lock-in Focus. Allow no people or apps; disable repeated calls, time-sensitive notifications and intelligent breakthrough if present.
2. In Apple Shortcuts create two shortcuts EXACTLY named:
   Lock-in DND On: Set Focus > Do Not Disturb > On > Until Turned Off.
   Lock-in DND Off: Set Focus > Do Not Disturb > Off.
   Run each manually once; confirm Control Centre reflects the change. Leave DND off before starting a study session. Old Lock-in On/Off shortcuts are no longer used.
3. In Lock-in's menu click Grant Accessibility access. Enable Lock-in under System Settings > Privacy & Security > Accessibility. If macOS requests Input Monitoring, grant that too. You may need to remove and re-add the app after an update, then quit and reopen it.
4. Start a timer or stopwatch. Verify Do Not Disturb in Control Centre and try clicking the menu bar clock. End the session and confirm both are restored. Enable Launch at login if desired.

BEHAVIOUR AND LIMITS
The app uses a Quartz mouse event filter targeting the top-right 200 points of each active display by default. Adjust Clock block width in the app if your clock is wider or nearby icons are blocked. The region may cover adjacent menu bar icons or top-right content when the menu bar is hidden. The event tap is installed only during sessions. Display geometry is refreshed on display changes or a width adjustment, not polled. A timeout triggers at most one automatic recovery per 30 seconds; repeated timeouts or user-disabled taps require Restore clock blocker in the panel. The displayed status reports event tap availability, not proof that every click is blocked. The two-finger trackpad gesture, keyboard access, and other Notification Centre entry points are not blocked. Disable the Notification Centre gesture separately under Trackpad > More Gestures if desired. Existing notifications and widgets remain intact. No notification history is deleted. Do Not Disturb silences calls rather than declining them; system alerts or allowed exceptions may still appear. Shortcuts exit success is not independent verification of Focus status. The app turns DND off on ending a session; it does not restore a previous Focus, so begin with DND off. If the app crashes or is force-quit, mouse blocking stops; DND may remain on until manually disabled or the app resumes. Study time includes sleep. No keyboard shortcut, no server, no API key.

PANEL POSITIONING
The panel is positioned under the status item using its display coordinates, clamped to the visible screen, and scrollable if needed. Clicking outside closes the panel. Display-change handling and click monitors run only while it is open.

ENERGY OPTIMIZATION
- Native AppKit status item and on-demand panel replace the always-observing SwiftUI MenuBarExtra. The SwiftUI panel is released on close.
- No repeating application timers when idle, or during a closed-panel session with menu time disabled. A countdown uses one deadline timer and reconciles after wake or wall-clock changes. An open, active panel updates once per second; elapsed time is derived from timestamps.
- Show minutes in menu bar is OFF by default to minimize redraws. Enable for optional minute-resolution updates (60-second timer with tolerance). Full seconds remain in the open panel.
- Completed-session totals are cached while the panel is open; active time is calculated separately.
- The click filter still receives mouse-button events during active sessions, not mouse movement or keystrokes. No repeated display scanning or tap health polling.
- Study history and settings retain the original bundle identifier and keys.

PERFORMANCE CHECK
After installation, verify v1.5 in the panel. Close the panel, leave Show minutes in menu bar off, and monitor current Energy Impact and CPU in Activity Monitor for 2–3 minutes while idle, then during an active session. The 12 hr Power reading may retain old usage. Test a short timer, stopwatch, clock-click blocking, and restored access on ending. If energy stays high, select Lock-in in Activity Monitor and use Sample Process; save the output for diagnosis. No measured energy reduction is claimed before on-device testing.

Source and installer only: Swift syntax parsed and shell syntax checked on Linux; native macOS compilation, panel positioning, performance, clock blocking, permissions and Focus behaviour are not tested here.

Timer presets: 30 minutes, 1 hour (default), 1.5 hours, 2 hours, 3 hours. Custom duration: 1–720 minutes.
