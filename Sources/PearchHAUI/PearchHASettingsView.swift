import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PearchHACore
import PearchHASupport


/// Native settings with a stable entity list and a separate, adaptive inspector.
public struct PearchHASettingsView: View {
    /// Selectable sections of the Settings window, shown in the sidebar rail in
    /// declaration order.
    public enum Tab: Hashable, Sendable, CaseIterable {
        case general
        case connection
        case entities
        case appearance
        case diagnostics
        case privacy
        case about

        /// The sidebar rail label.
        var title: String {
            switch self {
            case .general: String(localized: "General")
            case .connection: String(localized: "Connection")
            case .entities: String(localized: "Entities")
            case .appearance: String(localized: "Appearance")
            case .diagnostics: String(localized: "Diagnostics")
            case .privacy: String(localized: "Privacy")
            case .about: String(localized: "About")
            }
        }

        /// The sidebar rail SF Symbol.
        var systemImage: String {
            switch self {
            case .general: "gearshape"
            case .connection: "network"
            case .entities: "square.grid.2x2"
            case .appearance: "paintbrush"
            case .diagnostics: "stethoscope"
            case .privacy: "lock"
            case .about: "info.circle"
            }
        }
    }

    private let model: PearchHAPanelModel
    @StateObject private var viewState: PearchHASettingsViewState
    private let accessibilityPreferencesOverride: PearchHAAccessibilityPreferences?
    private let displayPreferencesProvider: () -> PearchHADisplayPreferences
    private let displayPreferencesSink: (PearchHADisplayPreferences) -> Void
    private let launchAtLoginProvider: () -> Bool
    private let launchAtLoginSink: (Bool) -> Bool
    @State private var draggedSelectionItem: SelectionDragItem?
    @State private var selectedTab: Tab
    /// The single entity whose inspector is open in the Entities tab, or `nil`
    /// when no entity is selected for inspection.
    @State private var inspectedEntityID: EntityID?
    @State private var selectedRoomID: String = ""
    @State private var entityDomain: String = ""
    @State private var entityScope: String = "all"
    /// A one-shot scroll target consumed when Settings was opened for a
    /// specific entity from outside the Entities tab. Once revealed, the list
    /// stays under the user's control instead of snapping back on later view
    /// updates or manual scrolling.
    @State private var pendingRevealEntityID: EntityID?
    /// Rooms expanded by the user. Search and inspection temporarily reveal
    /// matching rooms without changing this selection.
    @State private var expandedRooms: Set<String> = []
    @State private var displayPreferences: PearchHADisplayPreferences
    @State private var pendingDisplayPreferencesSave: Task<Void, Never>?
    /// View-local echo of the Entities search field; pushed to the model after
    /// a short debounce so typing never rebuilds the whole app state per key.
    @State private var entitySearchText: String = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var averagePickerEntityID: EntityID?
    @State private var averagePickerSearchText: String = ""
    @State private var launchAtLogin: Bool
    @State private var launchAtLoginPermissionDenied = false
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the Settings window content.
    ///
    /// - Parameters:
    ///   - model: The shared panel model driving every binding and persistence
    ///     side effect.
    ///   - accessibilityPreferencesOverride: Optional fixed accessibility
    ///     preferences. When `nil`, preferences are read from the environment.
    ///   - initialTab: The tab shown when the window first appears.
    ///   - initiallyExpandedEntityIDs: Entity rows in the Entities tab whose
    ///     per-entity configuration should be disclosed (expanded) on first
    ///     render. Defaults to empty, so every row starts collapsed. Used by
    ///     snapshot and test render paths to reveal the configuration controls
    ///     of the entity under inspection.
    public init(
        model: PearchHAPanelModel,
        accessibilityPreferencesOverride: PearchHAAccessibilityPreferences? = nil,
        initialTab: Tab = .connection,
        initiallyExpandedEntityIDs: Set<EntityID> = [],
        displayPreferencesProvider: @escaping () -> PearchHADisplayPreferences = { .defaults },
        displayPreferencesSink: @escaping (PearchHADisplayPreferences) -> Void = { _ in },
        launchAtLoginProvider: @escaping () -> Bool = { false },
        launchAtLoginSink: @escaping (Bool) -> Bool = { _ in false }
    ) {
        self.model = model
        _viewState = StateObject(wrappedValue: PearchHASettingsViewState(model: model))
        self.accessibilityPreferencesOverride = accessibilityPreferencesOverride
        self.displayPreferencesProvider = displayPreferencesProvider
        self.displayPreferencesSink = displayPreferencesSink
        self.launchAtLoginProvider = launchAtLoginProvider
        self.launchAtLoginSink = launchAtLoginSink
        _selectedTab = State(initialValue: initialTab)
        // Only one entity inspector is open at a time; seed it from the first
        // requested expansion (used by snapshot/test render paths).
        let initiallyInspectedEntityID = initiallyExpandedEntityIDs.first
        _inspectedEntityID = State(initialValue: initiallyInspectedEntityID)
        _pendingRevealEntityID = State(initialValue: initiallyInspectedEntityID)
        _displayPreferences = State(initialValue: displayPreferencesProvider())
        _launchAtLogin = State(initialValue: launchAtLoginProvider())
    }

    private var snapshot: PearchHAPanelSnapshot {
        viewState.snapshot
    }

    private var settingsTree: [SelectableRoom] {
        viewState.settingsSelectionTree.compactMap { room in
            guard selectedRoomID.isEmpty || room.id.rawValue == selectedRoomID else { return nil }
            let entities = room.entities.filter { item in
                (entityDomain.isEmpty || item.entity.id.domain == entityDomain)
                    && (entityScope != "selected" || item.isSelected)
                    && (entityScope != "controllable" || PearchHAEntityControlField.controlHelp(for: item.entity) != nil)
            }
            return entities.isEmpty ? nil : SelectableRoom(id: room.id, name: room.name, entities: entities)
        }
    }

    private var oauthState: PearchHAOAuthSignInState {
        viewState.oauthSignInState
    }

    private var releaseState: PearchHAReleaseUpdateState {
        viewState.releaseUpdateState
    }

    private var retryState: PearchHARetryBackoffState {
        viewState.retryBackoffState
    }

    private var diagnosticsEvents: [PearchHADiagnosticEvent] {
        viewState.diagnosticEvents
    }

    public var body: some View {
        let accessibility = PearchHAPanelView.rootAccessibilityPresentation(
            snapshot: snapshot,
            preferences: accessibilityPreferences
        )
        return HStack(spacing: 0) {
            sidebarRail
            Rectangle()
                .fill(palette.separatorSubtle)
                .frame(width: 1)
                .accessibilityHidden(true)
            detailContent(for: selectedTab)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(palette.surfaceRoot.ignoresSafeArea())
        }
        .environment(\.dashboardPalette, palette)
        .pearchHAFont(.body)
        .environment(\.pearchHATextSize, displayPreferences.textSize)
        .frame(minWidth: 660, minHeight: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(palette.accentPrimary)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibility.label)
        .transaction { transaction in
            if accessibility.motionPolicy == .reduced {
                transaction.animation = nil
            }
        }
        .onAppear {
            viewState.setActiveTab(selectedTab)
            model.setLocalSensorsVisibleInSettings(selectedTab == .entities && selectedRoomID == LocalMacSensor.roomID.rawValue)
        }
        .onChange(of: selectedTab) { tab in
            viewState.setActiveTab(tab)
            model.setLocalSensorsVisibleInSettings(tab == .entities && selectedRoomID == LocalMacSensor.roomID.rawValue)
        }
        .onChange(of: selectedRoomID) { roomID in
            model.setLocalSensorsVisibleInSettings(selectedTab == .entities && roomID == LocalMacSensor.roomID.rawValue)
        }
        .onDisappear {
            model.setLocalSensorsVisibleInSettings(false)
            flushPendingDisplayPreferencesSave()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            model.beginTransientUITracking()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            model.endTransientUITracking()
        }
    }

    /// The deterministic left sidebar rail: a fixed-width vertical stack of one
    /// selectable row per ``Tab`` case, in declaration order. Unlike
    /// `NavigationSplitView`, this plain `HStack` rail always renders and never
    /// auto-collapses when the Settings window is resized. Each row is a focusable
    /// `Button` carrying a spoken accessibility name; the selected row is
    /// highlighted with the palette accent (filled rounded background, accent
    /// text) and marked with the selected trait. The rail sits on the palette's
    /// elevated surface so it reads as a rail in both light and dark.
    private var sidebarRail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    sidebarRow(tab)
                }
                if selectedTab == .entities {
                    Divider().padding(.vertical, 10)
                    if let localRoom = snapshot.availableRooms.first(where: { $0.id == LocalMacSensor.roomID }) {
                        roomFilterButton(localRoom.name, id: localRoom.id.rawValue)
                        Divider().padding(.vertical, 6)
                    }
                    Text("Rooms").pearchHAFont(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                    roomFilterButton("All rooms", id: "")
                    ForEach(snapshot.availableRooms.filter { $0.id != LocalMacSensor.roomID }, id: \.id) { room in
                        roomFilterButton(room.name, id: room.id.rawValue)
                    }
                }
            }
            .padding(.horizontal, PearchHASpacing.sm)
            .padding(.vertical, PearchHASpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 198 + 42 * (displayPreferences.textSize.scale - 1))
        .frame(maxHeight: .infinity)
        .background(railBackground.ignoresSafeArea())
        .accessibilityLabel("Settings sections")
    }

    private func roomFilterButton(_ title: String, id: String) -> some View {
        Button {
            selectedRoomID = id
            inspectedEntityID = nil
        } label: {
            HStack {
                if id == LocalMacSensor.roomID.rawValue {
                    Image(systemName: "laptopcomputer").accessibilityHidden(true)
                }
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if selectedRoomID == id { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(id == LocalMacSensor.roomID.rawValue ? title : "Filter room: \(title)")
        .accessibilityAddTraits(selectedRoomID == id ? [.isSelected] : [])
    }

    /// A single selectable rail row: SF Symbol + label in a full-width tappable
    /// `Button`. The selected row fills with the accent and uses accent text;
    /// unselected rows use secondary text.
    private func sidebarRow(_ tab: Tab) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: PearchHASpacing.sm) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 20, alignment: .center)
                    .foregroundStyle(isSelected ? palette.accentPrimary : palette.textSecondary)
                Text(tab.title)
                    .pearchHAFont(size: 13, weight: isSelected ? .semibold : .regular)
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PearchHASpacing.sm)
            .padding(.vertical, PearchHASpacing.sm - 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: PearchHACornerRadius.control, style: .continuous)
                    .fill(isSelected ? palette.surfaceControlActive : Color.clear)
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(isSelected ? palette.accentPrimary : Color.clear)
                    .frame(width: 3, height: 16)
                    .offset(x: -PearchHASpacing.xs)
            }
            .contentShape(RoundedRectangle(cornerRadius: PearchHACornerRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    /// The rail's surface fill, resolved against the current appearance so it
    /// reads as a distinct rail that matches the dashboard panel in light/dark.
    private var railBackground: Color {
        palette.surfaceRoot
    }

    /// Routes a section to its detail content.
    @ViewBuilder
    private func detailContent(for tab: Tab) -> some View {
        switch tab {
        case .general: generalTab
        case .connection: connectionTab
        case .entities: entitiesTab
        case .appearance: appearanceTab
        case .diagnostics: diagnosticsTab
        case .privacy: privacyTab
        case .about: aboutTab
        }
    }

    private var palette: PearchHATheme.DashboardPalette {
        PearchHATheme.Dashboard.palette(colorScheme, increasedContrast: accessibilityPreferences.contrastPolicy == .increased)
    }

    private var accessibilityPreferences: PearchHAAccessibilityPreferences {
        if let accessibilityPreferencesOverride {
            return accessibilityPreferencesOverride
        }
        return PearchHAAccessibilityPreferences(
            reduceMotion: accessibilityReduceMotion,
            increaseContrast: colorSchemeContrast == .increased
        )
    }

    private var connectionTab: some View {
        settingsPage(title: String(localized: "Connection"), systemImage: Tab.connection.systemImage) {
            settingsCard {
                settingsSection(title: String(localized: "Addresses & access"), systemImage: "network") {
                    PearchHAConnectionFormFields(
                        model: model,
                        snapshot: snapshot,
                        oauthSignInState: oauthState
                    )
                        .textFieldStyle(.roundedBorder)
                    settingsControlRow("Last update") {
                        Text(snapshot.lastUpdateDescription)
                            .pearchHAFont(size: 13, weight: .regular, monospacedDigits: true)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// A page scaffold shared by every section: a leading-aligned scroll view
    /// hosting a section title and a vertical stack of grouped cards on the
    /// window background, with consistent design-token insets.
    @ViewBuilder
    private func settingsPage<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: PearchHASpacing.md + 2) {
                Text(title)
                    .pearchHAFont(size: 19, weight: .semibold)
                    .foregroundStyle(palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                content()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, PearchHASpacing.lg)
            .padding(.horizontal, PearchHASpacing.lg + 2)
        }
        .toggleStyle(PearchHASwitchToggleStyle())
        .tint(palette.accentPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// A grouped settings card styled with the dashboard palette: an elevated
    /// surface fill with a subtle hairline border and consistent interior
    /// padding, so settings share the dashboard's panel language and no raw
    /// ungrouped form rows are drawn anywhere.
    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        PearchHACard(cornerRadius: PearchHACornerRadius.card) {
            VStack(alignment: .leading, spacing: PearchHASpacing.md) {
                content()
            }
            .padding(PearchHASpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: General

    /// General settings: the genuinely-global preferences that do not belong to a
    /// more specific section. Appearance (theme/accent) lives in the Appearance
    /// section, so it is intentionally not duplicated here.
    private var generalTab: some View {
        settingsPage(title: String(localized: "General"), systemImage: Tab.general.systemImage) {
            settingsCard {
                settingsSection(title: String(localized: "Startup"), systemImage: "power") {
                    VStack(alignment: .leading, spacing: PearchHASpacing.sm - 2) {
                        Toggle("Launch at login", isOn: launchAtLoginBinding)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Launch PearchHA at login")
                        Text("Start PearchHA automatically when you sign in to this Mac.")
                            .pearchHAFont(size: 11, weight: .regular)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if launchAtLoginPermissionDenied {
                            PearchHAPermissionState(
                                title: String(localized: "Couldn't enable launch at login"),
                                message: String(localized: "Open System Settings > General > Login Items and allow PearchHA.")
                            )
                        }
                    }
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Keyboard"), systemImage: "keyboard") {
                    VStack(alignment: .leading, spacing: PearchHASpacing.sm) {
                        shortcutRow(label: "Open settings", keys: "⌘ ,")
                        settingsSectionDivider
                        shortcutRow(label: "Quit PearchHA", keys: "⌘ Q")
                        Text("These shortcuts are built in and cannot be changed.")
                            .pearchHAFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// A read-only row pairing a shortcut description with its key combination,
    /// shown as a calm keycap so it reads as a fact rather than an editable
    /// control (no editable shortcut binding exists today).
    private func shortcutRow(label: String, keys: String) -> some View {
        return HStack(spacing: PearchHASpacing.sm) {
            Text(label)
                .foregroundStyle(palette.textPrimary)
            Spacer(minLength: 8)
            Text(keys)
                .pearchHAFont(size: 12, weight: .semibold, design: .rounded)
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.surfaceControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.borderSubtle, lineWidth: 1)
                )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), shortcut \(keys)")
    }

    // MARK: Appearance

    /// Appearance: the live preview plus the theme/accent controls, which share
    /// their bindings (and persistence) with the General section, and a reset to
    /// the shipped display-preference defaults.
    private var appearanceTab: some View {
        settingsPage(title: String(localized: "Appearance"), systemImage: Tab.appearance.systemImage) {
            settingsCard {
                settingsSection(title: String(localized: "Theme & accent"), systemImage: "paintbrush") {
                    VStack(alignment: .leading, spacing: 10) {
                        settingsControlRow("Text size") {
                            Picker("Text size", selection: Binding(
                                get: { displayPreferences.textSize },
                                set: { updateDisplayPreferences(displayPreferences.with(textSize: $0)) }
                            )) {
                                ForEach(PearchHATextSize.allCases, id: \.rawValue) { size in
                                    Text(size.displayName).tag(size)
                                }
                            }
                            .pearchHAAdaptivePicker(displayPreferences.textSize.displayName)
                            .labelsHidden()
                            .accessibilityLabel("Text size")
                        }
                        settingsControlRow("Theme") {
                            themeModePicker
                        }
                        settingsControlRow("Accent") {
                            accentMenuPicker
                        }
                        accentSwatchPreview
                    }
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Preview"), systemImage: "eye") {
                    VStack(alignment: .leading, spacing: PearchHASpacing.md) {
                        PearchHAAppearancePreview(preferences: displayPreferences)
                        appearanceDashboardSample
                    }
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Menu bar"), systemImage: "menubar.rectangle") {
                    VStack(alignment: .leading, spacing: 10) {
                        settingsControlRow("Style") {
                            Picker("Menu bar style", selection: menuBarAppearanceBinding) {
                                ForEach(PearchHAMenuBarAppearance.allCases, id: \.rawValue) { appearance in
                                    Text(appearance.displayName).tag(appearance)
                                }
                            }
                            .pearchHAAdaptivePicker(displayPreferences.menuBarAppearance.displayName, segmented: true)
                            .labelsHidden()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Global menu bar style")
                        }
                        Text("The default look for menu-bar values. Individual values can override this in Entities.")
                            .pearchHAFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Toggle("Keep a stable width", isOn: stableMenuBarWidthBinding)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Keep a stable menu bar width")
                        Text("Uses monospaced digits so the value does not shift as it changes.")
                            .pearchHAFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Dashboard"), systemImage: "rectangle.grid.1x2") {
                    VStack(alignment: .leading, spacing: PearchHASpacing.sm + 2) {
                        settingsControlRow("Row density") {
                            Picker("Row density", selection: rowDensityBinding) {
                                ForEach(PearchHADashboardRowDensity.allCases, id: \.rawValue) { density in
                                    Text(density.displayName).tag(density)
                                }
                            }
                            .pearchHAAdaptivePicker(displayPreferences.dashboardRowDensity.displayName, segmented: true)
                            .labelsHidden()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Dashboard row density")
                        }
                        settingsControlRow("Default history range") {
                            Picker("Default history range", selection: defaultHistoryRangeBinding) {
                                ForEach(HistoryRange.uiSelectable, id: \.rawValue) { range in
                                    Text(range.displayName).tag(range)
                                }
                            }
                            .pearchHAAdaptivePicker(displayPreferences.defaultHistoryRange.displayName, segmented: true)
                            .labelsHidden()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Default history range")
                        }
                        Text("Used when opening history unless a value has its own range. Inline previews always show the day.")
                            .pearchHAFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        settingsControlRow("Rows per room") {
                            SettingsIntegerField(
                                placeholder: "6",
                                value: displayPreferences.dashboardRoomRowLimit,
                                onCommit: { limit in
                                    updateDisplayPreferences(displayPreferences.with(dashboardRoomRowLimit: limit))
                                }
                            )
                            .frame(width: 56 * displayPreferences.textSize.scale)
                            .accessibilityLabel("Rows shown per room before the more affordance")
                        }
                        Text("Rows shown per room before \u{201C}x more\u{201D}. A negative number shows every row.")
                            .pearchHAFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Toggle("Show updated timestamp in the footer", isOn: footerTimestampBinding)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Show the dashboard footer updated timestamp")
                    }
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Reset"), systemImage: "arrow.counterclockwise") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Restore the display preferences (menu-bar appearance, theme, and accent) to their defaults. Your connection and entities are not changed.")
                            .pearchHAFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            updateDisplayPreferences(.defaults)
                        } label: {
                            Label("Reset display preferences", systemImage: "arrow.counterclockwise")
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(PearchHAIconButtonStyle())
                        .disabled(displayPreferences == .defaults)
                        .help("Reset menu-bar appearance, theme, and accent to defaults")
                        .accessibilityLabel("Reset display preferences to defaults")
                    }
                }
            }
        }
    }

    /// A sample dashboard telemetry row rendered on the dashboard surface using
    /// the currently-chosen accent and density, so the Appearance preview shows
    /// both a menu-bar item (from ``PearchHAAppearancePreview``) and a real
    /// dashboard row reflecting the live theme/accent.
    private var appearanceDashboardSample: some View {
        let accent = color(for: displayPreferences.accentColor)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Dashboard row")
                .pearchHAFont(size: 11, weight: .semibold)
                .foregroundStyle(palette.textTertiary)
            TelemetryRow(
                icon: "thermometer.medium",
                iconActive: true,
                label: "Living room",
                subtitle: String(localized: "Temperature"),
                preview: {
                    MicroMeter(fraction: 0.62, color: accent, trackColor: palette.meterTrack)
                        .frame(width: 54, height: 6)
                },
                value: {
                    Text("21.4°")
                        .pearchHAFont(size: 13, weight: .regular, monospacedDigits: true)
                        .foregroundStyle(palette.textPrimary)
                },
                control: { EmptyView() }
            )
            .background(
                RoundedRectangle(cornerRadius: PearchHACornerRadius.control, style: .continuous)
                    .fill(palette.surfaceRoot)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PearchHACornerRadius.control, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
            .environment(\.dashboardPalette, palette)
            .environment(\.dashboardRowDensity, displayPreferences.dashboardRowDensity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sample dashboard row, Living room temperature 21.4 degrees")
        }
    }

    private var themeModePicker: some View {
        Picker("Theme", selection: themeModeBinding) {
            ForEach(PearchHAThemeMode.allCases, id: \.rawValue) { mode in
                Text(mode.displayName).tag(mode)
            }
        }
        .pearchHAAdaptivePicker(displayPreferences.themeMode.displayName, segmented: true)
        .labelsHidden()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Theme")
    }

    private var accentMenuPicker: some View {
        Picker("Accent", selection: accentSwatchBinding) {
            ForEach(PearchHAAccentColor.swatches) { swatch in
                Text(swatch.name).tag(swatch.id)
            }
        }
        .pearchHAAdaptivePicker(PearchHAAccentColor.swatches.first { $0.color == displayPreferences.accentColor }?.name ?? "Custom")
        .labelsHidden()
        .frame(width: 160 * displayPreferences.textSize.scale)
        .pearchHACompactControl()
        .accessibilityLabel("Accent color")
    }

    private var accentSwatchPreview: some View {
        HStack(spacing: 8) {
            ForEach(PearchHAAccentColor.swatches) { swatch in
                let isSelected = displayPreferences.accentColor == swatch.color
                Button {
                    updateDisplayPreferences(displayPreferences.with(accentColor: swatch.color))
                } label: {
                    Circle()
                        .fill(color(for: swatch.color))
                        .frame(width: 18, height: 18)
                        .overlay(
                            Circle().strokeBorder(
                                isSelected ? Color.primary.opacity(0.75) : Color.primary.opacity(0.12),
                                lineWidth: isSelected ? 2 : 1
                            )
                        )
                }
                .buttonStyle(.plain)
                .help(swatch.name)
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func color(for accent: PearchHAAccentColor) -> Color {
        Color(.sRGB, red: accent.red, green: accent.green, blue: accent.blue, opacity: accent.alpha)
    }

    // MARK: Diagnostics

    /// Diagnostics: real connection status, entity health (the warning count and
    /// a deduped, capped list of affected entities), the last-updated timestamp
    /// with a manual refresh action, and the read-only history-cache
    /// reference. All values come from the live snapshot; nothing is fabricated.
    /// This is the only place a manual refresh lives.
    private var diagnosticsTab: some View {
        let health = entityHealth
        return settingsPage(title: String(localized: "Diagnostics"), systemImage: Tab.diagnostics.systemImage) {
            settingsCard {
                settingsSection(title: String(localized: "Connection"), systemImage: "antenna.radiowaves.left.and.right") {
                    diagnosticsConnectionContent
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Retry & backoff"), systemImage: "arrow.triangle.2.circlepath") {
                    diagnosticsRetryContent
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Traffic"), systemImage: "arrow.up.arrow.down") {
                    diagnosticsTrafficContent
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Recent issues"), systemImage: "list.bullet.rectangle") {
                    diagnosticsRecentIssuesContent
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Entity health"), systemImage: "heart.text.square") {
                    diagnosticsHealthContent(health)
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Updates"), systemImage: "clock.arrow.circlepath") {
                    diagnosticsUpdatesContent
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "History sync"), systemImage: "chart.line.uptrend.xyaxis") {
                    diagnosticsHistorySyncContent
                }
            }
        }
    }

    /// The connection diagnostic: a status pill carrying its own text plus the
    /// last error message when the snapshot reports one.
    private var diagnosticsConnectionContent: some View {
        let status = connectionDiagnostic
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusPill(
                    status.label,
                    systemImage: status.systemImage,
                    color: status.color,
                    accessibilityLabel: "Connection \(status.label)"
                )
                Spacer(minLength: 0)
            }
            if let detail = model.snapshot.failureDescription {
                PearchHAErrorState(
                    title: String(localized: "Last error"),
                    message: detail,
                    style: .inline,
                    accessibilityPrefix: "Connection error"
                )
            } else {
                Text(status.detail)
                    .pearchHAFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The traffic diagnostic: how many requests PearchHA sent to Home
    /// Assistant within the last minute (REST calls, WebSocket connects, and
    /// service calls). No secret.
    private var diagnosticsTrafficContent: some View {
        let rpm = model.requestsPerMinute()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusPill(
                    "\(rpm) req/min",
                    systemImage: "arrow.up.arrow.down",
                    color: palette.accentPrimary,
                    accessibilityLabel: "\(rpm) requests per minute"
                )
                Spacer(minLength: 0)
            }
            Text("Requests sent to Home Assistant in the last minute: connection checks, history fetches, live-update connects, and actions.")
                .pearchHAFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The retry/backoff diagnostic: a single calm line derived from the live
    /// connection state and the periodic-refresh backoff posture. No secret.
    private var diagnosticsRetryContent: some View {
        let state = retryState
        let isHealthy: Bool = {
            switch state {
            case .connected: return true
            case .connecting, .reconnecting, .backingOff, .disconnected: return false
            }
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusPill(
                    state.summary,
                    systemImage: isHealthy ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath",
                    color: isHealthy ? PearchHATheme.ok : PearchHATheme.warn,
                    accessibilityLabel: "Retry state: \(state.summary)"
                )
                Spacer(minLength: 0)
            }
            Text("Background refresh backs off automatically after repeated failures and resumes once the connection recovers.")
                .pearchHAFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The recent-issues diagnostic: the deduped diagnostic ring buffer, newest
    /// first, capped to a sensible visible number with the remainder summarized,
    /// plus a "Clear diagnostics" action. A calm empty state when nothing is
    /// recorded. Messages come straight from the sanitized event log; no secret
    /// is ever shown.
    @ViewBuilder
    private var diagnosticsRecentIssuesContent: some View {
        let events = diagnosticsEvents
        let visibleCap = 8
        if events.isEmpty {
            PearchHAStateView(
                systemImage: "checkmark.seal",
                symbolTint: PearchHATheme.ok,
                title: String(localized: "No recent issues"),
                message: String(localized: "Connection problems, reconnects, and recoveries will appear here."),
                emphasis: .inline
            )
        } else {
            let visible = Array(events.prefix(visibleCap))
            let hidden = events.count - visible.count
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, event in
                        diagnosticEventRow(event)
                        if index < visible.count - 1 {
                            Divider().accessibilityHidden(true)
                        }
                    }
                }
                if hidden > 0 {
                    Text("and \(hidden) more \(hidden == 1 ? "event" : "events")")
                        .pearchHAFont(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Spacer(minLength: 0)
                    Button {
                        model.clearDiagnostics()
                    } label: {
                        Label("Clear diagnostics", systemImage: "trash")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(PearchHAIconButtonStyle())
                    .help("Remove all recorded diagnostic events")
                    .accessibilityLabel("Clear diagnostics")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A single recorded diagnostic event row: kind icon + message + relative age,
    /// with a "×N" badge when the event was deduplicated more than once.
    private func diagnosticEventRow(_ event: PearchHADiagnosticEvent) -> some View {
        let tint: Color = {
            switch event.kind {
            case .recovered: return PearchHATheme.ok
            case .reconnecting, .liveUpdatesInterrupted: return PearchHATheme.warn
            case .connectionFailed, .refreshFailed: return PearchHATheme.critical
            }
        }()
        let countSuffix = event.count > 1 ? " ×\(event.count)" : ""
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: event.kind.systemImage)
                .pearchHAFont(.caption)
                .foregroundStyle(tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(event.message)
                .pearchHAFont(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if event.count > 1 {
                Text("×\(event.count)")
                    .pearchHAFont(size: 11, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            Text(model.relativeAgeDescription(for: event))
                .pearchHAFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(event.message)\(countSuffix), \(model.relativeAgeDescription(for: event))")
    }

    /// The entity-health diagnostic: the warning count and a deduped, capped
    /// summary of affected entities, or a calm "all healthy" / "no values" state.
    @ViewBuilder
    private func diagnosticsHealthContent(_ health: EntityHealthReport) -> some View {
        if health.totalVisible == 0 {
            PearchHAStateView(
                systemImage: "tray",
                title: String(localized: "No values yet"),
                message: String(localized: "Connect and select some values to see their health here."),
                emphasis: .inline
            )
        } else if health.warningCount == 0 {
            PearchHAStateView(
                systemImage: "checkmark.seal",
                symbolTint: PearchHATheme.ok,
                title: String(localized: "All values healthy"),
                message: "\(health.totalVisible) visible \(health.totalVisible == 1 ? "value is" : "values are") reporting normally.",
                emphasis: .inline
            )
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StatusPill(
                        health.warningCount == 1 ? "1 needs attention" : "\(health.warningCount) need attention",
                        systemImage: "exclamationmark.triangle.fill",
                        color: PearchHATheme.warn,
                        accessibilityLabel: "\(health.warningCount) of \(health.totalVisible) values need attention"
                    )
                    Spacer(minLength: 0)
                }
                VStack(spacing: 0) {
                    ForEach(Array(health.visibleGroups.enumerated()), id: \.offset) { index, group in
                        HStack(spacing: 8) {
                            Image(systemName: group.systemImage)
                                .pearchHAFont(.caption)
                                .foregroundStyle(PearchHATheme.warn)
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            Text(group.label)
                                .pearchHAFont(.callout)
                            Spacer(minLength: 8)
                            Text("\(group.count)")
                                .pearchHAFont(size: 13, weight: .regular, monospacedDigits: true)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(group.label), \(group.count)")
                        if index < health.visibleGroups.count - 1 {
                            Divider().accessibilityHidden(true)
                        }
                    }
                }
                if health.hiddenCount > 0 {
                    Text("and \(health.hiddenCount) more")
                        .pearchHAFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The updates diagnostic: the last-updated description plus the refresh
    /// cadence controls. Refresh is otherwise automatic (timed sync and,
    /// optionally, live WebSocket push while the panel is open).
    private var diagnosticsUpdatesContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            settingsControlRow("Last updated") {
                Text(snapshot.lastUpdateDescription)
                    .pearchHAFont(size: 13, weight: .regular, monospacedDigits: true)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            settingsControlRow("Live updates") {
                Toggle("", isOn: liveUpdatesEnabledBinding)
                    .labelsHidden()
            }
            diagnosticsRefreshSlider(
                title: String(localized: "Menu Bar Refresh"),
                value: displayPreferences.menuBarRefreshInterval.displayName,
                binding: menuBarRefreshIntervalIndexBinding
            )
            diagnosticsRefreshSlider(
                title: String(localized: "Data Sync"),
                value: displayPreferences.dataSyncInterval.displayName,
                binding: dataSyncIntervalIndexBinding
            )
            diagnosticsRefreshSlider(
                title: String(localized: "History Detail Refresh"),
                value: displayPreferences.historyDetailRefreshInterval.displayName,
                binding: historyDetailRefreshIntervalIndexBinding
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var diagnosticsHistorySyncContent: some View {
        let cacheEntries = model.historyCacheEntryCount()
        let cacheSamples = model.historyCacheSampleCount()
        let cacheCapacity = model.historyCacheCapacity()
        return VStack(alignment: .leading, spacing: 6) {
            settingsControlRow("Cache size") {
                Text("\(cacheEntries) series · \(cacheSamples) samples · cap \(cacheCapacity)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            settingsControlRow("Policy") {
                Text("day on sync · week/month TTL 24h")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func diagnosticsRefreshSlider(
        title: String,
        value: String,
        binding: Binding<Double>
    ) -> some View {
        settingsControlRow(title) {
            Text(value)
                .pearchHAFont(size: 13, weight: .regular, monospacedDigits: true)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        Slider(
            value: binding,
            in: 0...Double(Self.refreshIntervalOptions.count - 1),
            step: 1
        )
        HStack {
            Text(Self.refreshIntervalOptions.first?.displayName ?? "1s")
            Spacer(minLength: 8)
            Text(Self.refreshIntervalOptions.last?.displayName ?? "300s")
        }
        .pearchHAFont(.caption)
        .foregroundStyle(.secondary)
    }

    /// A resolved connection status for the Diagnostics pill, mapped from the
    /// real snapshot connection state.
    private var connectionDiagnostic: (label: String, detail: String, systemImage: String, color: Color) {
        switch model.snapshot.connectionState {
        case .connected:
            if displayPreferences.liveUpdatesEnabled {
                return ("Connected", "Live updates run while the panel is open.", "checkmark.circle.fill", PearchHATheme.ok)
            }
            return ("Connected", "Using cached values plus timed background refresh.", "checkmark.circle.fill", PearchHATheme.ok)
        case .connecting:
            return ("Connecting", "Establishing a connection to Home Assistant.", "hourglass", PearchHATheme.warn)
        case let .reconnecting(attempt):
            return ("Reconnecting", "Attempt \(attempt). Showing the last known values.", "arrow.triangle.2.circlepath", PearchHATheme.warn)
        case .disconnected:
            return ("Disconnected", "Not connected to Home Assistant.", "bolt.horizontal.circle", .secondary)
        case let .failed(failure):
            switch failure {
            case .authentication:
                return ("Permission", "Sign in again or check your access token.", "lock.circle.fill", PearchHATheme.critical)
            case .unreachable, .tlsRejected, .unsupportedCommand, .protocolError:
                return ("Error", "Connection failed. See the last error below.", "exclamationmark.circle.fill", PearchHATheme.critical)
            }
        }
    }

    /// A deduped, capped report of unhealthy entities, built from the same
    /// visible rooms the dashboard warning count uses. Identical statuses are
    /// grouped with a count; the visible list is capped so a large fleet does not
    /// dump hundreds of rows.
    private var entityHealth: EntityHealthReport {
        let visible = model.snapshot.rooms.flatMap(\.entities)
        var unavailable = 0
        var unknown = 0
        var stale = 0
        for entity in visible {
            switch model.snapshot.formattedValue(for: entity).status {
            case .unavailable: unavailable += 1
            case .unknown: unknown += 1
            case .stale: stale += 1
            case .available: break
            }
        }
        let groups: [EntityHealthGroup] = [
            EntityHealthGroup(label: "Unavailable", count: unavailable, systemImage: "wifi.slash"),
            EntityHealthGroup(label: "Unknown", count: unknown, systemImage: "questionmark.circle"),
            EntityHealthGroup(label: "Stale", count: stale, systemImage: "clock.badge.exclamationmark")
        ].filter { $0.count > 0 }
        let cap = 3
        return EntityHealthReport(
            totalVisible: visible.count,
            warningCount: unavailable + unknown + stale,
            visibleGroups: Array(groups.prefix(cap)),
            hiddenCount: groups.dropFirst(cap).reduce(0) { $0 + $1.count }
        )
    }

    // MARK: Privacy

    /// Privacy statement: a static, honest summary of what PearchHA reads, where
    /// credentials live, and the connections used by each distribution channel.
    private var privacyTab: some View {
        settingsPage(title: String(localized: "Privacy"), systemImage: Tab.privacy.systemImage) {
            settingsCard {
                settingsSection(title: String(localized: "What PearchHA reads"), systemImage: "doc.text.magnifyingglass") {
                    Text("PearchHA connects to the Home Assistant addresses you configure. It reads your Home Assistant address and the access token (or browser sign-in) you provide, plus the entity states needed to show your values. Optional This Mac sensors read aggregate CPU, memory, battery and thermal state. These local readings stay in memory on this Mac and are not sent to Home Assistant or the developer.")
                        .pearchHAFont(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                settingsSectionDivider
                settingsSection(title: String(localized: "Where credentials live"), systemImage: "key") {
                    Text("Your access and refresh tokens are stored in the macOS Keychain on this Mac. They are never written to the configuration file and never shown in this window.")
                        .pearchHAFont(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                settingsSectionDivider
                settingsSection(title: String(localized: "Retention and removal"), systemImage: "trash") {
                    Text("Entity history is cached in memory while the app runs. Your connection and display preferences remain on this Mac until you remove them. Signing out removes the saved sign-in session. You can revoke a token in your Home Assistant profile at any time. Protected custom-action values remain in Keychain until the corresponding action is removed.")
                        .pearchHAFont(.callout).fixedSize(horizontal: false, vertical: true)
                }
                settingsSectionDivider
                settingsSection(title: String(localized: "Network and updates"), systemImage: "hand.raised") {
                    Text("PearchHA includes no analytics or advertising. Home Assistant credentials and entity data are not sent to the developer. Direct-download builds contact GitHub and the update feed to check for app updates, which exposes ordinary connection information such as your IP address and app version. App Store builds use Apple’s update system. Links open in your browser only when you choose them.")
                        .pearchHAFont(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: General bindings

    private func updateDisplayPreferences(_ preferences: PearchHADisplayPreferences) {
        displayPreferences = preferences
        pendingDisplayPreferencesSave?.cancel()
        pendingDisplayPreferencesSave = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else {
                return
            }
            displayPreferencesSink(preferences)
            pendingDisplayPreferencesSave = nil
        }
    }

    private func flushPendingDisplayPreferencesSave() {
        pendingDisplayPreferencesSave?.cancel()
        pendingDisplayPreferencesSave = nil
        displayPreferencesSink(displayPreferences)
    }

    private var stableMenuBarWidthBinding: Binding<Bool> {
        Binding(
            get: { displayPreferences.stableMenuBarWidth },
            set: { updateDisplayPreferences(displayPreferences.with(stableMenuBarWidth: $0)) }
        )
    }

    private var menuBarAppearanceBinding: Binding<PearchHAMenuBarAppearance> {
        Binding(
            get: { displayPreferences.menuBarAppearance },
            set: { updateDisplayPreferences(displayPreferences.with(menuBarAppearance: $0)) }
        )
    }

    private var menuBarRefreshIntervalIndexBinding: Binding<Double> {
        refreshIntervalIndexBinding(
            get: { displayPreferences.menuBarRefreshInterval },
            set: { updateDisplayPreferences(displayPreferences.with(menuBarRefreshInterval: $0)) }
        )
    }

    private var dataSyncIntervalIndexBinding: Binding<Double> {
        refreshIntervalIndexBinding(
            get: { displayPreferences.dataSyncInterval },
            set: { updateDisplayPreferences(displayPreferences.with(dataSyncInterval: $0)) }
        )
    }

    private var historyDetailRefreshIntervalIndexBinding: Binding<Double> {
        refreshIntervalIndexBinding(
            get: { displayPreferences.historyDetailRefreshInterval },
            set: { updateDisplayPreferences(displayPreferences.with(historyDetailRefreshInterval: $0)) }
        )
    }

    private var liveUpdatesEnabledBinding: Binding<Bool> {
        Binding(
            get: { displayPreferences.liveUpdatesEnabled },
            set: { updateDisplayPreferences(displayPreferences.with(liveUpdatesEnabled: $0)) }
        )
    }

    private func refreshIntervalIndexBinding(
        get currentValue: @escaping () -> PearchHAMenuBarRefreshInterval,
        set apply: @escaping (PearchHAMenuBarRefreshInterval) -> Void
    ) -> Binding<Double> {
        Binding(
            get: {
                Double(
                    Self.refreshIntervalOptions.firstIndex(of: currentValue()) ?? 0
                )
            },
            set: { newValue in
                let index = min(
                    max(Int(newValue.rounded()), Self.refreshIntervalOptions.startIndex),
                    Self.refreshIntervalOptions.index(before: Self.refreshIntervalOptions.endIndex)
                )
                apply(Self.refreshIntervalOptions[index])
            }
        )
    }

    private var rowDensityBinding: Binding<PearchHADashboardRowDensity> {
        Binding(
            get: { displayPreferences.dashboardRowDensity },
            set: { updateDisplayPreferences(displayPreferences.with(dashboardRowDensity: $0)) }
        )
    }

    private var defaultHistoryRangeBinding: Binding<HistoryRange> {
        Binding(
            get: { displayPreferences.defaultHistoryRange },
            set: { updateDisplayPreferences(displayPreferences.with(defaultHistoryRange: $0)) }
        )
    }

    private var footerTimestampBinding: Binding<Bool> {
        Binding(
            get: { displayPreferences.showsFooterTimestamp },
            set: { updateDisplayPreferences(displayPreferences.with(showsFooterTimestamp: $0)) }
        )
    }

    private func entityIconVisibilityBinding(for id: EntityID) -> Binding<Bool> {
        Binding(
            get: { model.snapshot.menuBarDisplayConfiguration.itemConfiguration(for: id).showsEntityIcon },
            set: { model.setShowsEntityIcon(id, showsEntityIcon: $0) }
        )
    }

    private var themeModeBinding: Binding<PearchHAThemeMode> {
        Binding(
            get: { displayPreferences.themeMode },
            set: { updateDisplayPreferences(displayPreferences.with(themeMode: $0)) }
        )
    }

    private var accentSwatchBinding: Binding<String> {
        Binding(
            get: { displayPreferences.accentColor.matchingSwatchID ?? PearchHAAccentColor.swatches.first?.id ?? "ha-blue" },
            set: { id in
                guard let swatch = PearchHAAccentColor.swatches.first(where: { $0.id == id }) else {
                    return
                }
                updateDisplayPreferences(displayPreferences.with(accentColor: swatch.color))
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { requested in
                // Reflect the real resulting login-item state: if the service
                // call fails, the toggle snaps back instead of lying.
                let applied = launchAtLoginSink(requested)
                launchAtLogin = applied ? requested : launchAtLoginProvider()
                // Surface a calm permission message only when the user asked to
                // enable launch at login and the system declined.
                launchAtLoginPermissionDenied = requested && !applied
            }
        )
    }

    private var aboutTab: some View {
        settingsPage(title: String(localized: "About"), systemImage: Tab.about.systemImage) {
            aboutIdentityCard
            aboutDetailsCard
            #if !PEARCHHA_APP_STORE
            aboutSupportCard
            #endif
        }
    }

    /// Identity card: the real application icon, the app name, version, and a
    /// one-line description of what PearchHA is.
    private var aboutIdentityCard: some View {
        settingsCard {
            HStack(alignment: .center, spacing: 14) {
                aboutAppIcon
                VStack(alignment: .leading, spacing: 3) {
                    Text("PearchHA")
                        .pearchHAFont(.title2, weight: .semibold)
                    Text("Version \(Self.applicationVersion.displayText)")
                        .pearchHAFont(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PearchHA, version \(Self.applicationVersion.displayText)")
            Text("A calm Home Assistant menu-bar companion for macOS.")
                .pearchHAFont(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The real application icon at a tasteful size, falling back to an SF Symbol
    /// glyph when no app icon is available (for example in non-bundle render
    /// paths).
    @ViewBuilder
    private var aboutAppIcon: some View {
        if let icon = Self.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 68, height: 68)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "house.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(palette.accentPrimary)
                .accessibilityHidden(true)
        }
    }

    /// Details card: license, developer, and repository, with the license and
    /// repository as browser links.
    private var aboutDetailsCard: some View {
        settingsCard {
            settingsSection(title: String(localized: "Details"), systemImage: "info.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    settingsControlRow("License") {
                        Link("MIT License", destination: Self.licenseURL)
                            .accessibilityLabel("MIT License, opens in browser")
                    }
                    settingsControlRow("Developer") {
                        Text("YunaBraska")
                            .foregroundStyle(.secondary)
                    }
                    settingsControlRow("Installation") {
                        Link("Installation options", destination: Self.installationURL)
                            .accessibilityLabel("Installation options, opens in browser")
                    }
                    settingsControlRow("Privacy policy") {
                        Link("Read privacy policy", destination: Self.privacyPolicyURL)
                            .accessibilityLabel("Privacy policy, opens in browser")
                    }
                    settingsControlRow("Repository") {
                        Link("GitHub", destination: Self.repositoryURL)
                            .accessibilityLabel("Repository on GitHub, opens in browser")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    settingsControlRow("Feedback") {
                        Link("Report an issue", destination: Self.issuesURL)
                            .accessibilityLabel("Report an issue on GitHub, opens in browser")
                    }
                    settingsControlRow("Updates") {
#if PEARCHHA_APP_STORE
                        Text("Updates are managed by the Mac App Store.")
                            .pearchHAFont(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
#else
                        VStack(alignment: .trailing, spacing: 6) {
                            aboutUpdateAction
                            Text(aboutUpdateSummary)
                                .pearchHAFont(.footnote)
                                .foregroundStyle(aboutUpdateSummaryColor)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
#endif
                    }
                }
            }
        }
    }

    #if !PEARCHHA_APP_STORE
    private var aboutSupportCard: some View {
        settingsCard {
            settingsSection(title: String(localized: "Support"), systemImage: "heart") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        aboutSupportLink("GitHub Sponsors", systemImage: "heart.fill", destination: Self.sponsorsURL)
                        aboutSupportLink("Buy Me a Coffee", systemImage: "cup.and.saucer.fill", destination: Self.buyMeACoffeeURL)
                    }
                    HStack(spacing: 8) {
                        aboutSupportLink("Ko-fi", systemImage: "mug.fill", destination: Self.koFiURL)
                        aboutSupportLink("Liberapay", systemImage: "banknote", destination: Self.liberapayURL)
                    }
                }
            }
        }
    }

    /// A single design-system styled support link with an SF Symbol and an
    /// accessible name describing where it leads.
    private func aboutSupportLink(_ title: String, systemImage: String, destination: URL) -> some View {
        Link(destination: destination) {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .buttonStyle(PearchHAIconButtonStyle(prominentOnHover: true))
        .accessibilityLabel("\(title), opens in browser")
    }
    #endif

    @ViewBuilder
    private var aboutUpdateAction: some View {
        #if PEARCHHA_APP_STORE
        Link("Open App Store updates", destination: URL(string: "macappstore://showUpdatesPage")!)
        #else
        switch releaseState {
        case let .updateAvailable(update):
            Link(destination: update.downloadURL) {
                Label("Download \(update.latestVersion)", systemImage: "arrow.down.circle")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(PearchHAIconButtonStyle(prominentOnHover: true))
            .accessibilityLabel("Download PearchHA \(update.latestVersion), opens in browser")
        case .checking:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking...")
                    .pearchHAFont(.callout, weight: .medium)
            }
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Checking for updates")
        case .idle, .upToDate, .failed:
            Button {
                Task { @MainActor in
                    await model.checkForUpdates()
                }
            } label: {
                Label("Check for updates", systemImage: "arrow.trianglehead.clockwise")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(PearchHAIconButtonStyle(prominentOnHover: true))
            .accessibilityLabel("Check for updates")
        }
        #endif
    }

    private var aboutUpdateSummary: String {
        #if PEARCHHA_APP_STORE
        "App updates are managed by the Mac App Store."
        #else
        switch releaseState {
        case .idle:
            "Check GitHub for the newest published release."
        case .checking:
            "Looking for a newer published release."
        case let .upToDate(currentVersion, latestVersion, _):
            currentVersion == latestVersion ? "PearchHA is up to date." : "Installed \(currentVersion). Latest \(latestVersion)."
        case let .updateAvailable(update):
            "Installed \(update.currentVersion). Latest \(update.latestVersion)."
        case let .failed(message):
            message
        }
        #endif
    }

    private var aboutUpdateSummaryColor: Color {
        switch releaseState {
        case .failed:
            PearchHATheme.critical
        case .updateAvailable:
            PearchHATheme.warn
        case .idle, .checking, .upToDate:
            .secondary
        }
    }

    private static let installationURL = URL(string: "https://yunabraska.github.io/pearch_ha/install.html")!
    private static let repositoryURL = URL(string: "https://github.com/YunaBraska/pearch_ha")!
    private static let privacyPolicyURL = URL(string: "https://yunabraska.github.io/pearch_ha/privacy.html")!
    private static let licenseURL = URL(string: "https://github.com/YunaBraska/pearch_ha/blob/main/LICENSE")!
    private static let issuesURL = URL(string: "https://github.com/YunaBraska/pearch_ha/issues/new")!
    #if !PEARCHHA_APP_STORE
    private static let sponsorsURL = URL(string: "https://github.com/sponsors/YunaBraska")!
    private static let buyMeACoffeeURL = URL(string: "https://buymeacoffee.com/YunaBraska")!
    private static let koFiURL = URL(string: "https://ko-fi.com/YunaBraska")!
    private static let liberapayURL = URL(string: "https://liberapay.com/YunaBraska")!
    #endif

    /// The running application's icon, used in the About identity card. Resolves
    /// from the live `NSApp` icon first, then the named application icon.
    private static var applicationIconImage: NSImage? {
        NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName)
    }

    private static let applicationVersion = PearchHAApplicationVersionInfo.currentBundle()
    private static let refreshIntervalOptions = PearchHAMenuBarRefreshInterval.allCases

    private var entitiesTab: some View {
        GeometryReader { geometry in
            let showsSideInspector = geometry.size.width >= 740 * displayPreferences.textSize.scale
            HStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ScrollViewReader { scrollProxy in
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Entities").pearchHAFont(.title2, weight: .semibold)
                            entityFilters
                            ScrollView {
                                settingsContent
                                    .padding(.bottom, 16)
                            }
                        }
                        .padding(16)
                        .onAppear { schedulePendingReveal(using: scrollProxy) }
                    }
                    .opacity(!showsSideInspector && inspectedEntityID != nil ? 0 : 1)
                    .allowsHitTesting(showsSideInspector || inspectedEntityID == nil)
                    .accessibilityHidden(!showsSideInspector && inspectedEntityID != nil)
                    if !showsSideInspector, inspectedEntityID != nil { entityInspector }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsSideInspector {
                    Divider()
                    entityInspector.frame(width: 360 * displayPreferences.textSize.scale)
                }
            }
        }
        .toggleStyle(PearchHASwitchToggleStyle())
    }

    private var entityFilters: some View {
        VStack(spacing: 10) {
            PearchHACapsuleField(systemImage: "magnifyingglass") {
                TextField("Search", text: selectionSearchBinding).textFieldStyle(.plain)
                    .accessibilityLabel("Search entities by name, ID or room")
            }
            (displayPreferences.textSize.scale >= 1.5 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                     : AnyLayout(HStackLayout())) {
                Picker("Type", selection: $entityDomain) {
                    Text("All types").tag("")
                    ForEach(Array(Set(snapshot.availableRooms.flatMap(\.entities).map { $0.id.domain })).sorted(), id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .pearchHAAdaptivePicker(entityDomain.isEmpty ? "All types" : entityDomain)
                .labelsHidden().accessibilityLabel("Entity type")
                Picker("Show", selection: $entityScope) {
                    Text("All entities").tag("all")
                    Text("In panel").tag("selected")
                    Text("Controllable").tag("controllable")
                }
                .pearchHAAdaptivePicker(entityScope == "selected" ? "In panel" : entityScope == "controllable" ? "Controllable" : "All entities")
                .labelsHidden().accessibilityLabel("Entity filter")
                Spacer(minLength: 0)
            }
            .controlSize(.small)
        }
    }

    private var entityInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let id = inspectedEntityID,
               let room = snapshot.availableRooms.first(where: { $0.entities.contains { $0.id == id } }),
               let entity = room.entities.first(where: { $0.id == id }) {
                HStack(spacing: PearchHASpacing.sm) {
                    Image(systemName: snapshot.effectiveMenuBarItemConfiguration(for: entity).customIconName ?? pearchHAEntityIconName(for: entity))
                        .foregroundStyle(palette.accentPrimary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: PearchHASpacing.xs) {
                        Text(entity.name).pearchHAFont(.headline).textSelection(.enabled)
                        Text(room.name).pearchHAFont(size: 11, weight: .regular).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button { inspectedEntityID = nil } label: {
                        Image(systemName: "xmark").frame(width: 20, height: 20)
                    }
                    .buttonStyle(PearchHACircularIconButtonStyle(diameter: 28))
                    .help("Close details").accessibilityLabel("Close entity details")
                }
                ScrollView {
                    entityDetailSections(for: entity, roomName: room.name)
                        .padding(.bottom, 16)
                }
            } else {
                Spacer()
                Text("Select an entity").pearchHAFont(.headline)
                Text("Choose a value to edit its display, menu bar, thresholds and actions.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surfaceRoot)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Entity details")
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    model.setAllEntities(isSelected: true)
                } label: {
                    Label("Select all", systemImage: "checkmark.circle")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(PearchHAIconButtonStyle())
                .help("Show every discovered value in the panel")
                .accessibilityLabel("Select all")
                Button {
                    model.setAllEntities(isSelected: false)
                } label: {
                    Label("Clear", systemImage: "circle")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(PearchHAIconButtonStyle())
                .help("Hide every value from the panel")
                .accessibilityLabel("Clear")
                collapseAllControl
            }
            .disabled(model.snapshot.availableRooms.isEmpty)
            if let selectionPersistenceFailure = model.snapshot.selectionPersistenceFailureDescription {
                Text(selectionPersistenceFailure)
                    .pearchHAFont(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Selection settings error: \(selectionPersistenceFailure)")
            }
            if let displayPersistenceFailure = model.snapshot.displayPersistenceFailureDescription {
                Text(displayPersistenceFailure)
                    .pearchHAFont(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Display settings error: \(displayPersistenceFailure)")
            }
            if let serviceMetadataFailure = model.snapshot.serviceMetadataFailureDescription {
                Text(serviceMetadataFailure)
                    .pearchHAFont(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Service metadata error: \(serviceMetadataFailure)")
            }
            if let customActionPersistenceFailure = viewState.customActionPersistenceFailureDescription {
                Text(customActionPersistenceFailure)
                    .pearchHAFont(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Action settings error: \(customActionPersistenceFailure)")
            }
            if let shellPersistenceFailure = viewState.shellPersistenceFailureDescription {
                Text(shellPersistenceFailure)
                    .pearchHAFont(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Storage error: \(shellPersistenceFailure)")
            }
            if !model.orphanedCustomActions.isEmpty {
                orphanedCustomActionControls
            }
            if settingsTree.isEmpty {
                Text("No matching values.")
                    .foregroundStyle(.secondary)
            } else {
                let tree = settingsTree
                entityTreeStack(tree)
            }
        }
    }

    /// The entity tree stays lazy at every list level so opening one inspector
    /// never forces a whole room's catalog to materialize at once.
    private func entityTreeStack(_ tree: [SelectableRoom]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            entityTreeRows(tree)
        }
    }

    @ViewBuilder
    private func entityTreeRows(_ tree: [SelectableRoom]) -> some View {
        ForEach(Array(tree.enumerated()), id: \.element.id.rawValue) { index, room in
            selectionDragDrop(
                selectionRoomHeader(
                    room,
                    isExpanded: isRoomExpanded(room),
                    canMoveUp: canReorderSelection && index > tree.startIndex,
                    canMoveDown: canReorderSelection && index < tree.index(before: tree.endIndex)
                )
                .padding(.horizontal, PearchHASpacing.xs),
                item: .room(room.id)
            )
            .padding(.top, index == tree.startIndex ? 0 : 10)
            .padding(.bottom, 5)
            if isRoomExpanded(room) {
                roomEntityRows(room)
            }
        }
    }

    @ViewBuilder
    private func roomEntityRows(_ room: SelectableRoom) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            entityRowsContent(room)
        }
    }

    @ViewBuilder
    private func entityRowsContent(_ room: SelectableRoom) -> some View {
        ForEach(Array(room.entities.enumerated()), id: \.element.entity.id.rawValue) { rowIndex, selectable in
            selectionEntityRowSegment(room: room, rowIndex: rowIndex, selectable: selectable)
                .id(selectable.entity.id.rawValue)
        }
    }

    private var orphanedCustomActionControls: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Unused buttons")
                .pearchHAFont(.caption)
                .foregroundStyle(.secondary)
            ForEach(model.orphanedCustomActions, id: \.id.rawValue) { action in
                HStack(spacing: 6) {
                    Text("\(action.title) - \(action.entityID.rawValue)")
                        .pearchHAFont(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        model.removeCustomAction(action.id)
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(PearchHACircularIconButtonStyle())
                    .controlSize(.small)
                    .help("Delete unused button")
                    .accessibilityLabel("Delete unused button \(action.title)")
                }
            }
        }
    }

    private var canReorderSelection: Bool {
        snapshot.canReorderSelectionWithKeyboard && !isSelectionFiltered
    }

    /// True while the user is filtering the entity tree. While a filter is active, every
    /// rendered room is forced expanded so matches are never hidden behind a
    /// collapsed header; the stored ``expandedRooms`` set is left untouched so
    /// clearing the filters restores the prior state.
    private var isSelectionFiltered: Bool {
        !snapshot.selectionQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !selectedRoomID.isEmpty || !entityDomain.isEmpty || entityScope != "all"
    }

    /// Whether `room` should show its entity rows. Rooms default to collapsed;
    /// a room is expanded only when it is in ``expandedRooms``. An active
    /// search or the room holding the open inspector forces it expanded
    /// without mutating the stored state.
    private func isRoomExpanded(_ room: SelectableRoom) -> Bool {
        let containsInspected = inspectedEntityID.map { id in
            room.entities.contains { $0.entity.id == id }
        } ?? false
        return SelectionRoomCollapse.isExpanded(
            roomID: room.id.rawValue,
            expandedRoomIDs: expandedRooms,
            isSearching: isSelectionFiltered,
            roomContainsInspectedEntity: containsInspected
        )
    }

    /// True when every currently-shown room is collapsed, used to flip the
    /// collapse-all affordance to "Expand all". Searching counts as expanded.
    private var allRoomsCollapsed: Bool {
        SelectionRoomCollapse.allCollapsed(
            roomIDs: settingsTree.map { $0.id.rawValue },
            expandedRoomIDs: expandedRooms,
            isSearching: isSelectionFiltered
        )
    }

    /// A small token-styled control that collapses or expands every room at once.
    /// While filtering it is disabled, since filters already force rooms open.
    private var collapseAllControl: some View {
        let expandAll = allRoomsCollapsed
        return Button {
            withSelectionAnimation {
                if expandAll {
                    expandedRooms = Set(settingsTree.map { $0.id.rawValue })
                } else {
                    expandedRooms.removeAll()
                }
            }
        } label: {
            Label(
                expandAll ? "Expand all" : "Collapse all",
                systemImage: expandAll ? "chevron.down.square" : "chevron.up.square"
            )
            .labelStyle(.titleAndIcon)
        }
        .buttonStyle(PearchHAIconButtonStyle())
        .disabled(isSelectionFiltered || settingsTree.isEmpty)
        .help(expandAll ? "Show every room's values" : "Hide every room's values")
        .accessibilityLabel(expandAll ? "Expand all rooms" : "Collapse all rooms")
    }

    /// Toggles `room`'s collapsed state. Collapsing the room that holds the open
    /// inspector also closes the inspector, so the inspected entity is never left
    /// stranded behind a collapsed header.
    private func toggleRoomCollapsed(_ room: SelectableRoom) {
        let id = room.id.rawValue
        withSelectionAnimation {
            if expandedRooms.contains(id) {
                expandedRooms.remove(id)
                if let inspectedEntityID, room.entities.contains(where: { $0.entity.id == inspectedEntityID }) {
                    self.inspectedEntityID = nil
                }
            } else {
                expandedRooms.insert(id)
            }
        }
    }

    /// Runs `body` inside a calm expand/collapse animation, or with no animation
    /// when the resolved accessibility preference asks for reduced motion.
    private func withSelectionAnimation(_ body: () -> Void) {
        let reduceMotion = accessibilityPreferences.motionPolicy == .reduced
        if let animation = PearchHAMotion.animation(reduceMotion: reduceMotion) {
            withAnimation(animation, body)
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, body)
        }
    }

    /// One lazily-materialized slice of a room card: the row plus its share of
    /// the card chrome. The first/last rows round the card's outer corners and
    /// draw the top/bottom border; every row draws the side borders; rows after
    /// the first draw the inset hairline separator. A run of sibling segments
    /// reads as one card without a container view forcing the whole room to
    /// lay out at once.
    private func selectionEntityRowSegment(
        room: SelectableRoom,
        rowIndex: Int,
        selectable: SelectableEntity
    ) -> some View {
        let isFirst = rowIndex == room.entities.startIndex
        let isLast = rowIndex == room.entities.index(before: room.entities.endIndex)
        return selectionDragDrop(
            selectionEntityRow(
                roomName: room.name,
                selectable,
                canMoveUp: canReorderSelection && !isFirst,
                canMoveDown: canReorderSelection && !isLast
            ),
            item: .entity(selectable.entity.id)
        )
        .padding(.top, isFirst ? PearchHASpacing.xs : 0)
        .padding(.bottom, isLast ? PearchHASpacing.xs : 0)
        .background(
            SelectionRoomSegmentShape(
                radius: PearchHACornerRadius.card,
                roundsTop: isFirst,
                roundsBottom: isLast
            )
            .fill(palette.surfacePanel)
        )
        .overlay(
            SelectionRoomSegmentBorderShape(
                radius: PearchHACornerRadius.card,
                roundsTop: isFirst,
                roundsBottom: isLast
            )
            .stroke(palette.borderSubtle, lineWidth: 1)
        )
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle()
                    .fill(palette.separatorSubtle)
                    .frame(height: 1)
                    .padding(.leading, 34)
            }
        }
    }

    /// A tappable room header that reads as a section header (uppercase room name
    /// + entity count) and toggles the room's collapsed state. A leading chevron
    /// rotates to communicate expanded/collapsed; the per-room reorder controls
    /// stay in the trailing slot. The toggle is a `Button`, so it is keyboard
    /// activatable and carries an expanded/collapsed accessibility value.
    private func selectionRoomHeader(
        _ room: SelectableRoom,
        isExpanded: Bool,
        canMoveUp: Bool,
        canMoveDown: Bool
    ) -> some View {
        let count = room.entities.count
        let countLabel = count == 1 ? "1 entity" : "\(count) entities"
        return HStack(spacing: PearchHASpacing.xs + 1) {
            Button {
                toggleRoomCollapsed(room)
            } label: {
                HStack(spacing: PearchHASpacing.xs + 1) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                    Text(room.name)
                        .pearchHAFont(size: 11, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.5)
                        .lineLimit(1)
                    Text("· \(count)")
                        .pearchHAFont(size: 11, weight: .semibold)
                        .foregroundStyle(palette.textTertiary)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSelectionFiltered)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(room.name), \(countLabel)")
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Collapse room" : "Expand room")
            .accessibilityAddTraits(.isButton)
            selectionMoveButtons(
                up: {
                    model.moveRoom(room.id, direction: .up)
                },
                down: {
                    model.moveRoom(room.id, direction: .down)
                },
                upLabel: "Move \(room.name) up",
                downLabel: "Move \(room.name) down",
                canMoveUp: canMoveUp,
                canMoveDown: canMoveDown
            )
        }
    }

    /// A compact, collapsed entity row: selection checkbox, domain icon, name,
    /// a type/unit caption, status indicators, reorder controls, and a
    /// disclosure toggle that opens this entity's inspector. Clicking the row
    /// (or the disclosure) selects the independent detail pane. Row geometry
    /// remains unchanged while another entity is inspected.
    private func selectionEntityRow(
        roomName: String,
        _ selectable: SelectableEntity,
        canMoveUp: Bool,
        canMoveDown: Bool
    ) -> some View {
        let entity = selectable.entity
        let rowCaption = PearchHAEntityMetadataPresentation.rowCaption(for: entity)
        let hasAverageLinks = viewState.hasAverageLinks(for: entity.id)
        let isExpanded = inspectedEntityID == entity.id
        let isPromoted = snapshot.menuBarDisplayConfiguration.isPromoted(entity.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle("", isOn: selectionBinding(for: entity.id))
                    .labelsHidden()
                    .accessibilityLabel("Show \(entity.name) in panel")
                Image(systemName: pearchHAEntityIconName(for: entity))
                    .font(.system(size: 14))
                    .frame(width: 22, alignment: .center)
                    .foregroundStyle(isExpanded ? palette.accentPrimary : palette.textSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(entity.name)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(rowCaption)
                        .pearchHAFont(size: 11, weight: .regular)
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if hasAverageLinks {
                    averageLinkedPill
                }
                if let controlHelp = PearchHAEntityControlField.controlHelp(for: entity) {
                    collapsedEntityStatusPill(
                        systemImage: "slider.horizontal.3",
                        color: palette.textSecondary,
                        accessibilityLabel: controlHelp
                    )
                }
                if isPromoted {
                    menuBarVisiblePill
                }
                selectionMoveButtons(
                    up: {
                        model.moveEntity(entity.id, direction: .up)
                    },
                    down: {
                        model.moveEntity(entity.id, direction: .down)
                    },
                    upLabel: "Move \(entity.name) up",
                    downLabel: "Move \(entity.name) down",
                    canMoveUp: canMoveUp,
                    canMoveDown: canMoveDown
                )
                Button {
                    toggleEntityInspector(entity.id)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(PearchHACircularIconButtonStyle())
                .controlSize(.small)
                .help(isExpanded ? "Hide settings" : "Show settings")
                .accessibilityLabel(isExpanded ? "Hide \(entity.name) settings" : "Show \(entity.name) settings")
            }
            .pearchHAFont(.body)
            .contentShape(Rectangle())
            .onTapGesture {
                toggleEntityInspector(entity.id)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            isExpanded
                ? RoundedRectangle(cornerRadius: PearchHACornerRadius.control, style: .continuous)
                    .fill(palette.surfaceControlActive)
                : nil
        )
    }

    /// The compact "shown in menu bar" pill used on a collapsed entity row.
    private var menuBarVisiblePill: some View {
        collapsedEntityStatusPill(
            systemImage: "menubar.rectangle",
            color: palette.accentPrimary,
            accessibilityLabel: "Shown in menu bar"
        )
    }

    /// The compact indicator that this entity participates in a linked average.
    private var averageLinkedPill: some View {
        collapsedEntityStatusPill(
            systemImage: "link",
            color: palette.warning,
            accessibilityLabel: "Linked values"
        )
    }

    private func collapsedEntityStatusPill(
        systemImage: String,
        color: Color,
        accessibilityLabel: String
    ) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .frame(minWidth: 26, minHeight: 18)
            .background(
                Capsule(style: .continuous)
                    .fill(color.opacity(colorScheme == .dark ? 0.22 : 0.14))
            )
            .accessibilityLabel(accessibilityLabel)
            .help(accessibilityLabel)
    }

    /// Opens the inspector for `id`, collapsing any other open inspector so only
    /// one is ever open; tapping the open row collapses it.
    private func toggleEntityInspector(_ id: EntityID) {
        inspectedEntityID = (inspectedEntityID == id) ? nil : id
    }

    private func revealPendingEntity(using scrollProxy: ScrollViewProxy) {
        guard let pendingRevealEntityID else {
            return
        }
        scrollProxy.scrollTo(pendingRevealEntityID.rawValue, anchor: .center)
    }

    private func schedulePendingReveal(using scrollProxy: ScrollViewProxy) {
        guard pendingRevealEntityID != nil else {
            return
        }
        Task { @MainActor in
            await Task.yield()
            revealPendingEntity(using: scrollProxy)
            pendingRevealEntityID = nil
        }
    }

    /// The inspector uses the same grouped cards and control typography as Settings.
    private func entityDetailSections(for entity: DiscoveredEntity, roomName: String) -> some View {
        let configuration = snapshot.effectiveMenuBarItemConfiguration(for: entity)
        let metadata = viewState.presentation(for: entity, roomName: roomName).metadata
        let links = PearchHAEntityMetadataLinksPresentation(
            baseURL: snapshot.connectionForm.primaryURL(),
            entity: entity
        )
        let isPromoted = snapshot.menuBarDisplayConfiguration.isPromoted(entity.id)
        let showsAverageSection = viewState.canAverageEntity(entity.id)
        return VStack(alignment: .leading, spacing: PearchHASpacing.md) {
            settingsCard {
                settingsSection(title: String(localized: "Identity"), systemImage: "info.circle") {
                    entityIdentitySection(metadata.inspectorFields, links: links)
                    if let local = LocalMacSensor(entityID: entity.id) {
                        Text(local.explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Text(LocalMacText.historyUnavailable.localized()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Display"), systemImage: "textformat.size") {
                    displaySectionControls(for: entity, configuration: configuration, isPromoted: isPromoted)
                }
            }
            if showsAverageSection {
                settingsCard {
                    settingsSection(title: String(localized: "Average"), systemImage: "sum") {
                        averageSectionControls(for: entity)
                    }
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Menu bar"), systemImage: "menubar.rectangle") {
                    menuBarSectionControls(for: entity, isPromoted: isPromoted)
                }
            }
            settingsCard {
                settingsSection(title: String(localized: "Thresholds"), systemImage: "bell.badge") {
                    menuBarThresholdControls(for: entity, configuration: configuration)
                }
            }
        }
        .pearchHAFont(size: 13, weight: .regular)
        .controlSize(.small)
        .tint(palette.accentPrimary)
    }

    private func entityIdentitySection(
        _ fields: [PearchHAEntityMetadataPresentation.Field],
        links: PearchHAEntityMetadataLinksPresentation
    ) -> some View {
        VStack(alignment: .leading, spacing: PearchHASpacing.sm) {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                HStack(alignment: .top, spacing: PearchHASpacing.sm) {
                    Text(field.label)
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 3) {
                        if let destination = metadataLink(for: field, links: links) {
                            Link(destination: destination) {
                                Label {
                                    metadataFieldValueText(field)
                                } icon: {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(palette.accentPrimary)
                            }
                            .accessibilityLabel(accessibilityLabel(for: field))
                            .fixedSize(horizontal: false, vertical: true)
                        } else {
                            metadataFieldValueText(field)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func metadataFieldValueText(_ field: PearchHAEntityMetadataPresentation.Field) -> some View {
        Text(field.value)
            .pearchHAFont(size: field.usesMonospacedFont ? 12 : 13,
                          design: field.usesMonospacedFont ? .monospaced : .default)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func metadataLink(
        for field: PearchHAEntityMetadataPresentation.Field,
        links: PearchHAEntityMetadataLinksPresentation
    ) -> URL? {
        switch field.label {
        case "Entity ID":
            return links.entitiesURL
        case "Device ID":
            return links.deviceURL
        default:
            return nil
        }
    }

    private func accessibilityLabel(for field: PearchHAEntityMetadataPresentation.Field) -> String {
        switch field.label {
        case "Entity ID":
            return "Open Home Assistant entities page for \(field.value)"
        case "Device ID":
            return "Open Home Assistant device page for \(field.value)"
        default:
            return field.value
        }
    }

    /// A single labelled settings section with a small accent-tinted leading SF
    /// Symbol header and right-aligned controls in the bespoke PearchHA language.
    private func settingsSection<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: PearchHASpacing.sm) {
            PearchHASectionHeader(title, systemImage: systemImage)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, PearchHASpacing.sm)
    }

    private var settingsSectionDivider: some View {
        Divider()
            .accessibilityHidden(true)
    }

    /// Display section: how the value is rendered (style, unit, min/max,
    /// label/unit toggles, decimals). Excludes promotion/reorder and alerts.
    @ViewBuilder
    private func displaySectionControls(
        for entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration,
        isPromoted: Bool
    ) -> some View {
        let isNumeric = menuBarNumericState(entity.state) != nil
        let isCover = entity.id.domain == "cover"
        VStack(alignment: .leading, spacing: 6) {
            if isNumeric {
                settingsControlRow("Style") {
                    Picker("Style", selection: menuBarStyleBinding(for: entity.id)) {
                        ForEach(MenuBarDisplayStyle.allCases, id: \.rawValue) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pearchHAAdaptivePicker(configuration.style.displayName)
                    .labelsHidden()
                    .frame(width: 110 * displayPreferences.textSize.scale)
                    .accessibilityLabel("\(entity.name) display style")
                }
            }

            if isCover {
                settingsControlRow("Controls") {
                    Picker("Controls", selection: coverControlModeBinding(for: entity.id)) {
                        ForEach(CoverControlMode.allCases, id: \.rawValue) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pearchHAAdaptivePicker(configuration.coverControlMode.displayName)
                    .labelsHidden()
                    .frame(width: 110 * displayPreferences.textSize.scale)
                    .accessibilityLabel("\(entity.name) cover controls")
                }
            }

            unitDisplayControls(for: entity, configuration: configuration)

            settingsControlRow("Icon") {
                entityIconPicker(for: entity, configuration: configuration)
            }

            if entity.id.source == .homeAssistant {
                settingsControlRow("Chart range") {
                    Picker("Chart range", selection: menuBarHistoryRangeBinding(for: entity.id)) {
                        Text("Auto").tag(HistoryRange?.none)
                        ForEach(HistoryRange.allCases, id: \.rawValue) { range in
                            Text(range.displayName).tag(HistoryRange?.some(range))
                        }
                    }
                    .pearchHAAdaptivePicker(configuration.defaultHistoryRange?.displayName ?? "Auto")
                    .labelsHidden()
                    .frame(width: 96 * displayPreferences.textSize.scale)
                    .accessibilityLabel("\(entity.name) chart range")
                }
            }

            if isPromoted {
                settingsControlRow("Decimals") {
                    Picker("Decimals", selection: menuBarDecimalsBinding(for: entity.id)) {
                        ForEach(0...3, id: \.self) { digits in
                            Text("\(digits)").tag(digits)
                        }
                    }
                    .pearchHAAdaptivePicker(String(menuBarDecimalsBinding(for: entity.id).wrappedValue), segmented: true)
                    .labelsHidden()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(entity.name) decimals")
                }
                if configuration.style != .text && menuBarCanUseGaugeTotal(for: entity) {
                    menuBarTotalControls(for: entity, configuration: configuration)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func averageSectionControls(for entity: DiscoveredEntity) -> some View {
        let linkedEntities = model.averageLinkedEntities(for: entity.id)
        VStack(alignment: .leading, spacing: 8) {
            settingsControlRow("Linked values") {
                Text(linkedEntities.isEmpty ? "None" : "\(linkedEntities.count + 1) values")
                    .foregroundStyle(.secondary)
            }

            if linkedEntities.isEmpty {
                Text("No linked values")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(linkedEntities, id: \.id.rawValue) { linked in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(linked.name)
                                Text(averageEntitySecondaryText(linked))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button {
                                removeAverageLink(from: entity.id, linkedID: linked.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(PearchHACircularIconButtonStyle())
                            .controlSize(.small)
                            .help("Remove \(linked.name) from the shared average")
                            .accessibilityLabel("Remove \(linked.name) from \(entity.name) average")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                Button {
                    averagePickerSearchText = ""
                    averagePickerEntityID = entity.id
                } label: {
                    Label("Add value", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(PearchHAIconButtonStyle())
                .popover(
                    isPresented: averagePickerBinding(for: entity.id),
                    arrowEdge: .bottom
                ) {
                    averagePickerPopover(for: entity)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func averagePickerBinding(for id: EntityID) -> Binding<Bool> {
        Binding(
            get: {
                averagePickerEntityID == id
            },
            set: { isPresented in
                if isPresented {
                    averagePickerSearchText = ""
                    averagePickerEntityID = id
                } else if averagePickerEntityID == id {
                    averagePickerEntityID = nil
                    averagePickerSearchText = ""
                }
            }
        )
    }

    private func averagePickerPopover(for entity: DiscoveredEntity) -> some View {
        let candidates = filteredAverageCandidates(for: entity)
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Search values", text: $averagePickerSearchText)
                .textFieldStyle(.roundedBorder)
            if candidates.isEmpty {
                Text("No matching values")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(candidates.enumerated()), id: \.element.id.rawValue) { index, candidate in
                            Button {
                                addAverageLink(from: entity.id, linkedID: candidate.id)
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(candidate.name)
                                            .foregroundStyle(.primary)
                                        Text(averageEntitySecondaryText(candidate))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "plus.circle")
                                        .foregroundStyle(palette.accentPrimary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                            if index < candidates.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
                .frame(width: 320, height: 220)
            }
        }
        .padding(12)
        .frame(width: 344)
    }

    private func filteredAverageCandidates(for entity: DiscoveredEntity) -> [DiscoveredEntity] {
        let query = averagePickerSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidates = model.averageCandidateEntities(for: entity.id)
        guard !query.isEmpty else {
            return candidates
        }
        return candidates.filter { candidate in
            averageSearchFields(for: candidate).contains { field in
                field.localizedCaseInsensitiveContains(query)
            }
        }
    }

    private func averageSearchFields(for entity: DiscoveredEntity) -> [String] {
        var fields: [String] = [entity.name, entity.id.rawValue]
        fields.append(contentsOf: [entity.deviceName, entity.deviceModel, entity.deviceManufacturer].compactMap { value in
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                return nil
            }
            return value
        })
        return fields
    }

    private func averageEntitySecondaryText(_ entity: DiscoveredEntity) -> String {
        let unit = entity.unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = entity.deviceName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts: [String] = [context, unit].compactMap { value in
            guard let value, !value.isEmpty else {
                return nil
            }
            return value
        }
        return parts.isEmpty ? entity.id.rawValue : parts.joined(separator: " · ")
    }

    private func addAverageLink(from id: EntityID, linkedID: EntityID) {
        let next = model.averageLinkedEntityIDs(for: id) + [linkedID]
        if model.setAverageLinkedEntityIDs(id, linkedEntityIDs: next) {
            averagePickerSearchText = ""
        }
    }

    private func removeAverageLink(from id: EntityID, linkedID: EntityID) {
        let next = model.averageLinkedEntityIDs(for: id).filter { $0 != linkedID }
        _ = model.setAverageLinkedEntityIDs(id, linkedEntityIDs: next)
    }

    /// The entity's icon picker: the custom SF Symbol used everywhere this
    /// value appears (dashboard row and menu bar), or Automatic for the
    /// domain-derived symbol.
    private func entityIconPicker(
        for entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration
    ) -> some View {
        Menu {
            Button {
                model.setCustomEntityIcon(entity.id, symbolName: nil)
            } label: {
                Label("Automatic", systemImage: pearchHAEntityIconName(for: entity))
            }
            ForEach(PearchHAEntityIconCatalog.sections, id: \.title) { section in
                Section(section.title) {
                    ForEach(section.symbols, id: \.self) { symbol in
                        Button {
                            model.setCustomEntityIcon(entity.id, symbolName: symbol)
                        } label: {
                            Label(symbol, systemImage: symbol)
                        }
                    }
                }
            }
        } label: {
            Label(
                configuration.customIconName ?? "Automatic",
                systemImage: configuration.customIconName ?? pearchHAEntityIconName(for: entity)
            )
            .pearchHAFont(.body)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("\(entity.name) icon, currently \(configuration.customIconName ?? "automatic")")
    }

    /// Menu bar section: whether the entity is shown in the menu bar and its
    /// position there.
    private func menuBarSectionControls(for entity: DiscoveredEntity, isPromoted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("Show in menu bar", isOn: menuBarVisibilityBinding(for: entity.id))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Show \(entity.name) in menu bar")
                if isPromoted {
                    menuBarMoveButtons(for: entity)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isPromoted {
                HStack(spacing: 12) {
                    Toggle("Show icon", isOn: entityIconVisibilityBinding(for: entity.id))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Show \(entity.name) icon in the menu bar")
                    Toggle("Show label", isOn: menuBarLabelBinding(for: entity.id))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Show \(entity.name) label in menu bar")
                    Toggle("Show unit", isOn: menuBarUnitBinding(for: entity.id))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Show \(entity.name) unit in menu bar")
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A label-column row with right-aligned trailing controls, used for the
    /// aligned settings layout.
    private func settingsControlRow<Trailing: View>(
        _ label: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        (displayPreferences.textSize.scale >= 1.5 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                 : AnyLayout(HStackLayout(spacing: 10))) {
            Text(label)
                .foregroundStyle(.secondary)
            if displayPreferences.textSize.scale < 1.5 { Spacer(minLength: 8) }
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func unitDisplayControls(
        for entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration
    ) -> some View {
        let detected = EntityDisplayDefaults.detectedUnit(for: entity)
        let detectedLabel = detectedUnitLabel(for: entity, detected: detected)
        let effectiveUnit = configuration.displayUnit ?? detected
        VStack(alignment: .leading, spacing: 6) {
            (displayPreferences.textSize.scale >= 1.5 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                     : AnyLayout(HStackLayout(spacing: 8))) {
                Text("Unit")
                    .foregroundStyle(.secondary)
                Menu {
                    Button("Detected · \(detectedLabel)") {
                        model.setDisplayUnit(entity.id, displayUnit: nil, displayUnitSymbol: nil)
                    }
                    Divider()
                    ForEach(unitSelectionGroups(for: entity), id: \.title) { group in
                        Menu(group.title) {
                            ForEach(group.options, id: \.title) { option in
                                Button(option.title) {
                                    model.setDisplayUnit(
                                        entity.id,
                                        displayUnit: option.displayUnit,
                                        displayUnitSymbol: option.displayUnitSymbol
                                    )
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(unitSelectionTitle(for: entity, configuration: configuration, detectedLabel: detectedLabel))
                            .pearchHAFont(.body)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .frame(width: 160 * displayPreferences.textSize.scale, alignment: .leading)
                }
                .pearchHAAdaptiveMenu()
                .accessibilityLabel("\(entity.name) unit")
                if displayPreferences.textSize.scale < 1.5 { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if effectiveUnit.usesNormalizedFraction {
                (displayPreferences.textSize.scale >= 1.5 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                         : AnyLayout(HStackLayout(spacing: 8))) {
                    Text("Min")
                        .foregroundStyle(.secondary)
                    TextField("0", text: displayMinBinding(for: entity.id))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64 * displayPreferences.textSize.scale)
                        .accessibilityLabel("\(entity.name) minimum value")
                    Text("Max")
                        .foregroundStyle(.secondary)
                    TextField("100", text: displayMaxBinding(for: entity.id))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64 * displayPreferences.textSize.scale)
                        .accessibilityLabel("\(entity.name) maximum value")
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detectedUnitLabel(for entity: DiscoveredEntity, detected: ValueUnit) -> String {
        if detected != .number {
            return detected.displayName
        }
        let trimmedUnit = entity.unit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedUnit.isEmpty {
            return trimmedUnit
        }
        let trimmedState = entity.state.trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(trimmedState) == nil ? "String" : detected.displayName
    }

    private struct UnitSelectionOption: Equatable {
        let title: String
        let displayUnit: ValueUnit
        let displayUnitSymbol: String?
    }

    private struct UnitSelectionGroup: Equatable {
        let title: String
        let options: [UnitSelectionOption]
    }

    private func unitSelectionTitle(
        for entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration,
        detectedLabel: String
    ) -> String {
        if let selectedOption = selectedUnitSelectionOption(for: entity, configuration: configuration) {
            return selectedOption.title
        }
        if let symbol = configuration.displayUnitSymbol {
            return symbol
        }
        if let displayUnit = configuration.displayUnit {
            return displayUnit.displayName
        }
        return "Detected · \(detectedLabel)"
    }

    private func unitSelectionGroups(for entity: DiscoveredEntity) -> [UnitSelectionGroup] {
        let detected = EntityDisplayDefaults.detectedUnit(for: entity)
        let trimmedUnit = entity.unit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasUnit = !trimmedUnit.isEmpty
        var groups: [UnitSelectionGroup] = []

        groups.append(
            UnitSelectionGroup(
                title: String(localized: "General"),
                options: [
                    UnitSelectionOption(title: String(localized: "Number"), displayUnit: .number, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Compact (SI)"), displayUnit: .compact, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Percent"), displayUnit: .percent, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Duration"), displayUnit: .duration, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Illuminance (lx)"), displayUnit: .illuminance, displayUnitSymbol: hasUnit ? "lx" : nil),
                    UnitSelectionOption(title: String(localized: "Bytes"), displayUnit: .bytes, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Data rate"), displayUnit: .dataRate, displayUnitSymbol: nil)
                ]
            )
        )
        groups.append(
            UnitSelectionGroup(
                title: String(localized: "Temperature"),
                options: [
                    UnitSelectionOption(title: String(localized: "Celsius"), displayUnit: .celsius, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Fahrenheit"), displayUnit: .fahrenheit, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Kelvin"), displayUnit: .kelvin, displayUnitSymbol: nil)
                ]
            )
        )
        groups.append(
            UnitSelectionGroup(
                title: String(localized: "Icons"),
                options: [
                    UnitSelectionOption(title: String(localized: "Battery icon"), displayUnit: .batteryIcon, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Signal icon"), displayUnit: .signalIcon, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Sound icon"), displayUnit: .soundIcon, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Brightness icon"), displayUnit: .brightnessIcon, displayUnitSymbol: nil),
                    UnitSelectionOption(title: String(localized: "Thermometer icon"), displayUnit: .thermometerIcon, displayUnitSymbol: nil)
                ]
            )
        )

        let scaledGroups: [UnitSelectionGroup] = [
            unitScaleGroup(title: String(localized: "Power"), displayUnit: .power, symbols: ["nW", "µW", "mW", "W", "kW", "MW", "GW"]),
            unitScaleGroup(title: String(localized: "Energy"), displayUnit: .energy, symbols: ["nWh", "µWh", "mWh", "Wh", "kWh", "MWh", "GWh"]),
            unitScaleGroup(title: String(localized: "Current"), displayUnit: .number, symbols: ["nA", "µA", "mA", "A", "kA", "MA", "GA"]),
            unitScaleGroup(title: String(localized: "Voltage"), displayUnit: .number, symbols: ["nV", "µV", "mV", "V", "kV", "MV", "GV"]),
            unitScaleGroup(title: String(localized: "Frequency"), displayUnit: .number, symbols: ["nHz", "µHz", "mHz", "Hz", "kHz", "MHz", "GHz"]),
            unitScaleGroup(title: String(localized: "Volume"), displayUnit: .number, symbols: ["nL", "µL", "mL", "L", "kL", "ML", "GL"]),
            unitScaleGroup(title: String(localized: "Pressure"), displayUnit: .number, symbols: ["nPa", "µPa", "mPa", "Pa", "hPa", "kPa", "MPa", "GPa"]),
            unitScaleGroup(title: String(localized: "Storage"), displayUnit: .bytes, symbols: ["B", "KB", "MB", "GB", "TB", "PB", "EB"]),
            unitScaleGroup(title: String(localized: "Transfer rate"), displayUnit: .dataRate, symbols: ["B/s", "KB/s", "MB/s", "GB/s", "TB/s", "PB/s"]),
            unitScaleGroup(title: String(localized: "Concentration"), displayUnit: .number, symbols: ["ng/m³", "µg/m³", "mg/m³", "g/m³", "kg/m³"]),
            unitScaleGroup(title: String(localized: "Parts"), displayUnit: .number, symbols: ["ppb", "ppm"])
        ]

        if detected == .number || hasUnit {
            groups.append(contentsOf: scaledGroups)
        }
        return groups
    }

    private func unitScaleGroup(title: String, displayUnit: ValueUnit, symbols: [String]) -> UnitSelectionGroup {
        UnitSelectionGroup(
            title: title,
            options: symbols.map { symbol in
                UnitSelectionOption(title: symbol, displayUnit: displayUnit, displayUnitSymbol: symbol)
            }
        )
    }

    private func selectedUnitSelectionOption(
        for entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration
    ) -> UnitSelectionOption? {
        unitSelectionGroups(for: entity).flatMap(\.options).first { option in
            option.displayUnit == configuration.displayUnit
                && option.displayUnitSymbol == configuration.displayUnitSymbol
        }
    }

    private func menuBarTotalControls(
        for entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration
    ) -> some View {
        let candidates = menuBarTotalCandidates(for: entity)
        return (displayPreferences.textSize.scale >= 1.5 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                        : AnyLayout(HStackLayout(spacing: 8))) {
            Picker("Total", selection: menuBarTotalModeBinding(for: entity.id)) {
                Text("No total").tag(MenuBarTotalMode.none)
                Text("Manual").tag(MenuBarTotalMode.absolute)
                if let totalEntityID = configuration.totalEntityID,
                   !candidates.contains(where: { $0.id == totalEntityID }) {
                    Text(totalEntityID.rawValue).tag(MenuBarTotalMode.entity(totalEntityID))
                }
                ForEach(candidates, id: \.id.rawValue) { candidate in
                    Text(candidate.name).tag(MenuBarTotalMode.entity(candidate.id))
                }
            }
            .pearchHAAdaptivePicker(configuration.totalEntityID.map { id in
                candidates.first { $0.id == id }?.name ?? id.rawValue
            } ?? (configuration.absoluteTotal != nil ? "Manual" : "No total"))
            .frame(width: 132 * displayPreferences.textSize.scale)
            .accessibilityLabel("\(entity.name) gauge total source")
            if configuration.absoluteTotal != nil {
                Stepper(
                    "Total \(menuBarNumberLabel(configuration.absoluteTotal))",
                    value: menuBarAbsoluteTotalBinding(for: entity.id),
                    in: 1...100_000,
                    step: 1
                )
                .accessibilityLabel("\(entity.name) manual gauge total")
            }
        }
    }

    private func menuBarThresholdControls(
        for entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration
    ) -> AnyView {
        guard entitySupportsNumericThresholdEditing(entity, configuration: configuration) else {
            return AnyView(semanticStateThresholdControls(for: entity))
        }
        let thresholds = EntityDisplayDefaults.effectiveThresholds(for: entity, configuration: configuration)
        let steps = thresholds.steps.sorted { $0.value > $1.value }
        let defaultThresholds = EntityDisplayDefaults.defaultThresholds(
            for: entity,
            selectedUnit: configuration.displayUnit
        )
        let hasThresholdDefaults = EntityDisplayDefaults.hasThresholds(defaultThresholds)
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if hasThresholdDefaults {
                    Button {
                        model.setThresholds(entity.id, thresholds: defaultThresholds)
                    } label: {
                        Label("Reset defaults", systemImage: "arrow.counterclockwise")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(PearchHAIconButtonStyle())
                    .disabled(thresholds == defaultThresholds)
                    .accessibilityLabel("Reset \(entity.name) threshold colors to defaults")
                }
                Button {
                    let highest = steps.first?.value ?? 0
                    updateThresholdSteps(for: entity.id, thresholds: thresholds) { next in
                        next.append(ThresholdStep(value: highest + 10, color: ValueThresholds.criticalColor))
                    }
                } label: {
                    Label("Add threshold", systemImage: "plus.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                }
                .buttonStyle(PearchHAIconButtonStyle(prominentOnHover: true))
                .accessibilityLabel("Add threshold for \(entity.name)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                thresholdStepRow(entity: entity, thresholds: thresholds, step: step, index: index)
            }

            // The Base row: the color below every step, like Grafana's Base.
            HStack(spacing: 8) {
                ColorPicker(
                    "Base color",
                    selection: thresholdBaseColorBinding(for: entity.id, thresholds: thresholds),
                    supportsOpacity: false
                )
                .labelsHidden()
                .frame(width: 34)
                .accessibilityLabel("\(entity.name) base threshold color")
                Text("Base")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if thresholds.baseColor != nil {
                    Button {
                        setThresholdBaseColor(nil, for: entity.id, thresholds: thresholds)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(PearchHACircularIconButtonStyle())
                    .controlSize(.small)
                    .help("Reset base to the default tint")
                    .accessibilityLabel("Reset \(entity.name) base threshold color")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading))
    }

    private func entitySupportsNumericThresholdEditing(
        _ entity: DiscoveredEntity,
        configuration: MenuBarItemConfiguration
    ) -> Bool {
        if Double(entity.state.trimmingCharacters(in: .whitespacesAndNewlines)) != nil {
            return true
        }
        let thresholds = EntityDisplayDefaults.effectiveThresholds(for: entity, configuration: configuration)
        return EntityDisplayDefaults.hasThresholds(thresholds)
    }

    private func semanticStateThresholdControls(for entity: DiscoveredEntity) -> some View {
        let configuration = snapshot.effectiveMenuBarItemConfiguration(for: entity)
        let thresholds = EntityDisplayDefaults.effectiveStateThresholds(for: entity, configuration: configuration)
        let currentColor = EntityDisplayDefaults.semanticStateColor(
            for: entity.state,
            entity: entity,
            configuration: configuration
        )
        let hasDefaultThresholds = EntityDisplayDefaults.hasStateThresholds(
            EntityDisplayDefaults.defaultStateThresholds(for: entity)
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if hasDefaultThresholds {
                    Button {
                        model.setStateThresholds(entity.id, thresholds: .inheritingDefaults)
                    } label: {
                        Label("Reset defaults", systemImage: "arrow.counterclockwise")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(PearchHAIconButtonStyle())
                    .disabled(configuration.stateThresholds.inheritsDefaults)
                    .accessibilityLabel("Reset \(entity.name) state threshold colors to defaults")
                }
                Button {
                    let currentState = entity.state.trimmingCharacters(in: .whitespacesAndNewlines)
                    let stem = currentState.isEmpty ? "match" : currentState.uppercased()
                    let existingMatches = Set(
                        thresholds.rules.map { $0.match.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    )
                    var nextMatch = stem
                    var suffix = 2
                    while existingMatches.contains(nextMatch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                        nextMatch = "\(stem) \(suffix)"
                        suffix += 1
                    }
                    updateStateThresholdRules(for: entity.id, thresholds: thresholds) { next in
                        next.append(StateThresholdRule(match: nextMatch, color: ValueThresholds.warningColor))
                    }
                } label: {
                    Label("Add threshold", systemImage: "plus.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                }
                .buttonStyle(PearchHAIconButtonStyle(prominentOnHover: true))
                .accessibilityLabel("Add state threshold for \(entity.name)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                semanticThresholdSwatch(currentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entity.state.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Current state" : entity.state)
                    Text("Current value")
                        .pearchHAFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            ForEach(Array(thresholds.rules.enumerated()), id: \.offset) { index, rule in
                stateThresholdRuleRow(
                    entity: entity,
                    thresholds: thresholds,
                    rule: rule,
                    index: index
                )
            }
            HStack(spacing: 8) {
                ColorPicker(
                    "Base color",
                    selection: stateThresholdBaseColorBinding(for: entity.id, thresholds: thresholds),
                    supportsOpacity: false
                )
                .labelsHidden()
                .frame(width: 34)
                .accessibilityLabel("\(entity.name) base state threshold color")

                Text("Base")
                    .foregroundStyle(.secondary)

                Spacer(minLength: 0)

                if thresholds.baseColor != nil {
                    Button {
                        setStateThresholdBaseColor(nil, for: entity.id, thresholds: thresholds)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(PearchHACircularIconButtonStyle())
                    .controlSize(.small)
                    .help("Reset base to automatic semantic fallback")
                    .accessibilityLabel("Reset \(entity.name) base state threshold color")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func semanticThresholdSwatch(_ accent: PearchHAAccentColor) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(PearchHATheme.color(for: accent))
            .frame(width: 28, height: 16)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }

    private func stateThresholdRuleRow(
        entity: DiscoveredEntity,
        thresholds: StateThresholds,
        rule: StateThresholdRule,
        index: Int
    ) -> some View {
        HStack(spacing: 8) {
            ColorPicker(
                "Threshold color",
                selection: stateThresholdRuleColorBinding(for: entity.id, thresholds: thresholds, rule: rule),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: 34)
            .accessibilityLabel("\(entity.name) state threshold \(index + 1) color")

            ThresholdMatchField(
                placeholder: "state",
                value: rule.match
            ) { newValue in
                guard !newValue.isEmpty else {
                    return
                }
                updateStateThresholdRules(for: entity.id, thresholds: thresholds) { next in
                    if let position = next.firstIndex(of: rule) {
                        next[position] = StateThresholdRule(match: newValue, color: rule.color)
                    }
                }
            }
            .frame(width: 120 * displayPreferences.textSize.scale)
            .accessibilityLabel("\(entity.name) state threshold \(index + 1) match")

            Spacer(minLength: 0)

            Button {
                updateStateThresholdRules(for: entity.id, thresholds: thresholds) { next in
                    if let position = next.firstIndex(of: rule) {
                        next.remove(at: position)
                    }
                }
            } label: {
                Image(systemName: "trash")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(PearchHACircularIconButtonStyle())
            .controlSize(.small)
            .help("Delete threshold")
            .accessibilityLabel("Delete \(entity.name) state threshold \(index + 1)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One threshold step row, Grafana style: `[color well] >= [value] [delete]`.
    private func thresholdStepRow(
        entity: DiscoveredEntity,
        thresholds: ValueThresholds,
        step: ThresholdStep,
        index: Int
    ) -> some View {
        HStack(spacing: 8) {
            ColorPicker(
                "Threshold color",
                selection: thresholdStepColorBinding(for: entity.id, thresholds: thresholds, step: step),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: 34)
            .accessibilityLabel("\(entity.name) threshold \(index + 1) color")

            Text("\u{2265}")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            ThresholdBoundField(
                placeholder: "value",
                value: step.value,
                onCommit: { newValue in
                    guard let newValue else {
                        return
                    }
                    updateThresholdSteps(for: entity.id, thresholds: thresholds) { next in
                        if let position = next.firstIndex(of: step) {
                            next[position] = ThresholdStep(value: newValue, color: step.color)
                        }
                    }
                }
            )
            .frame(width: 72 * displayPreferences.textSize.scale)
            .accessibilityLabel("\(entity.name) threshold \(index + 1) value")

            Spacer(minLength: 0)

            Button {
                updateThresholdSteps(for: entity.id, thresholds: thresholds) { next in
                    if let position = next.firstIndex(of: step) {
                        next.remove(at: position)
                    }
                }
            } label: {
                Image(systemName: "trash")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(PearchHACircularIconButtonStyle())
            .controlSize(.small)
            .help("Delete threshold")
            .accessibilityLabel("Delete \(entity.name) threshold \(index + 1)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func thresholdStepColorBinding(
        for id: EntityID,
        thresholds: ValueThresholds,
        step: ThresholdStep
    ) -> Binding<Color> {
        Binding(
            get: {
                PearchHATheme.color(for: step.color)
            },
            set: { newColor in
                guard let accent = accentColor(from: newColor) else {
                    return
                }
                updateThresholdSteps(for: id, thresholds: thresholds) { next in
                    if let position = next.firstIndex(of: step) {
                        next[position] = ThresholdStep(value: step.value, color: accent)
                    }
                }
            }
        )
    }

    private func thresholdBaseColorBinding(
        for id: EntityID,
        thresholds: ValueThresholds
    ) -> Binding<Color> {
        Binding(
            get: {
                thresholds.baseColor.map(PearchHATheme.color(for:)) ?? PearchHATheme.accent
            },
            set: { newColor in
                guard let accent = accentColor(from: newColor) else {
                    return
                }
                setThresholdBaseColor(accent, for: id, thresholds: thresholds)
            }
        )
    }

    private func stateThresholdRuleColorBinding(
        for id: EntityID,
        thresholds: StateThresholds,
        rule: StateThresholdRule
    ) -> Binding<Color> {
        Binding(
            get: {
                PearchHATheme.color(for: rule.color)
            },
            set: { newColor in
                guard let accent = accentColor(from: newColor) else {
                    return
                }
                updateStateThresholdRules(for: id, thresholds: thresholds) { next in
                    if let position = next.firstIndex(of: rule) {
                        next[position] = StateThresholdRule(match: rule.match, color: accent)
                    }
                }
            }
        )
    }

    private func stateThresholdBaseColorBinding(
        for id: EntityID,
        thresholds: StateThresholds
    ) -> Binding<Color> {
        Binding(
            get: {
                thresholds.baseColor.map(PearchHATheme.color(for:)) ?? PearchHATheme.accent
            },
            set: { newColor in
                guard let accent = accentColor(from: newColor) else {
                    return
                }
                setStateThresholdBaseColor(accent, for: id, thresholds: thresholds)
            }
        )
    }

    private func accentColor(from color: Color) -> PearchHAAccentColor? {
        PearchHAAccentColor(color)
    }

    private func updateThresholdSteps(
        for id: EntityID,
        thresholds: ValueThresholds,
        _ update: (inout [ThresholdStep]) -> Void
    ) {
        var next = thresholds.steps
        update(&next)
        model.setThresholds(id, thresholds: ValueThresholds(steps: next, baseColor: thresholds.baseColor))
    }

    private func setThresholdBaseColor(
        _ baseColor: PearchHAAccentColor?,
        for id: EntityID,
        thresholds: ValueThresholds
    ) {
        model.setThresholds(id, thresholds: ValueThresholds(steps: thresholds.steps, baseColor: baseColor))
    }

    private func updateStateThresholdRules(
        for id: EntityID,
        thresholds: StateThresholds,
        _ update: (inout [StateThresholdRule]) -> Void
    ) {
        var next = thresholds.rules
        update(&next)
        model.setStateThresholds(id, thresholds: StateThresholds(rules: next, baseColor: thresholds.baseColor))
    }

    private func setStateThresholdBaseColor(
        _ baseColor: PearchHAAccentColor?,
        for id: EntityID,
        thresholds: StateThresholds
    ) {
        model.setStateThresholds(id, thresholds: StateThresholds(rules: thresholds.rules, baseColor: baseColor))
    }

    private func menuBarMoveButtons(for entity: DiscoveredEntity) -> some View {
        let promotedIDs = model.snapshot.menuBarDisplayConfiguration.promotedEntityIDs
        let index = promotedIDs.firstIndex(of: entity.id)
        let canMoveUp = canReorderSelection && (index.map { $0 > promotedIDs.startIndex } ?? false)
        let canMoveDown = canReorderSelection && (index.map { $0 < promotedIDs.index(before: promotedIDs.endIndex) } ?? false)
        return HStack(spacing: 2) {
            Button {
                model.moveMenuBarEntity(entity.id, direction: .up)
            } label: {
                Image(systemName: "arrow.up.to.line")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(PearchHACircularIconButtonStyle())
            .controlSize(.small)
            .disabled(!canMoveUp)
            .help(menuBarMoveHelp(canMove: canMoveUp, boundaryReason: "Already first in menu bar"))
            .accessibilityLabel("Move \(entity.name) earlier in menu bar")
            .accessibilityHint(menuBarMoveHelp(canMove: canMoveUp, boundaryReason: "Already first in menu bar"))

            Button {
                model.moveMenuBarEntity(entity.id, direction: .down)
            } label: {
                Image(systemName: "arrow.down.to.line")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(PearchHACircularIconButtonStyle())
            .controlSize(.small)
            .disabled(!canMoveDown)
            .help(menuBarMoveHelp(canMove: canMoveDown, boundaryReason: "Already last in menu bar"))
            .accessibilityLabel("Move \(entity.name) later in menu bar")
            .accessibilityHint(menuBarMoveHelp(canMove: canMoveDown, boundaryReason: "Already last in menu bar"))
        }
    }

    private func menuBarMoveHelp(canMove: Bool, boundaryReason: String) -> String {
        model.snapshot.menuBarReorderAccessibilityHint(canMove: canMove, boundaryReason: boundaryReason)
    }

    @ViewBuilder
    private func selectionDragDrop<Row: View>(_ row: Row, item: SelectionDragItem) -> some View {
        if canReorderSelection {
            row
                .onDrag {
                    selectionDragProvider(item)
                }
                .onDrop(of: [.text], isTargeted: nil) { _ in
                    applySelectionDrop(onto: item)
                }
        } else {
            row
        }
    }

    private func selectionDragProvider(_ item: SelectionDragItem) -> NSItemProvider {
        draggedSelectionItem = item
        return NSItemProvider(object: item.providerText as NSString)
    }

    private func applySelectionDrop(onto target: SelectionDragItem) -> Bool {
        guard canReorderSelection, let draggedSelectionItem, draggedSelectionItem != target else {
            self.draggedSelectionItem = nil
            return false
        }
        defer {
            self.draggedSelectionItem = nil
        }

        switch SelectionDropTranslator().translate(source: draggedSelectionItem, target: target, tree: settingsTree) {
        case let .room(sourceID, targetID, placement):
            return model.moveRoom(sourceID, relativeTo: targetID, placement: placement)
        case let .entity(sourceID, targetID, placement):
            return model.moveEntity(sourceID, relativeTo: targetID, placement: placement)
        case .unsupported:
            return false
        }
    }

    private func selectionMoveButtons(
        up: @escaping () -> Void,
        down: @escaping () -> Void,
        upLabel: String,
        downLabel: String,
        canMoveUp: Bool,
        canMoveDown: Bool
    ) -> some View {
        HStack(spacing: 2) {
            Button(action: up) {
                Image(systemName: "chevron.up")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(PearchHACircularIconButtonStyle())
            .controlSize(.small)
            .disabled(!canMoveUp)
            .help(moveControlHelp(canMove: canMoveUp, boundaryReason: "Already first"))
            .accessibilityLabel(upLabel)
            .accessibilityHint(moveControlHelp(canMove: canMoveUp, boundaryReason: "Already first"))

            Button(action: down) {
                Image(systemName: "chevron.down")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(PearchHACircularIconButtonStyle())
            .controlSize(.small)
            .disabled(!canMoveDown)
            .help(moveControlHelp(canMove: canMoveDown, boundaryReason: "Already last"))
            .accessibilityLabel(downLabel)
            .accessibilityHint(moveControlHelp(canMove: canMoveDown, boundaryReason: "Already last"))
        }
    }

    private func moveControlHelp(canMove: Bool, boundaryReason: String) -> String {
        if !selectedRoomID.isEmpty || !entityDomain.isEmpty || entityScope != "all" {
            return "Clear filters to reorder entities and rooms"
        }
        return model.snapshot.selectionReorderAccessibilityHint(canMove: canMove, boundaryReason: boundaryReason)
    }

    /// The Entities search binding. The field edits view-local state so every
    /// keystroke stays instant; the model (whose query change rebuilds the whole
    /// snapshot and re-renders every subscriber, including the open panel) is
    /// updated after a short debounce instead of per keypress.
    private var selectionSearchBinding: Binding<String> {
        Binding(
            get: {
                entitySearchText
            },
            set: { value in
                entitySearchText = value
                searchDebounceTask?.cancel()
                searchDebounceTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    guard !Task.isCancelled else {
                        return
                    }
                    model.updateSelectionQuery(value)
                }
            }
        )
    }

    private func selectionBinding(for id: EntityID) -> Binding<Bool> {
        Binding(
            get: {
                if !model.snapshot.selectionConfiguration.isExplicit {
                    return true
                }
                return model.snapshot.selectionConfiguration.selectedEntityIDs.contains(id)
            },
            set: { isSelected in
                model.setEntity(id, isSelected: isSelected)
            }
        )
    }

    private func menuBarVisibilityBinding(for id: EntityID) -> Binding<Bool> {
        Binding(
            get: {
                snapshot.menuBarDisplayConfiguration.isPromoted(id)
            },
            set: { isVisible in
                model.setMenuBarEntity(id, isVisible: isVisible)
            }
        )
    }

    private func menuBarItemConfiguration(for id: EntityID) -> MenuBarItemConfiguration {
        snapshot.menuBarDisplayConfiguration.itemConfiguration(for: id)
    }

    private func menuBarItemBinding<Value>(
        for id: EntityID,
        get: @escaping (MenuBarItemConfiguration) -> Value,
        set: @escaping (EntityID, Value) -> Bool
    ) -> Binding<Value> {
        Binding(
            get: {
                get(menuBarItemConfiguration(for: id))
            },
            set: { value in
                _ = set(id, value)
            }
        )
    }

    private func menuBarStyleBinding(for id: EntityID) -> Binding<MenuBarDisplayStyle> {
        menuBarItemBinding(for: id, get: \.style, set: model.setMenuBarDisplayStyle)
    }

    /// The per-entity menu-bar appearance binding. Reads the per-entity override
    /// when set, otherwise the global default; writing always sets a per-entity
    /// override so the choice wins over the global default for this entity.
    private func menuBarItemAppearanceBinding(for id: EntityID) -> Binding<PearchHAMenuBarAppearance> {
        Binding(
            get: {
                menuBarItemConfiguration(for: id).appearance
                    ?? displayPreferences.menuBarAppearance
            },
            set: { appearance in
                model.setMenuBarAppearance(id, appearance: appearance)
            }
        )
    }

    private func coverControlModeBinding(for id: EntityID) -> Binding<CoverControlMode> {
        menuBarItemBinding(for: id, get: \.coverControlMode, set: model.setCoverControlMode)
    }

    private func displayUnitBinding(for id: EntityID) -> Binding<ValueUnit?> {
        Binding(
            get: {
                menuBarItemConfiguration(for: id).displayUnit
            },
            set: { unit in
                model.setDisplayUnit(id, displayUnit: unit)
            }
        )
    }

    private func displayMinBinding(for id: EntityID) -> Binding<String> {
        Binding(
            get: {
                menuBarItemConfiguration(for: id).minValue
                    .map { PearchHABoundsField.text(for: $0) } ?? ""
            },
            set: { text in
                let configuration = menuBarItemConfiguration(for: id)
                model.setDisplayBounds(id, minValue: PearchHABoundsField.value(from: text), maxValue: configuration.maxValue)
            }
        )
    }

    private func displayMaxBinding(for id: EntityID) -> Binding<String> {
        Binding(
            get: {
                menuBarItemConfiguration(for: id).maxValue
                    .map { PearchHABoundsField.text(for: $0) } ?? ""
            },
            set: { text in
                let configuration = menuBarItemConfiguration(for: id)
                model.setDisplayBounds(id, minValue: configuration.minValue, maxValue: PearchHABoundsField.value(from: text))
            }
        )
    }

    private func menuBarLabelBinding(for id: EntityID) -> Binding<Bool> {
        menuBarItemBinding(for: id, get: \.showsLabel, set: model.setMenuBarShowsLabel)
    }

    private func menuBarUnitBinding(for id: EntityID) -> Binding<Bool> {
        menuBarItemBinding(for: id, get: \.showsUnit, set: model.setMenuBarShowsUnit)
    }

    private func menuBarDecimalsBinding(for id: EntityID) -> Binding<Int> {
        menuBarItemBinding(for: id, get: \.maximumFractionDigits, set: model.setMenuBarMaximumFractionDigits)
    }

    private func menuBarHistoryRangeBinding(for id: EntityID) -> Binding<HistoryRange?> {
        menuBarItemBinding(for: id, get: \.defaultHistoryRange, set: model.setMenuBarDefaultHistoryRange)
    }

    private func menuBarTotalModeBinding(for id: EntityID) -> Binding<MenuBarTotalMode> {
        Binding(
            get: {
                let configuration = menuBarItemConfiguration(for: id)
                if let totalEntityID = configuration.totalEntityID {
                    return .entity(totalEntityID)
                }
                if configuration.absoluteTotal != nil {
                    return .absolute
                }
                return .none
            },
            set: { mode in
                let configuration = menuBarItemConfiguration(for: id)
                switch mode {
                case .none:
                    model.setMenuBarTotalEntityID(id, totalEntityID: nil)
                case .absolute:
                    model.setMenuBarAbsoluteTotal(id, total: configuration.absoluteTotal ?? 100)
                case let .entity(totalEntityID):
                    model.setMenuBarTotalEntityID(id, totalEntityID: totalEntityID)
                }
            }
        )
    }

    private func menuBarAbsoluteTotalBinding(for id: EntityID) -> Binding<Double> {
        menuBarItemBinding(
            for: id,
            get: { $0.absoluteTotal ?? 100 },
            set: { id, total in
                model.setMenuBarAbsoluteTotal(id, total: max(1, total))
            }
        )
    }

    private func menuBarTotalCandidates(for source: DiscoveredEntity) -> [DiscoveredEntity] {
        model.snapshot.availableRooms
            .flatMap(\.entities)
            .filter { entity in
                entity.id != source.id
                    && menuBarNumericState(entity.state) != nil
                    && menuBarUnitsAreCompatible(source.unit, entity.unit)
            }
    }

    private func menuBarCanUseGaugeTotal(for entity: DiscoveredEntity) -> Bool {
        menuBarNumericState(entity.state) != nil && !menuBarIsPercentUnit(entity.unit)
    }

    private func menuBarNumericState(_ state: String) -> Double? {
        Double(state.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func menuBarIsPercentUnit(_ unit: String?) -> Bool {
        menuBarNormalizedUnit(unit) == "%"
    }

    private func menuBarUnitsAreCompatible(_ sourceUnit: String?, _ totalUnit: String?) -> Bool {
        menuBarNormalizedUnit(sourceUnit) == menuBarNormalizedUnit(totalUnit)
    }

    private func menuBarNormalizedUnit(_ unit: String?) -> String? {
        let trimmed = unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

}

/// A grouped count of entities sharing one unhealthy status, for the
/// Diagnostics entity-health summary.
private struct EntityHealthGroup {
    let label: String
    let count: Int
    let systemImage: String
}

/// A deduped, capped report of unhealthy visible entities for Diagnostics.
///
/// `warningCount` matches the dashboard summary's count of
/// unavailable/unknown/stale values. `visibleGroups` is capped so a large fleet
/// shows a short summary; `hiddenCount` carries the remainder behind an "and N
/// more" affordance.
private struct EntityHealthReport {
    let totalVisible: Int
    let warningCount: Int
    let visibleGroups: [EntityHealthGroup]
    let hiddenCount: Int
}

/// Locale-independent parsing and display for the per-entity min/max bound
/// fields. Empty or unparsable text clears the bound.
private enum PearchHABoundsField {
    static func value(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        return Double(trimmed)
    }

    static func text(for value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}

/// The curated SF Symbol catalog offered by the per-entity dashboard icon
/// picker, grouped by home-automation theme. Symbols are limited to names
/// available on macOS 13 so a picked icon always renders.
public enum PearchHAEntityIconCatalog {
    /// One themed group of the picker.
    public struct Section: Sendable {
        public let title: String
        public let symbols: [String]
    }

    /// The picker's sections, in display order.
    public static let sections: [Section] = [
        Section(title: String(localized: "Climate"), symbols: [
            "thermometer.medium", "thermometer.sun", "thermometer.snowflake", "humidity",
            "wind", "snowflake", "flame", "drop", "drop.degreesign", "sun.max", "moon", "cloud.rain"
        ]),
        Section(title: String(localized: "Energy & power"), symbols: [
            "bolt", "bolt.fill", "bolt.circle", "bolt.slash", "battery.100", "battery.50",
            "battery.25", "powerplug", "poweroutlet.type.f", "gauge.with.dots.needle.67percent", "leaf", "ev.charger"
        ]),
        Section(title: String(localized: "Lights & switches"), symbols: [
            "lightbulb", "lightbulb.fill", "lightbulb.2", "lamp.desk", "lamp.floor",
            "lamp.ceiling", "light.recessed", "switch.2", "togglepower", "dial.low", "dial.high"
        ]),
        Section(title: String(localized: "Security & access"), symbols: [
            "lock", "lock.open", "lock.shield", "key", "shield", "shield.checkered",
            "eye", "video", "bell", "bell.badge", "exclamationmark.triangle", "hand.raised"
        ]),
        Section(title: String(localized: "Doors, windows & covers"), symbols: [
            "door.left.hand.closed", "door.left.hand.open", "door.garage.closed", "door.garage.open",
            "window.vertical.closed", "window.vertical.open", "blinds.vertical.closed", "blinds.horizontal.closed",
            "curtains.closed", "curtains.open"
        ]),
        Section(title: String(localized: "Rooms & appliances"), symbols: [
            "sofa", "bed.double", "bathtub", "shower", "toilet", "refrigerator", "oven",
            "microwave", "dishwasher", "washer", "dryer", "stove", "sink", "chair.lounge"
        ]),
        Section(title: String(localized: "Media & network"), symbols: [
            "tv", "hifispeaker", "homepod", "music.note", "speaker.wave.2", "wifi",
            "wifi.router", "antenna.radiowaves.left.and.right", "network", "server.rack", "externaldrive", "printer"
        ]),
        Section(title: String(localized: "Motion & presence"), symbols: [
            "figure.walk", "figure.run", "person", "person.2", "person.3", "pawprint",
            "car", "bicycle", "location", "map", "house", "building.2"
        ]),
        Section(title: String(localized: "Measurements"), symbols: [
            "gauge.medium", "speedometer", "chart.line.uptrend.xyaxis", "chart.bar", "waveform.path.ecg",
            "timer", "clock", "calendar", "number", "percent", "ruler", "scalemass"
        ]),
        Section(title: String(localized: "General"), symbols: [
            "sensor.tag.radiowaves.forward", "dot.radiowaves.left.and.right", "cpu", "memorychip",
            "fanblades", "sparkles", "star", "heart", "checkmark.circle", "xmark.circle", "questionmark.circle", "info.circle"
        ])
    ]

    /// Every symbol in the catalog, flattened in section order.
    public static var allSymbols: [String] {
        sections.flatMap(\.symbols)
    }
}

/// A numeric threshold bound editor: commits on Return or focus loss, an empty
/// field means an open bound, and non-numeric input restores the prior value.
struct ThresholdBoundField: View {
    let placeholder: String
    let value: Double?
    let onCommit: (Double?) -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .focused($isFocused)
            .onAppear {
                text = Self.label(for: value)
            }
            .onChange(of: value) { newValue in
                if !isFocused {
                    text = Self.label(for: newValue)
                }
            }
            .onSubmit(commit)
            .onChange(of: isFocused) { focused in
                if !focused {
                    commit()
                }
            }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            onCommit(nil)
            return
        }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        if let parsed = Double(normalized) {
            onCommit(parsed)
        } else {
            text = Self.label(for: value)
        }
    }

    private static func label(for value: Double?) -> String {
        guard let value else {
            return ""
        }
        if value == value.rounded() && abs(value) < 1_000_000_000 {
            return String(Int(value))
        }
        return String(value)
    }
}

/// A text editor for non-numeric threshold matches. Empty or whitespace-only
/// edits revert to the prior stored match instead of creating a blank rule.
struct ThresholdMatchField: View {
    let placeholder: String
    let value: String
    let onCommit: (String) -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onAppear {
                text = value
            }
            .onChange(of: value) { newValue in
                if !isFocused {
                    text = newValue
                }
            }
            .onSubmit(commit)
            .onChange(of: isFocused) { focused in
                if !focused {
                    commit()
                }
            }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            text = value
            return
        }
        text = trimmed
        onCommit(trimmed)
    }
}

/// The fill outline of one room-card segment: a rectangle whose top and/or
/// bottom corners round to the card radius, so first/middle/last rows tile
/// into a single card silhouette.
struct SelectionRoomSegmentShape: Shape {
    let radius: CGFloat
    let roundsTop: Bool
    let roundsBottom: Bool

    func path(in rect: CGRect) -> Path {
        let topRadius = roundsTop ? min(radius, min(rect.width, rect.height) / 2) : 0
        let bottomRadius = roundsBottom ? min(radius, min(rect.width, rect.height) / 2) : 0
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - bottomRadius))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + topRadius))
        if topRadius > 0 {
            path.addArc(
                center: CGPoint(x: rect.minX + topRadius, y: rect.minY + topRadius),
                radius: topRadius,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        }
        path.addLine(to: CGPoint(x: rect.maxX - topRadius, y: rect.minY))
        if topRadius > 0 {
            path.addArc(
                center: CGPoint(x: rect.maxX - topRadius, y: rect.minY + topRadius),
                radius: topRadius,
                startAngle: .degrees(270),
                endAngle: .degrees(0),
                clockwise: false
            )
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRadius))
        if bottomRadius > 0 {
            path.addArc(
                center: CGPoint(x: rect.maxX - bottomRadius, y: rect.maxY - bottomRadius),
                radius: bottomRadius,
                startAngle: .degrees(0),
                endAngle: .degrees(90),
                clockwise: false
            )
        }
        path.addLine(to: CGPoint(x: rect.minX + bottomRadius, y: rect.maxY))
        if bottomRadius > 0 {
            path.addArc(
                center: CGPoint(x: rect.minX + bottomRadius, y: rect.maxY - bottomRadius),
                radius: bottomRadius,
                startAngle: .degrees(90),
                endAngle: .degrees(180),
                clockwise: false
            )
        }
        path.closeSubpath()
        return path
    }
}

/// The stroked border of one room-card segment: always the two side edges,
/// plus the top edge (with corners) on the first row and the bottom edge on
/// the last, so joints between stacked segments never draw a horizontal line
/// through the card.
struct SelectionRoomSegmentBorderShape: Shape {
    let radius: CGFloat
    let roundsTop: Bool
    let roundsBottom: Bool

    func path(in rect: CGRect) -> Path {
        let topRadius = roundsTop ? min(radius, min(rect.width, rect.height) / 2) : 0
        let bottomRadius = roundsBottom ? min(radius, min(rect.width, rect.height) / 2) : 0
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - bottomRadius))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + topRadius))
        if roundsTop {
            path.addArc(
                center: CGPoint(x: rect.minX + topRadius, y: rect.minY + topRadius),
                radius: topRadius,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.maxX - topRadius, y: rect.minY))
            path.addArc(
                center: CGPoint(x: rect.maxX - topRadius, y: rect.minY + topRadius),
                radius: topRadius,
                startAngle: .degrees(270),
                endAngle: .degrees(0),
                clockwise: false
            )
        } else {
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRadius))
        if roundsBottom {
            path.addArc(
                center: CGPoint(x: rect.maxX - bottomRadius, y: rect.maxY - bottomRadius),
                radius: bottomRadius,
                startAngle: .degrees(0),
                endAngle: .degrees(90),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.minX + bottomRadius, y: rect.maxY))
            path.addArc(
                center: CGPoint(x: rect.minX + bottomRadius, y: rect.maxY - bottomRadius),
                radius: bottomRadius,
                startAngle: .degrees(90),
                endAngle: .degrees(180),
                clockwise: false
            )
        }
        return path
    }
}

/// A compact integer field committing on Return or blur, used for whole-number
/// display preferences (for example the per-room row limit). Non-numeric input
/// reverts to the last committed value; the field never commits garbage.
struct SettingsIntegerField: View {
    let placeholder: String
    let value: Int
    let onCommit: (Int) -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .focused($isFocused)
            .onAppear {
                text = String(value)
            }
            .onChange(of: value) { newValue in
                if !isFocused {
                    text = String(newValue)
                }
            }
            .onSubmit(commit)
            .onChange(of: isFocused) { focused in
                if !focused {
                    commit()
                }
            }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            onCommit(parsed)
            text = String(parsed)
        } else {
            text = String(value)
        }
    }
}
