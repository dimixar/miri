import CoreGraphics
import Foundation

enum WindowBehavior: String, Codable, Hashable {
    case tile
    case float
    case ignore
}

enum FocusAlignment: String, Codable, Hashable {
    case `default`
    case centered
    case centeredSmart = "centered_smart"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        switch value {
        case "default", "left", "smart":
            self = .default
        case "centered", "center":
            self = .centered
        case "centered_smart":
            self = .centeredSmart
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown focus alignment '\(value)'"
            )
        }
    }
}

enum NewWindowPosition: String, Codable, Hashable {
    case intelligent
    case beforeActive = "before_active"
    case afterActive = "after_active"
    case end
}

enum AnimationCurve: String, Codable, Hashable {
    case smooth
    case snappy
    case linear
}

enum AnimationStrategy: String, Codable, Hashable {
    case snapshot
    case off

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "off":
            self = .off
        case "snapshot", "smooth_ax", "snappy":
            self = .snapshot
        default:
            self = .snapshot
        }
    }
}

enum WorkspaceBarOverflowStyle: String, Codable, Hashable {
    case plusCount = "plus_count"
    case dotsCount = "dots_count"
    case chevron
    case none
}

enum WorkspaceBarActiveStyle: String, Codable, Hashable {
    case braces
    case filledPointer = "filled_pointer"
    case filledDot = "filled_dot"
    case squareBrackets = "square_brackets"
    case angleBrackets = "angle_brackets"
    case outline
    case filledOutline = "filled_outline"

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "braces":
            self = .braces
        case "filled_pointer":
            self = .filledPointer
        case "filled_dot":
            self = .filledDot
        case "square_brackets":
            self = .squareBrackets
        case "angle_brackets":
            self = .angleBrackets
        case "outline":
            self = .outline
        case "filled_outline":
            self = .filledOutline
        case "bold", "underline":
            self = .braces
        default:
            self = .braces
        }
    }
}

enum WorkspaceBarCenterStyle: String, Codable, Hashable {
    case delimiter
    case border
    case filledBorder = "filled_border"
}

enum LayoutFullscreenMode: String, Codable, Hashable {
    case perWorkspace = "per_workspace"
    case perWindow = "per_window"
}

enum FullscreenVerticalNavigation: String, Codable, Hashable {
    case switchWorkspaces = "switch_workspaces"
    case focusWindowsFirst = "focus_windows_first"
}

enum WidthResizeMode: String, Codable, Hashable {
    case `default`
    case intelligent
}

enum KeyboardShortcutBackend: String, Codable, Hashable {
    case eventTap = "event_tap"
    case registeredHotKeys = "registered_hot_keys"
}

struct LoadedMiriConfig {
    var config: MiriConfig
    var sourceURL: URL?
    var sourceModificationDate: Date?
}

struct MiriConfig: Codable {
    var defaultWidthRatio: CGFloat
    var presetWidthRatios: [CGFloat]?
    var rowsPerColumn: Int?
    var heightPresetRatios: [CGFloat]?
    var workspaceBoundaryHoldMS: Int?
    var layoutFullscreenMode: LayoutFullscreenMode?
    var fullscreenVerticalNavigation: FullscreenVerticalNavigation?
    var animationDurationMS: Int?
    var keyboardAnimationMS: Int?
    var moveColumnAnimationMS: Int?
    var widthAnimationMS: Int?
    var animationCurve: AnimationCurve?
    var animationStrategy: AnimationStrategy?
    var snapshotAnimationSpeed: Int?
    var animationFPS: Int?
    var animationPixelThreshold: CGFloat?
    var workspaceAutoBackAndForth: Bool?
    var minimumWorkspaceCount: Int?
    var focusAlignment: FocusAlignment?
    var newWindowPosition: NewWindowPosition?
    var dragScrollSpeedPercent: Int?
    var manualFloatingOutlineEnabled: Bool?
    var manualFloatingOutlineThickness: Int?
    var innerGap: CGFloat?
    var outerGap: CGFloat?
    var parkedSliverWidth: CGFloat?
    var keyboardShortcutBackend: KeyboardShortcutBackend?
    var axCreatedPlaceholderProbeCooldownMS: Int?
    var activeRescanEnabled: Bool?
    var activeRescanBundleIDs: [String]?
    var excludedKeybindings: [String]?
    var keybindings: [String: [String]]?
    var windowReconciliationIntervalMS: Int?
    var likelyFullscreenTransitionGraceMS: Int?
    var fullscreenSpaceChangeGuardMS: Int?
    var logicalSpaceAutosaveIntervalMinutes: Int?
    var restoreOnExit: Bool?
    var persistLayout: Bool?
    var statePath: String?
    var debugLogging: Bool?
    var widthResizeMode: WidthResizeMode?
    var workspaceBarUseCustomColors: Bool?
    var workspaceBarHighlightColor: String?
    var workspaceBarVisibleIconCount: Int?
    var workspaceBarOverflowStyle: WorkspaceBarOverflowStyle?
    var workspaceBarShowFullscreen: Bool?
    var workspaceBarActiveStyle: WorkspaceBarActiveStyle?
    var workspaceBarCenterStyle: WorkspaceBarCenterStyle?
    var workspaceBarDelimiterColor: String?
    var workspaceBarCenterBorderOutset: Int?
    var workspaceBarCenterBorderThickness: Int?
    var rules: [WindowRule]

    static let fallback = MiriConfig(
        defaultWidthRatio: 0.67,
        presetWidthRatios: [0.33, 0.5, 0.67, 1.0],
        rowsPerColumn: 1,
        heightPresetRatios: [0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75],
        workspaceBoundaryHoldMS: 750,
        layoutFullscreenMode: .perWorkspace,
        fullscreenVerticalNavigation: .switchWorkspaces,
        animationDurationMS: nil,
        keyboardAnimationMS: nil,
        moveColumnAnimationMS: nil,
        widthAnimationMS: nil,
        animationCurve: nil,
        animationStrategy: .snapshot,
        snapshotAnimationSpeed: 50,
        animationFPS: 60,
        animationPixelThreshold: 0.5,
        workspaceAutoBackAndForth: false,
        minimumWorkspaceCount: 1,
        focusAlignment: .default,
        newWindowPosition: .intelligent,
        dragScrollSpeedPercent: 100,
        manualFloatingOutlineEnabled: true,
        manualFloatingOutlineThickness: 2,
        innerGap: 0,
        outerGap: 0,
        parkedSliverWidth: 1,
        keyboardShortcutBackend: .eventTap,
        axCreatedPlaceholderProbeCooldownMS: 1000,
        activeRescanEnabled: true,
        activeRescanBundleIDs: ["notion.id"],
        excludedKeybindings: ["cmd+shift+5"],
        keybindings: defaultKeybindings,
        windowReconciliationIntervalMS: 60000,
        likelyFullscreenTransitionGraceMS: 1500,
        fullscreenSpaceChangeGuardMS: 1500,
        logicalSpaceAutosaveIntervalMinutes: 30,
        restoreOnExit: true,
        persistLayout: true,
        statePath: nil,
        debugLogging: false,
        widthResizeMode: .default,
        workspaceBarUseCustomColors: false,
        workspaceBarHighlightColor: "#5FFF84",
        workspaceBarVisibleIconCount: 6,
        workspaceBarOverflowStyle: .chevron,
        workspaceBarShowFullscreen: true,
        workspaceBarActiveStyle: .outline,
        workspaceBarCenterStyle: .filledBorder,
        workspaceBarDelimiterColor: "#D7D4D8",
        workspaceBarCenterBorderOutset: 5,
        workspaceBarCenterBorderThickness: 1,
        rules: [
            WindowRule(bundleID: "com.apple.finder", behavior: .ignore),
        ]
    )

    static let defaultKeybindings: [String: [String]] = [
        "toggle_workspace_fullscreen": ["lalt+shift+f"],
        "toggle_window_floating": ["lalt+ctrl+f"],
        "focus_workspace_1": ["lalt+1"],
        "focus_workspace_2": ["lalt+2"],
        "focus_workspace_3": ["lalt+3"],
        "focus_workspace_4": ["lalt+4"],
        "focus_workspace_5": ["lalt+5"],
        "focus_workspace_6": ["lalt+6"],
        "focus_workspace_7": ["lalt+7"],
        "focus_workspace_8": ["lalt+8"],
        "focus_workspace_9": ["lalt+9"],
        "focus_previous_workspace": ["lalt+0"],
        "workspace_down": [],
        "workspace_up": [],
        "row_down": ["lalt+j"],
        "row_up": ["lalt+k"],
        "move_window_down": ["lalt+shift+j"],
        "move_window_up": ["lalt+shift+k"],
        "move_window_left": ["lalt+shift+h"],
        "move_window_right": ["lalt+shift+l"],
        "cycle_height_preset_backward": ["lalt+ctrl+j"],
        "cycle_height_preset_forward": ["lalt+ctrl+k"],
        "column_left": ["lalt+h"],
        "column_right": ["lalt+l"],
        "column_first": ["lalt+[", "lalt+home"],
        "column_last": ["lalt+]", "lalt+end"],
        "move_column_to_workspace_1": ["lalt+shift+1"],
        "move_column_to_workspace_2": ["lalt+shift+2"],
        "move_column_to_workspace_3": ["lalt+shift+3"],
        "move_column_to_workspace_4": ["lalt+shift+4"],
        "move_column_to_workspace_5": ["lalt+shift+5"],
        "move_column_to_workspace_6": ["lalt+shift+6"],
        "move_column_to_workspace_7": ["lalt+shift+7"],
        "move_column_to_workspace_8": ["lalt+shift+8"],
        "move_column_to_workspace_9": ["lalt+shift+9"],
        "move_column_down": [],
        "move_column_up": [],
        "move_column_left": [],
        "move_column_right": [],
        "move_column_to_first": ["lalt+shift+[", "lalt+shift+home"],
        "move_column_to_last": ["lalt+shift+]", "lalt+shift+end"],
        "cycle_width_preset_backward": ["lalt+ctrl+h"],
        "cycle_width_preset_forward": ["lalt+ctrl+l"],
        "nudge_width_narrower": ["lalt+ctrl+-"],
        "nudge_width_wider": ["lalt+ctrl+="],
        "cycle_all_width_presets_backward": ["lalt+ctrl+shift+h"],
        "cycle_all_width_presets_forward": ["lalt+ctrl+shift+l"],
        "nudge_all_widths_narrower": ["lalt+ctrl+shift+-"],
        "nudge_all_widths_wider": ["lalt+ctrl+shift+="],
    ]

    static func modificationDate(for url: URL) -> Date? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return attributes[.modificationDate] as? Date
    }

    static func normalize(_ loadedConfig: MiriConfig) -> MiriConfig {
        var config = loadedConfig
        config.focusAlignment = config.focusAlignment ?? .default
        config.defaultWidthRatio = config.defaultWidthRatio.clampedWidthRatio
        config.presetWidthRatios = normalizeWidthPresets(config.presetWidthRatios)
        config.rowsPerColumn = config.rowsPerColumn.map { min(max($0, 1), 3) }
        config.heightPresetRatios = normalizeHeightPresets(config.heightPresetRatios)
        config.workspaceBoundaryHoldMS = config.workspaceBoundaryHoldMS.map { min(max($0, 10), 2000) }
        config.animationDurationMS = config.animationDurationMS.map { min(max($0, 0), 500) }
        config.keyboardAnimationMS = config.keyboardAnimationMS.map { min(max($0, 0), 500) }
        config.moveColumnAnimationMS = config.moveColumnAnimationMS.map { min(max($0, 0), 500) }
        config.widthAnimationMS = config.widthAnimationMS.map { min(max($0, 0), 500) }
        config.snapshotAnimationSpeed = config.snapshotAnimationSpeed.map { min(max($0, 1), 100) }
        config.animationFPS = config.animationFPS.map { min(max($0, 1), 120) }
        config.animationPixelThreshold = config.animationPixelThreshold.map { min(max($0, 0), 32) }
        config.minimumWorkspaceCount = config.minimumWorkspaceCount.map { min(max($0, 1), 9) }
        config.dragScrollSpeedPercent = config.dragScrollSpeedPercent.map { min(max($0, 25), 500) }
        config.manualFloatingOutlineThickness = config.manualFloatingOutlineThickness.map { min(max($0, 1), 10) }
        config.innerGap = config.innerGap.map { min(max($0, 0), 96) }
        config.outerGap = config.outerGap.map { min(max($0, 0), 96) }
        config.parkedSliverWidth = config.parkedSliverWidth.map { min(max($0, 0), 32) }
        config.windowReconciliationIntervalMS = config.windowReconciliationIntervalMS.map { min(max($0, 5000), 300000) }
        config.activeRescanBundleIDs = normalizeBundleIDs(config.activeRescanBundleIDs)
        config.likelyFullscreenTransitionGraceMS = config.likelyFullscreenTransitionGraceMS.map { min(max($0, 100), 2000) }
        config.fullscreenSpaceChangeGuardMS = config.fullscreenSpaceChangeGuardMS.map { min(max($0, 100), 3000) }
        config.logicalSpaceAutosaveIntervalMinutes = config.logicalSpaceAutosaveIntervalMinutes.map { min(max($0, 1), 60) }
        config.workspaceBarVisibleIconCount = config.workspaceBarVisibleIconCount.map { min(max($0, 1), 6) }
        config.workspaceBarCenterBorderOutset = config.workspaceBarCenterBorderOutset.map { min(max($0, 0), 5) }
        config.workspaceBarCenterBorderThickness = config.workspaceBarCenterBorderThickness.map { min(max($0, 1), 3) }
        config.rules = config.rules.map { rule in
            var rule = rule
            rule.widthRatio = rule.widthRatio.map(\.clampedWidthRatio)
            rule.workspace = rule.workspace.map { min(max($0, 1), 99) }
            return rule
        }
        return config
    }

    static func migrateLegacyFocusAlignmentIfNeeded(
        _ config: MiriConfig,
        originalData: Data,
        at url: URL,
        logErrors: Bool
    ) {
        guard let object = try? JSONSerialization.jsonObject(with: originalData) as? [String: Any] else {
            return
        }
        let legacyValues = Set(["left", "center", "smart"])
        let hasLegacyAlignment = (object["focus_alignment"] as? String).map(legacyValues.contains) ?? false
        let hasLegacyCenteringKey = object["center_focused_column"] != nil
        guard hasLegacyAlignment || hasLegacyCenteringKey else {
            return
        }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let migratedData = try encoder.encode(config)
            try migratedData.write(to: url, options: [.atomic])
            print("miri: migrated focus alignment config \(url.path)")
        } catch {
            if logErrors {
                fputs("miri: failed to migrate focus alignment config \(url.path): \(error)\n", stderr)
            }
        }
    }

    private static func normalizeWidthPresets(_ presets: [CGFloat]?) -> [CGFloat]? {
        guard let presets else {
            return nil
        }

        let sorted = presets
            .filter(\.isFinite)
            .map(\.clampedManualWidthRatio)
            .sorted()
        var unique: [CGFloat] = []
        for preset in sorted where unique.last.map({ abs($0 - preset) >= 0.005 }) ?? true {
            unique.append(preset)
        }
        return unique.isEmpty ? nil : unique
    }

    private static func normalizeHeightPresets(_ presets: [CGFloat]?) -> [CGFloat]? {
        guard let presets else {
            return nil
        }

        let sorted = presets.filter { $0.isFinite && $0 > 0 && $0 < 1 }.sorted()
        var unique: [CGFloat] = []
        for preset in sorted where unique.last.map({ abs($0 - preset) >= 0.005 }) ?? true {
            unique.append(preset)
        }
        return unique.isEmpty ? nil : unique
    }

    static func normalizeBundleIDs(_ bundleIDs: [String]?) -> [String]? {
        guard let bundleIDs else {
            return nil
        }

        var unique: [String] = []
        for bundleID in bundleIDs {
            let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, !unique.contains(normalized) else {
                continue
            }
            unique.append(normalized)
        }
        return unique
    }

    static func configCandidates() -> [URL] {
        var urls: [URL] = []

        if let path = ProcessInfo.processInfo.environment["MIRI_CONFIG"], !path.isEmpty {
            urls.append(URL(fileURLWithPath: NSString(string: path).expandingTildeInPath))
        }

        urls.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("miri.config.json"))

        let xdgConfig = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
            .map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        urls.append(xdgConfig.appendingPathComponent("miri/config.json"))

        return urls
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case defaultWidthRatio = "default_width_ratio"
        case presetWidthRatios = "preset_width_ratios"
        case rowsPerColumn = "rows_per_column"
        case heightPresetRatios = "height_preset_ratios"
        case workspaceBoundaryHoldMS = "workspace_boundary_hold_ms"
        case layoutFullscreenMode = "layout_fullscreen_mode"
        case fullscreenVerticalNavigation = "fullscreen_vertical_navigation"
        case animationDurationMS = "animation_duration_ms"
        case keyboardAnimationMS = "keyboard_animation_ms"
        case moveColumnAnimationMS = "move_column_animation_ms"
        case widthAnimationMS = "width_animation_ms"
        case animationCurve = "animation_curve"
        case animationStrategy = "animation_strategy"
        case snapshotAnimationSpeed = "snapshot_animation_speed"
        case animationFPS = "animation_fps"
        case animationPixelThreshold = "animation_pixel_threshold"
        case workspaceAutoBackAndForth = "workspace_auto_back_and_forth"
        case minimumWorkspaceCount = "minimum_workspace_count"
        case focusAlignment = "focus_alignment"
        case newWindowPosition = "new_window_position"
        case dragScrollSpeedPercent = "drag_scroll_speed_percent"
        case manualFloatingOutlineEnabled = "manual_floating_outline_enabled"
        case manualFloatingOutlineThickness = "manual_floating_outline_thickness"
        case innerGap = "inner_gap"
        case outerGap = "outer_gap"
        case parkedSliverWidth = "parked_sliver_width"
        case keyboardShortcutBackend = "keyboard_shortcut_backend"
        case axCreatedPlaceholderProbeCooldownMS = "ax_created_placeholder_probe_cooldown_ms"
        case activeRescanEnabled = "active_rescan_enabled"
        case activeRescanBundleIDs = "active_rescan_bundle_ids"
        case excludedKeybindings = "excluded_keybindings"
        case keybindings
        case windowReconciliationIntervalMS = "window_reconciliation_interval_ms"
        case likelyFullscreenTransitionGraceMS = "likely_fullscreen_transition_grace_ms"
        case fullscreenSpaceChangeGuardMS = "fullscreen_space_change_guard_ms"
        case logicalSpaceAutosaveIntervalMinutes = "logical_space_autosave_interval_minutes"
        case restoreOnExit = "restore_on_exit"
        case persistLayout = "persist_layout"
        case statePath = "state_path"
        case debugLogging = "debug_logging"
        case widthResizeMode = "width_resize_mode"
        case workspaceBarUseCustomColors = "workspace_bar_use_custom_colors"
        case workspaceBarHighlightColor = "workspace_bar_highlight_color"
        case workspaceBarVisibleIconCount = "workspace_bar_visible_icon_count"
        case workspaceBarOverflowStyle = "workspace_bar_overflow_style"
        case workspaceBarShowFullscreen = "workspace_bar_show_fullscreen"
        case workspaceBarActiveStyle = "workspace_bar_active_style"
        case workspaceBarCenterStyle = "workspace_bar_center_style"
        case workspaceBarDelimiterColor = "workspace_bar_delimiter_color"
        case workspaceBarCenterBorderOutset = "workspace_bar_center_border_outset"
        case workspaceBarCenterBorderThickness = "workspace_bar_center_border_thickness"
        case rules
    }
}

struct WindowRule: Codable, Equatable {
    var bundleID: String?
    var appName: String?
    var titleContains: String?
    var titleExactMatch: Bool?
    var behavior: WindowBehavior?
    var widthRatio: CGFloat?
    var workspace: Int?
    var openPosition: NewWindowPosition?

    init(
        bundleID: String? = nil,
        appName: String? = nil,
        titleContains: String? = nil,
        titleExactMatch: Bool? = nil,
        behavior: WindowBehavior? = nil,
        widthRatio: CGFloat? = nil,
        workspace: Int? = nil,
        openPosition: NewWindowPosition? = nil
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.titleContains = titleContains
        self.titleExactMatch = titleExactMatch
        self.behavior = behavior
        self.widthRatio = widthRatio
        self.workspace = workspace
        self.openPosition = openPosition
    }

    @MainActor
    func matches(_ window: ManagedWindow) -> Bool {
        if let bundleID, window.bundleID != bundleID {
            return false
        }
        if let appName, window.appName != appName {
            return false
        }
        if let titleContains {
            if titleExactMatch == true {
                if window.title.compare(titleContains, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame {
                    return false
                }
            } else if window.title.range(of: titleContains, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
                return false
            }
        }
        return bundleID != nil || appName != nil || titleContains != nil
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case bundleID = "bundle_id"
        case appName = "app_name"
        case titleContains = "title_contains"
        case titleExactMatch = "title_exact_match"
        case behavior
        case widthRatio = "width_ratio"
        case workspace
        case openPosition = "open_position"
    }
}

extension CGFloat {
    var clampedWidthRatio: CGFloat {
        Swift.min(Swift.max(self, 0.2), 2.0)
    }

    var clampedManualWidthRatio: CGFloat {
        Swift.min(Swift.max(self, 0.05), 2.0)
    }
}
