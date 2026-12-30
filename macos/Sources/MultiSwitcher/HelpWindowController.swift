import AppKit
import SwiftUI
import MultiSwitcherCore

@MainActor final class HelpWindowController: NSWindowController {
    private let openSettings: () -> Void
    init(openSettings: @escaping () -> Void) {
        self.openSettings = openSettings
        let window = MultiBoundedWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 440),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = L10n.helpWindowTitle
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false; window.collectionBehavior = [.managed, .fullScreenNone]
        let host = NSHostingView(rootView: HelpView(openSettings: openSettings, close: { [weak window] in window?.close() }))
        host.sizingOptions = []; window.contentView = host
        MultiWindowPolicy.configure(window, minimum: NSSize(width: 600, height: 420), maximum: NSSize(width: 800, height: 500))
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("not supported") }
    func present() {
        refreshContent()
        showWindow(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func reloadLocalization() {
        refreshContent()
    }
    private func refreshContent() {
        window?.title = L10n.helpWindowTitle
        if let window, let host = window.contentView as? NSHostingView<HelpView> {
            host.rootView = HelpView(openSettings: openSettings, close: { [weak window] in window?.close() })
        }
        window?.appearance = NSApp.appearance
    }
}

private struct HelpView: View {
    let openSettings: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage(InterfaceMotion.preferenceKey, store: SettingsManager.interfaceDefaults) private var instantMotion = false
    private var reduceMotion: Bool { systemReducedMotion || instantMotion }
    private func shortcut(_ key: String, right: Bool, twice: Bool) -> String {
        let names = [
            "option": "⌥ Option",
            "command": "⌘ Command",
            "control": "⌃ Control",
            "shift": "⇧ Shift",
            "capsLock": "⇪ Caps Lock",
            "option+shift": "⌥ + ⇧",
            "command+shift": "⌘ + ⇧",
            "control+shift": "⌃ + ⇧",
            "command+option": "⌘ + ⌥",
            "control+option": "⌃ + ⌥",
        ]
        let isCombo = key.contains("+")
        let label = names[key] ?? key.replacingOccurrences(of: "+", with: " + ")
        let sidePrefix = (right && !isCombo) ? (L10n.languageCode == "ru" ? "правая " : "right ") : ""
        let tapSuffix = twice ? " · \(L10n.settingsTriggerDoubleTap)" : ""
        return sidePrefix + label + tapSuffix
    }
    var body: some View {
        let settings = SettingsManager.shared
        let convert = shortcut(settings.triggerKey, right: settings.triggerRightOnly, twice: settings.triggerDoubleTap)
        let layout = TriggerConfig.switchHotkey() == nil
            ? L10n.helpStep2DefaultDetail
            : shortcut(settings.switchHotkey, right: settings.switchRightOnly, twice: settings.switchDoubleTap)
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(nsImage: MultiBrandIcon.flatMark(appName: "multiswitcher", size: 44))
                    .resizable()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.helpWindowTitle).font(.system(size: 24, weight: .semibold)).tracking(-0.5).accessibilityAddTraits(.isHeader)
                    Text(L10n.helpSubtitle).font(.system(size: 13)).foregroundStyle(Color(nsColor: MultiDesign.secondary))
                }
            }
            ScrollView {
                HStack(alignment: .top, spacing: 12) {
                    MultiInstructionCard(number: "1", title: L10n.helpStep1Title,
                        detail: L10n.helpStep1Detail(convert),
                        symbol: "keyboard", reduceMotion: reduceMotion)
                    MultiInstructionCard(number: "2", title: L10n.helpStep2Title,
                        detail: layout, symbol: "globe", reduceMotion: reduceMotion)
                    MultiInstructionCard(number: "3", title: L10n.helpStep3Title,
                        detail: L10n.helpStep3Detail,
                        symbol: "slider.horizontal.3", reduceMotion: reduceMotion)
                }.frame(minHeight: 205)
                if TriggerConfig.caseHotkey() != nil {
                    Text(L10n.helpCaseShortcut(shortcut(settings.caseHotkey, right: settings.caseRightOnly, twice: settings.caseDoubleTap)))
                        .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
                }
            }
            Text(L10n.helpFooter)
                .font(.system(size: 12)).foregroundStyle(Color(nsColor: MultiDesign.secondary))
            HStack {
                Button(L10n.helpSettingsButton, action: openSettings).buttonStyle(MultiActionButtonStyle()).keyboardShortcut(",", modifiers: .command)
                Spacer()
                Button(L10n.helpCloseButton, action: close).buttonStyle(MultiActionButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(24).foregroundStyle(Color(nsColor: MultiDesign.ink)).background(Color(nsColor: MultiDesign.canvas))
            .onExitCommand(perform: close)
    }
}
