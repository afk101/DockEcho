import SwiftUI

/// Created only on request. Releasing the content on close stops the clock and any visible tools.
@MainActor
final class ToolPanel: NSObject, NSWindowDelegate {
    static let shared = ToolPanel(defaults: .standard)

    convenience init(defaults: UserDefaults) {
        self.init(defaults: defaults, viewport: { screen in
            let target = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main
            return target?.visibleFrame
        }, present: { panel in
            panel.makeKeyAndOrderFront(nil)
        })
    }

    private let defaults: UserDefaults
    let audio: ToolAudioOutput
    private let appLauncher: ToolLauncher
    private let navigation = ToolPanelNavigation()
    private let viewport: (NSScreen?) -> NSRect?
    private let present: (NSPanel) -> Void
    private var panel: NSPanel?
    private var bounds = NSRect.zero
    private var contentHeight = ToolLayout.initialHeight

    init(defaults: UserDefaults, audioHAL: AudioOutputHAL = CoreAudioOutput(), appLauncher: ToolLauncher = ToolLauncher(),
         viewport: @escaping (NSScreen?) -> NSRect?, present: @escaping (NSPanel) -> Void) {
        self.defaults = defaults
        self.audio = ToolAudioOutput(audioHAL)
        self.appLauncher = appLauncher
        self.viewport = viewport
        self.present = present
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(checkEnabled),
                                               name: UserDefaults.didChangeNotification, object: defaults)
        NotificationCenter.default.addObserver(self, selector: #selector(checkDisplay),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func checkEnabled() {
        if panel != nil && isEnabled && defaults.bool(forKey: ToolPreferences.audioOutputKey) { audio.start() }
        else { audio.stop() }
        if defaults.presentationProtected { panel?.dismissPrivateSheets() }
        if !isEnabled { close() }
    }

    var isEnabled: Bool { defaults.toolsAvailable }

    @objc private func checkDisplay() {
        guard let window = panel, let request = navigation.request else { return }
        guard let screen = ScreenGeometry.screen(withID: request.displayID),
              let target = viewport(screen), !target.isEmpty else { return close() }
        bounds = target
        layout(window, center: false)
    }

    func show(on screen: NSScreen? = nil) {
        show(on: screen, landing: nil)
    }

    func showFromShortcut(on screen: NSScreen) {
        let displayID = ScreenGeometry.displayID(screen)
        guard displayID != 0 else { return }
        show(on: screen, landing: ToolShortcutLanding(displayID: displayID, defaults: defaults))
    }

    private func show(on screen: NSScreen?, landing: ToolShortcutLanding?) {
        guard isEnabled, let target = viewport(screen), !target.isEmpty else { return }
        let window = panel ?? makePanel()
        panel = window
        let center = !window.isVisible || bounds != target
        bounds = target
        layout(window, center: center)
        present(window)
        checkEnabled()
        guard window === panel else { return }
        if landing != nil { window.makeFirstResponder(nil) }
        navigation.request = landing
    }

    private func makePanel() -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                             backing: .buffered, defer: true)
        window.title = ToolLayout.title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.animationBehavior = .none
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        let content = ToolsContent(defaults: defaults, audio: audio, appLauncher: appLauncher, navigation: navigation,
                                   close: { [weak self] in self?.close() }) { [weak self, weak window] height in
            guard let self, let window, window === self.panel, height > 0 else { return }
            self.contentHeight = ceil(height)
            self.layout(window, center: false)
        }
        window.contentView = NSHostingView(rootView: content.defaultAppStorage(defaults))
        return window
    }

    /// Keep the title bar stationary when a tool changes height. Scroll instead of leaving the screen.
    private func layout(_ window: NSPanel, center: Bool) {
        let size = NSSize(width: ToolLayout.panelWidth, height: contentHeight)
        let ideal = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let width = min(ideal.width, bounds.width)
        let height = min(ideal.height, bounds.height)
        let x = center ? bounds.midX - width / 2 : window.frame.minX
        let y = center ? bounds.midY - height / 2 : window.frame.maxY - height
        let frame = NSRect(x: min(max(bounds.minX, x), bounds.maxX - width),
                           y: min(max(bounds.minY, y), bounds.maxY - height),
                           width: width, height: height)
        if frame != window.frame { window.setFrame(frame, display: true, animate: false) }
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        panel = nil
        navigation.request = nil
        audio.stop()
        window.contentView = nil
        contentHeight = ToolLayout.initialHeight
    }
}

struct ToolsContent: View {
    @AppStorage(ToolPreferences.enabledKey) private var enabled = ToolPreferences.enabled
    @AppStorage(ToolPreferences.launcherKey) private var launcher = ToolPreferences.showsLauncher
    @AppStorage(ToolPreferences.musicKey) private var music = ToolPreferences.showsMusic
    @AppStorage(ToolPreferences.weatherKey) private var weather = ToolPreferences.showsWeather
    @AppStorage(ToolPreferences.clockKey) private var clock = ToolPreferences.showsClock
    var defaults: UserDefaults = .standard
    @ObservedObject var audio: ToolAudioOutput
    let appLauncher: ToolLauncher
    @ObservedObject var navigation: ToolPanelNavigation
    let close: () -> Void
    let resize: (CGFloat) -> Void

    var body: some View {
        ScrollView {
            cards.background { focusTarget(.top).padding(ToolLayout.gap / 2) }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand(perform: close)
        .onChange(of: enabled) { if !$0 { close() } }
    }

    @ViewBuilder private func focusTarget(_ target: ToolDestination) -> some View {
        if let request = navigation.request, request.destination == target {
            // 启动器在设备列表之后。等首个列表排版好再定位；焦点不等待读数。
            let pending = target == .launcher && audio.feedback == .reading && audio.outputs == nil
            ToolShortcutFocus(navigation: navigation, request: request, waiting: pending)
        }
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: ToolLayout.gap) {
            if let notice = navigation.request?.notice {
                Label(notice, systemImage: "info.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if clock { LocalClock() }
            if weather { WeatherCard() }
            if music { MusicCard() }
            if let key = audio.session {
                AudioOutputCard(model: audio, session: key)
                    .background { focusTarget(.audioOutput).padding(-ToolLayout.gap / 2) }
            }
            if launcher {
                LauncherCard(defaults: defaults, launcher: appLauncher)
                    .background { focusTarget(.launcher).padding(-ToolLayout.gap / 2) }
            }
            if !clock && !weather && !music && audio.session == nil && !launcher {
                Text("在 DockEcho 设置中选择要显示的小工具。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ToolLayout.margin)
        .background(GeometryReader { geometry in
            Color.clear.onAppear { resize(geometry.size.height) }
                .onChange(of: geometry.size.height, perform: resize)
        })
    }
}

struct LocalClock: View {
    @AppStorage(ToolPreferences.secondsKey) private var seconds = ToolPreferences.showsSeconds

    static func labels(at date: Date, seconds: Bool, locale: Locale = .autoupdatingCurrent,
                       timeZone: TimeZone = .autoupdatingCurrent) -> (time: String, day: String) {
        let time = Date.FormatStyle(date: .omitted, time: seconds ? .standard : .shortened,
                                    locale: locale, timeZone: timeZone)
        let day = Date.FormatStyle(locale: locale, timeZone: timeZone).month().day().weekday()
        return (time.format(date), day.format(date))
    }

    var body: some View {
        let start = Calendar.current.dateInterval(of: .minute, for: Date())?.start ?? Date()
        TimelineView(.periodic(from: start, by: seconds ? 1 : 60)) { time in
            let labels = Self.labels(at: time.date, seconds: seconds)
            HStack {
                Text(labels.time)
                    .font(.system(size: ToolLayout.clockSize, weight: .medium, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(ToolLayout.clockScale)
                Spacer()
                Text(labels.day)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .padding(ToolLayout.margin)
            .background(Color.accentColor.opacity(ToolLayout.tintOpacity),
                        in: RoundedRectangle(cornerRadius: ToolLayout.radius, style: .continuous))
        }
    }
}
