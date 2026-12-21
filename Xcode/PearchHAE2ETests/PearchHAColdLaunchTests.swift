import AppKit
import XCTest
import os

@MainActor
final class PearchHAColdLaunchTests: XCTestCase {
    private struct Activation: Sendable {
        let timestamp: TimeInterval
        let bundleIdentifier: String
    }

    func testColdStatusClicksAndKeyboardAcrossIndependentLaunches() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["GITHUB_ACTIONS"] == "true",
              environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              environment["PEARCHHA_NATIVE_E2E"] == "1" else {
            throw NSError(domain: "PearchHAE2ETests", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Native UI tests require an explicitly enabled GitHub-hosted macOS runner. Local and self-hosted execution is prohibited."])
        }
        continueAfterFailure = false
        let appPath = try XCTUnwrap(environment["PEARCHHA_E2E_APP_PATH"], "The CI script must supply the built production app path")
        let appURL = URL(fileURLWithPath: appPath).standardizedFileURL
        XCTAssertTrue(appPath.hasPrefix("/"))
        XCTAssertEqual(Bundle(url: appURL)?.bundleIdentifier, "dev.pearchha.app")
        XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: "dev.pearchha.app").isEmpty,
                      "The production app must not be prelaunched by XCTest or another process")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PearchHAE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(NSWorkspace.shared.open(directory))
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        let finderWindow = finder.windows[directory.lastPathComponent]
        XCTAssertTrue(finderWindow.waitForExistence(timeout: 10), "Finder must show the owned empty test folder")
        var ownedApplication: XCUIApplication?
        defer { ownedApplication?.terminate() }

        for session in 1...2 {
            finder.activate()
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.bundleIdentifier, "com.apple.finder")
            let activations = OSAllocatedUnfairLock(initialState: [Activation]())
            let observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { @Sendable notification in
                let identifier = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier ?? "unknown"
                activations.withLock { $0.append(Activation(timestamp: ProcessInfo.processInfo.systemUptime, bundleIdentifier: identifier)) }
            }
            defer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.allowsRunningApplicationSubstitution = false
            let launched = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            XCTAssertEqual(launched.bundleURL?.standardizedFileURL, appURL)
            let app = XCUIApplication(url: appURL)
            ownedApplication = app
            let root = app.descendants(matching: .any).matching(identifier: "pearchha.menuPopover").firstMatch
            let statusItem = app.statusItems.matching(NSPredicate(format: "label == %@", "PearchHA")).firstMatch
            XCTAssertTrue(statusItem.waitForExistence(timeout: 15), "A clean production launch must expose its fallback status item")
            record("Cold session \(session): before first click", app: app, activations: activations)
            XCTAssertFalse(root.exists)
            let coldClick = try statusCoordinate(statusItem, from: finder.menuBars.firstMatch)
            XCTAssertFalse(launched.isActive, "The cold app must remain inactive until the physical status click")
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.bundleIdentifier, "com.apple.finder")
            XCTAssertFalse(activations.withLock { $0.contains { $0.bundleIdentifier == "dev.pearchha.app" } },
                           "Querying the target must not activate it before the cold click")
            // No PearchHA query or interaction occurs between these assertions and this Finder-owned click.
            coldClick.click()
            try await waitUntil("The first cold status click shows the popover", onTimeout: {
                record("Cold session \(session): first click failed", app: app, activations: activations)
            }) { root.exists }
            XCTAssertEqual(root.frame.width, 384, accuracy: 1)
            XCTAssertEqual(root.frame.height, 468, accuracy: 1)
            XCTAssertFalse(root.frame.intersects(statusItem.frame), "The popover must leave its status button clickable")
            record("Cold session \(session): first click opened", app: app, activations: activations)

            // Never activate PearchHA just to deliver input. A native popover can own
            // keyboard focus while Finder remains the active application.
            try statusCoordinate(statusItem, from: inputReference(root: root, finder: finder)).click()
            XCTAssertTrue(root.waitForNonExistence(timeout: 5), "The very next native status click closes the popover")
            record("Cold session \(session): first close", app: app, activations: activations)

            finder.activate()
            XCTAssertFalse(launched.isActive)
            try statusCoordinate(statusItem, from: finder.menuBars.firstMatch).click()
            try await waitUntil("One status click reopens from Finder") { root.exists }
            let finderFrame = finderWindow.frame
            let outsideOrigin = inputReference(root: root, finder: finder).coordinate(withNormalizedOffset: .zero)
            let outsidePoint = outsideOrigin.screenPoint
            let finderTitle = outsideOrigin.withOffset(CGVector(dx: finderFrame.midX - outsidePoint.x,
                                                               dy: finderFrame.minY + 12 - outsidePoint.y))
            finderTitle.click()
            XCTAssertTrue(root.waitForNonExistence(timeout: 5), "An actual Finder title click dismisses the popover")
            XCTAssertFalse(launched.isActive)
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.bundleIdentifier, "com.apple.finder")
            record("Cold session \(session): Finder outside dismissal", app: app, activations: activations)

            try statusCoordinate(statusItem, from: finder.menuBars.firstMatch).click()
            try await waitUntil("One click restores the panel after Finder dismissal") { root.exists }
            inputReference(root: root, finder: finder).typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
            XCTAssertTrue(root.waitForNonExistence(timeout: 5), "Escape reaches and closes the production popover")
            record("Cold session \(session): Escape dismissal", app: app, activations: activations)

            finder.activate()
            XCTAssertFalse(launched.isActive)
            try statusCoordinate(statusItem, from: finder.menuBars.firstMatch).click()
            try await waitUntil("One click reopens after Escape") { root.exists }
            inputReference(root: root, finder: finder).typeKey(",", modifierFlags: .command)
            let settings = app.windows["PearchHA Settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 5), "Cmd+, reaches the production main menu and opens Settings")
            XCTAssertFalse(root.exists, "Settings replaces the outer popover")
            record("Cold session \(session): Cmd+, Settings", app: app, activations: activations)
            settings.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(settings.waitForNonExistence(timeout: 5))

            XCTAssertFalse(launched.isTerminated, "Closing Settings must leave the menu-bar app running")
            XCTAssertNotEqual(app.state, .notRunning)
            app.terminate()
            try await waitUntil("The process terminates before the next independent launch") { launched.isTerminated }
            ownedApplication = nil
            XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: "dev.pearchha.app").isEmpty)
        }
        finder.activate()
        finderWindow.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(finderWindow.waitForNonExistence(timeout: 5))
    }

    func testSignedStoreReviewerLogin() async throws {
        let env = ProcessInfo.processInfo.environment
        let appURL = URL(fileURLWithPath: "/Applications/PearchHA.app", isDirectory: true)
        let bundleID = "berlin.yuna.pearchha"
        let host = "home.nanonative.org"
        let endpoint = try XCTUnwrap(URL(string: "https://\(host)"))
        guard env["RUNNER_ENVIRONMENT"] == "github-hosted",
              let user = env["PEARCHHA_REVIEW_USER"], !user.isEmpty,
              let password = env["PEARCHHA_REVIEW_PASSWORD"], !password.isEmpty,
              Bundle(url: appURL)?.bundleIdentifier == bundleID,
              Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "50765357543",
              NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            XCTFail("The isolated runner must have the exact installed Store package and the demo credentials")
            return
        }
        continueAfterFailure = false
        defer { NSPasteboard.general.clearContents() }

        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.allowsRunningApplicationSubstitution = false
        let running = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        defer { running.terminate() }
        XCTAssertEqual(running.bundleURL?.standardizedFileURL, appURL.standardizedFileURL)
        let app = XCUIApplication(url: appURL)
        let item = app.statusItems.matching(NSPredicate(format: "label == %@", "PearchHA")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 20), "The installed app must reach its native status item")
        print("Reviewer probe: launched")
        try statusCoordinate(item, from: finder.menuBars.firstMatch).click()
        let panel = app.descendants(matching: .any).matching(identifier: "pearchha.menuPopover").firstMatch
        try await waitUntil("First launch must open the native panel from the status item") { panel.exists }
        let reference = running.isActive ? panel : finder.menuBars.firstMatch
        reference.typeKey(",", modifierFlags: .command)
        let settings = app.windows["PearchHA Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings must open from the installed app")
        let connection = settings.buttons["Connection"].firstMatch
        if connection.exists { connection.click() }
        let address = try XCTUnwrap(settings.textFields.allElementsBoundByIndex.first {
            $0.placeholderValue == "Home Assistant URL" || $0.label == "Home Assistant URL"
        }, "Settings must expose the primary Home Assistant address")
        address.click()
        address.typeKey("a", modifierFlags: .command)
        address.typeText(endpoint.absoluteString)
        address.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        print("Reviewer probe: settings")
        let signIn = settings.buttons["Sign in"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), "OAuth sign-in must be available")
        signIn.click()
        print("Reviewer probe: submitted")

        var loginBrowser: XCUIApplication?
        var clickedConsent = false
        let browserID = NSWorkspace.shared.urlForApplication(toOpen: endpoint)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        let allowedBrowsers = Set(["com.apple.Safari", "com.google.Chrome"] + [browserID].compactMap { $0 })
        let deadline = ContinuousClock.now.advanced(by: .seconds(45))
        var observedWebView = false
        var observedPasswordField = false
        while loginBrowser == nil && ContinuousClock.now < deadline {
            let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            let browsers = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
                .filter { allowedBrowsers.contains($0) }
            for id in browsers {
                let browser = XCUIApplication(bundleIdentifier: id)
                let web = browser.webViews.firstMatch
                if web.exists { observedWebView = true }
                if web.exists && web.secureTextFields.firstMatch.exists && web.textFields.firstMatch.exists {
                    observedPasswordField = true
                    if (browser.textFields.allElementsBoundByIndex + browser.comboBoxes.allElementsBoundByIndex)
                        .contains(where: { field in
                            guard let value = field.value as? String else { return false }
                            let url = URL(string: value.contains("://") ? value : "https://\(value)")
                            return url?.scheme == "https" && url?.host == host
                        }) {
                        loginBrowser = browser
                        break
                    }
                }
            }
            if !clickedConsent, let frontID,
               frontID == bundleID || frontID.hasPrefix("com.apple.") || allowedBrowsers.contains(frontID) {
                let foreground = XCUIApplication(bundleIdentifier: frontID)
                let consent = foreground.sheets.buttons["Continue"].firstMatch
                let alerts = foreground.buttons["Continue"].firstMatch
                if consent.exists {
                    consent.click()
                    clickedConsent = true
                } else if alerts.exists && !foreground.webViews.firstMatch.exists {
                    alerts.click()
                    clickedConsent = true
                }
            }
            if loginBrowser == nil { try await Task.sleep(for: .milliseconds(500)) }
        }
        guard let browser = loginBrowser else {
            print("Reviewer probe: failed \(observedPasswordField ? "browser origin" : observedWebView ? "browser login form" : "browser web view")")
            XCTFail("Could not observe the secure Home Assistant login form at the expected browser origin")
            return
        }
        print("Reviewer probe: browser ready")
        let web = browser.webViews.firstMatch
        let userField = web.textFields.firstMatch
        let passwordField = web.secureTextFields.firstMatch
        userField.click()
        NSPasteboard.general.clearContents()
        XCTAssertTrue(NSPasteboard.general.setString(user, forType: .string))
        userField.typeKey("v", modifierFlags: .command)
        passwordField.click()
        NSPasteboard.general.clearContents()
        XCTAssertTrue(NSPasteboard.general.setString(password, forType: .string))
        passwordField.typeKey("v", modifierFlags: .command)
        NSPasteboard.general.clearContents()
        let submit = web.buttons.matching(NSPredicate(format: "label IN[c] %@", ["Log in", "Sign in", "Next"])).firstMatch
        if submit.exists { submit.click() } else { passwordField.typeKey(XCUIKeyboardKey.return, modifierFlags: []) }
        print("Reviewer probe: credentials entered")

        let signOut = settings.buttons["Sign out"].firstMatch
        let connected = settings.descendants(matching: .any).matching(identifier: "Connected to \(host)").firstMatch
        guard signOut.waitForExistence(timeout: 50), connected.waitForExistence(timeout: 10) else {
            print("Reviewer probe: failed callback or discovery")
            XCTFail("The OAuth callback must return to the installed app and connect to the demo")
            return
        }
        print("Reviewer probe: connected")
        settings.buttons["Entities"].firstMatch.click()
        let room = settings.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", "Filter room: ", "Filter room: All rooms")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 15), "The connected app must display a discovered remote room")
        print("Reviewer probe: entities visible")
        settings.buttons["Connection"].firstMatch.click()
        signOut.click()
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), "Sign-out must return the runner app to the login form")
        print("Reviewer probe: signed out")
    }

    private func statusCoordinate(_ statusItem: XCUIElement, from reference: XCUIElement) throws -> XCUICoordinate {
        XCTAssertTrue(reference.exists)
        let frame = statusItem.frame
        XCTAssertTrue(frame.width > 0 && frame.height > 0 && !frame.isInfinite && !frame.isNull,
                      "The native status item must have an observed screen frame")
        let origin = reference.coordinate(withNormalizedOffset: .zero)
        let originPoint = origin.screenPoint
        let click = origin.withOffset(CGVector(dx: frame.midX - originPoint.x, dy: frame.midY - originPoint.y))
        XCTAssertEqual(click.screenPoint.x, frame.midX, accuracy: 0.5)
        XCTAssertEqual(click.screenPoint.y, frame.midY, accuracy: 0.5)
        let currentFrame = statusItem.frame
        XCTAssertTrue(currentFrame.insetBy(dx: 1, dy: 1).contains(click.screenPoint),
                      "The status item moved while resolving its click target: point=\(click.screenPoint), frame=\(currentFrame)")
        return click
    }

    private func inputReference(root: XCUIElement, finder: XCUIApplication) -> XCUIElement {
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if frontmost == "dev.pearchha.app" { return root }
        XCTAssertEqual(frontmost, "com.apple.finder", "Input must use the already-active application")
        return finder.menuBars.firstMatch
    }

    private func waitUntil(_ description: String, onTimeout: () -> Void = {}, condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !condition() {
            guard ContinuousClock.now < deadline else {
                onTimeout()
                XCTFail(description)
                throw NSError(domain: "PearchHAE2ETests", code: 2, userInfo: [NSLocalizedDescriptionKey: description])
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func record(_ title: String, app: XCUIApplication, activations: OSAllocatedUnfairLock<[Activation]>) {
        XCTContext.runActivity(named: title) { activity in
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.lifetime = .keepAlways
            activity.add(screenshot)
            let trace = activations.withLock { values in
                values.map { "\($0.timestamp): \($0.bundleIdentifier)" }.joined(separator: "\n")
            }
            let state = XCTAttachment(string: "frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")\n\(trace)\n\(app.debugDescription)")
            state.lifetime = .keepAlways
            activity.add(state)
        }
    }
}
