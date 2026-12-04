// SPDX-License-Identifier: CC0-1.0
// Menu bar status and control app for a Quectel modem, using AT commands only.
// The data connection itself (ECM, QMI, ...) is not touched.
//
//   swift run QuectelMenu            menu bar app
//   swift run QuectelMenu --status   print one status poll and exit
//   swift run QuectelMenu --messages             print the stored SMS and exit
//   swift run QuectelMenu --send-sms NUMBER TEXT send one SMS and exit
//   swift run QuectelMenu --esim                 print the eSIM profiles and exit
//   swift run QuectelMenu --esim-enable ICCID    switch the eSIM profile and exit
//   swift run QuectelMenu --esim-notifications         print the eSIM's pending notifications
//   swift run QuectelMenu --esim-notifications-send    send them to their servers, then remove them
//   swift run QuectelMenu --esim-notifications-remove  remove them without sending
import AppKit
import ModemKit
import ServiceManagement

let serialPort = "/dev/cu.quectel2"

/// Prefer the serial driver's port when it exists, else go straight to USB.
func openModem() throws -> Modem {
    let transport: ByteTransport = FileManager.default.fileExists(atPath: serialPort)
        ? try SerialTransport(path: serialPort)
        : try USBTransport()
    return Modem(channel: ATChannel(transport: transport))
}

/// Icon for alerts. A program that is not an app bundle gets the generic
/// folder icon otherwise.
func appIcon() -> NSImage? {
    let style = NSImage.SymbolConfiguration(pointSize: 64, weight: .regular)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.systemBlue]))
    return NSImage(systemSymbolName: "antenna.radiowaves.left.and.right",
                   accessibilityDescription: "Modem")?.withSymbolConfiguration(style)
}

/// An alert with our icon. `NSApp.applicationIconImage` does not reach alerts.
func makeAlert() -> NSAlert {
    let alert = NSAlert()
    if let icon = appIcon() { alert.icon = icon }
    return alert
}

func describe(_ status: ModemStatus) -> [String] {
    var lines: [String] = []
    if let name = status.operatorName?.best, !name.isEmpty { lines.append("Operator: \(name)") }
    if let network = status.network {
        lines.append("Network: \(network.technology), \(network.band)")
    }
    if let signal = status.signal {
        // Two short lines: received power, then quality (LTE only).
        var power: [String] = []
        if let value = signal.rsrp { power.append("RSRP \(value) dBm") }
        if let value = signal.rssi { power.append("RSSI \(value) dBm") }
        lines.append("Signal: " + (power.isEmpty ? signal.mode : power.joined(separator: ", ")))
        var quality: [String] = []
        if let value = signal.rsrq { quality.append("RSRQ \(value) dB") }
        if let value = signal.sinrDB { quality.append("SINR \(value) dB") }
        if !quality.isEmpty { lines.append("Quality: " + quality.joined(separator: ", ")) }
    }
    if let registration = status.registration { lines.append("Registration: \(registration.label)") }
    if let sim = status.sim { lines.append("SIM: \(sim)") }
    if let apn = status.apn { lines.append("APN: \(apn.isEmpty ? "(network default)" : apn)") }
    if let address = status.address { lines.append("IP: \(address)") }
    if let mode = status.usbNetMode { lines.append("USB mode: \(mode.label)") }
    return lines
}

if CommandLine.arguments.contains("--status") {
    do {
        let modem = try openModem()
        let status = try modem.status()
        modem.channel.close()
        print(([status.title] + describe(status)).joined(separator: "\n"))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

/// Run a command line action on the modem and exit.
func runOnce(_ work: (Modem) throws -> Void) -> Never {
    do {
        let modem = try openModem()
        defer { modem.channel.close() }
        try work(modem)
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

if CommandLine.arguments.contains("--messages") {
    runOnce { modem in
        let messages = try modem.messages()
        let dates = messageDates()
        print(messages.isEmpty ? "No messages." : messages.map {
            describe($0, dates: dates) + "\n" + $0.text
        }.joined(separator: "\n\n"))
    }
}

if let flag = CommandLine.arguments.firstIndex(of: "--send-sms") {
    guard CommandLine.arguments.count == flag + 3 else {
        FileHandle.standardError.write(Data("usage: QuectelMenu --send-sms NUMBER TEXT\n".utf8))
        exit(2)
    }
    runOnce { modem in
        try modem.sendMessage(to: CommandLine.arguments[flag + 1], text: CommandLine.arguments[flag + 2])
        print("Sent.")
    }
}

func title(of profile: ESIMProfile) -> String {
    profile.name == profile.iccid ? profile.iccid : "\(profile.name) (\(profile.iccid))"
}

if CommandLine.arguments.contains("--esim") {
    runOnce { modem in
        guard let esim = try modem.esim() else {
            print("No eSIM.")
            return
        }
        print((["EID: \(esim.eid)"] + esim.profiles.map {
            ($0.enabled ? "* " : "  ") + title(of: $0)
        }).joined(separator: "\n"))
    }
}

if let flag = CommandLine.arguments.firstIndex(of: "--esim-enable") {
    guard CommandLine.arguments.count == flag + 2 else {
        FileHandle.standardError.write(Data("usage: QuectelMenu --esim-enable ICCID\n".utf8))
        exit(2)
    }
    runOnce { modem in
        let iccid = CommandLine.arguments[flag + 1]
        guard let profile = try modem.esim()?.profiles.first(where: { $0.iccid == iccid }) else {
            throw ModemError.notFound("There is no eSIM profile with this ICCID.")
        }
        try modem.enableESIMProfile(profile)
        print("Enabled \(title(of: profile)). Once the SIM is ready again, send the eSIM's "
            + "notifications with --esim-notifications-send.")
    }
}

func describe(_ notification: ESIMNotification) -> String {
    "\(notification.sequenceNumber): \(notification.operation)"
        + (notification.iccid.map { " \($0)" } ?? "") + ", for \(notification.address)"
}

if CommandLine.arguments.contains("--esim-notifications") {
    runOnce { modem in
        let pending = try modem.esimNotifications()
        print(pending.isEmpty ? "No pending notifications." : pending.map(describe).joined(separator: "\n"))
    }
}

if CommandLine.arguments.contains("--esim-notifications-send") {
    runOnce { modem in
        let outcome = try modem.deliverESIMNotifications()
        for notification in outcome.sent { print("Sent and removed \(describe(notification)).") }
        for failure in outcome.failed { print("Kept \(describe(failure.notification)): \(failure.reason)") }
        if outcome.sent.isEmpty && outcome.failed.isEmpty { print("No pending notifications.") }
        if !outcome.failed.isEmpty { exit(1) }
    }
}

if CommandLine.arguments.contains("--esim-notifications-remove") {
    runOnce { modem in
        let pending = try modem.esimNotifications()
        let removed = try modem.removeESIMNotifications(pending.map { $0.sequenceNumber })
        print("Removed \(removed) of \(pending.count) notifications without sending them.")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// All modem I/O happens here, one command at a time.
    private let worker = DispatchQueue(label: "modem")
    private var modem: Modem?
    private var status: ModemStatus?
    private var problem: String?
    private var timer: Timer?
    private let messagesWindow = MessagesWindow()
    private var messages: [SMSMessage] = []
    /// Messages that arrived and were not looked at yet, by first storage index.
    private var unseen: Set<Int> = []
    /// Messages the user has had in front of them.
    private var acknowledged: Set<Int> = []
    /// Stored message count at the last listing. Worker queue only.
    private var listedCount: Int?
    private var refreshPending = false
    private var esim: ESIMInfo?
    /// The eSIM is read again when this is false or the SIM state differs
    /// from `esimSIM`, not at every poll. Worker queue only.
    private var esimLoaded = false
    private var esimSIM: String?
    /// The last read found an eSIM, and how often it has not answered since.
    /// Worker queue only.
    private var esimKnown = false
    private var esimRetries = 0
    /// When to send the eSIM's notifications next (first when the app has
    /// found the eSIM), and how often it was tried since the last switch.
    /// Worker queue only.
    private var notifyAfter: Date? = Date()
    private var notifyRounds = 0
    /// Notifications are on their way to the servers. Worker queue only.
    private var notifying = false
    /// Notifications that could not be sent, for the eSIM menu.
    private var notificationNote: (title: String, detail: String)?
    /// Until when a SIM error is the expected effect of a profile switch.
    private var switchingUntil: Date?
    /// A profile switch was sent and no poll has shown its effect yet.
    private var switchPending = false
    /// Set while the modem restarts on our request.
    private var reboot: RebootWatch?

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.title = "Modem…"
        buildMainMenu()
        messagesWindow.onCompose = { [weak self] number in self?.compose(to: number) }
        messagesWindow.onDelete = { [weak self] message in self?.delete(message) }
        rebuildMenu()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    /// Run `work` on the worker queue with an open modem, then update the menu.
    private func perform(_ work: @escaping (Modem) throws -> Void, then: ((Error?) -> Void)? = nil) {
        worker.async {
            var failure: Error?
            var refused: Error?
            do {
                if self.modem == nil { self.modem = try openModem() }
                try work(self.modem!)
            } catch ModemError.rejected(let reason) {
                // The modem answered and said no: the port is fine.
                refused = ModemError.rejected(reason)
            } catch {
                failure = error
                // Reopen next time: the modem may have been replugged or rebooted.
                self.modem?.channel.close()
                self.modem = nil
                self.esimLoaded = false
            }
            DispatchQueue.main.async {
                if refused != nil { self.switchPending = false }
                if let failure {
                    self.status = nil
                    self.esim = nil
                    self.switchPending = false
                    if let reboot = self.reboot, reboot.isActive() {
                        self.problem = reboot.message
                    } else {
                        self.reboot = nil
                        self.problem = failure.localizedDescription
                    }
                }
                self.rebuildMenu()
                then?(failure ?? refused)
            }
        }
    }

    /// Not shown (the app has no menu bar of its own), but without it Copy
    /// and Paste do not work in the text fields.
    private func buildMainMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func refresh() {
        // Sending a message can take minutes; do not queue a poll per tick.
        guard !refreshPending else { return }
        refreshPending = true
        perform({ modem in
            let status = try modem.status()
            // List the messages only when something changed: listing is slow
            // with a full storage.
            var listed: [SMSMessage]?
            let notice = modem.takeNewMessageNotice()
            if let count = try modem.storedMessageCount() {
                if notice || count != self.listedCount {
                    do {
                        listed = try modem.messages()
                        self.listedCount = count
                    } catch ModemError.rejected(_) {
                        // SIM not ready yet; try again at the next poll.
                    }
                }
            } else {
                self.listedCount = nil
                listed = []
            }
            let reload = !self.esimLoaded || status.sim != self.esimSIM
            var chip: ESIMInfo?
            var keep = false
            if reload {
                // Not worth failing the poll for.
                chip = try? modem.esim()
                self.esimSIM = status.sim
                if chip == nil, self.esimKnown, self.esimRetries < 6 {
                    // An eSIM may not answer while it restarts after a switch:
                    // keep what the menu shows and ask again at the next poll.
                    self.esimRetries += 1
                    self.esimLoaded = false
                    keep = true
                } else {
                    self.esimLoaded = true
                    self.esimKnown = chip != nil
                    self.esimRetries = 0
                }
            }
            if let due = self.notifyAfter, Date() >= due, !self.notifying, self.esimLoaded, self.esimKnown,
               status.sim == "READY" {
                try self.collectNotifications(modem)
            }
            DispatchQueue.main.async {
                if let reboot = self.reboot, !reboot.isBack(status) {
                    self.status = nil
                    self.problem = reboot.message
                } else {
                    self.reboot = nil
                    self.status = status
                    self.problem = nil
                }
                if reload && !keep { self.esim = chip }
                self.switchPending = false
                if let listed { self.received(listed) }
            }
        }) { error in
            self.refreshPending = false
            if error != nil { self.reboot?.pollFailed() }
        }
    }

    /// Read the eSIM's pending notifications, send them off the worker queue
    /// and come back to remove the ones their server confirmed. Tried again
    /// when the eSIM is busy or a server cannot be reached (the Mac may be
    /// offline, or online through this modem, which is still registering):
    /// soon for the first tries, then every ten minutes. Worker queue only.
    private func collectNotifications(_ modem: Modem) throws {
        notifyRounds += 1
        let soon = notifyRounds < 6
        // Stays when anything below fails, also when the modem is unplugged
        // in the middle: then this runs again once the modem is back.
        notifyAfter = Date().addingTimeInterval(soon ? 10 : 600)
        let pending: [ESIMNotification]
        do {
            pending = try modem.esimNotifications(withPayload: true)
        } catch ModemError.rejected(let reason) {
            // The eSIM may still be restarting after the switch.
            if !soon {
                DispatchQueue.main.async {
                    self.notificationNote = ("eSIM notifications could not be read", reason)
                    self.rebuildMenu()
                }
            }
            return
        }
        guard !pending.isEmpty else {
            notifyAfter = nil
            DispatchQueue.main.async {
                self.notificationNote = nil
                self.rebuildMenu()
            }
            return
        }
        notifying = true
        DispatchQueue.global(qos: .utility).async {
            let outcome = ESIMNotifier.send(pending)
            self.perform({ modem in
                self.notifyAfter = Date().addingTimeInterval(soon ? 60 : 600)
                do {
                    try modem.removeESIMNotifications(outcome.sent.map { $0.sequenceNumber })
                    if outcome.failed.isEmpty { self.notifyAfter = nil }
                } catch ModemError.rejected(_) {
                    // They stay pending and are sent again the next time.
                }
            }) { _ in
                self.worker.async { self.notifying = false }
                let count = outcome.failed.count
                self.notificationNote = count == 0 ? nil : (
                    "\(count) eSIM notification\(count == 1 ? "" : "s") not sent",
                    outcome.failed.map { "\($0.notification.address): \($0.reason)" }.joined(separator: "\n"))
                self.rebuildMenu()
            }
        }
    }

    private func received(_ list: [SMSMessage]) {
        let present = Set(list.compactMap { $0.indices.first })
        acknowledged.formIntersection(present)
        unseen.formIntersection(present)
        let before = unseen.count
        for message in list where message.unread {
            if let key = message.indices.first, !acknowledged.contains(key) { unseen.insert(key) }
        }
        if unseen.count > before { NSSound.beep() }
        messages = list
        messagesWindow.update(list, fresh: unseen)
        if messagesWindow.isVisible { acknowledge() }
    }

    private func acknowledge() {
        acknowledged.formUnion(messages.compactMap { $0.indices.first })
        unseen = []
    }

    private func rebuildMenu() {
        item.button?.title = (switchPending ? "Switching eSIM…" : status?.title ?? "No modem")
            + (unseen.isEmpty ? "" : " ✉\(unseen.count)")
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector? = nil, enabled: Bool = true) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled && action != nil
            menu.addItem(entry)
            return entry
        }
        if let status {
            let switching = switchingUntil.map { Date() < $0 } ?? false
            for line in describe(status) {
                // The SIM is gone for a moment while the eSIM changes profile.
                _ = add(switching && line.hasPrefix("SIM: +CME ERROR") ? "SIM: switching profile…" : line)
            }
        } else {
            _ = add(problem ?? "Looking for the modem…")
        }
        menu.addItem(.separator())
        _ = add("Set APN…", #selector(setAPN), enabled: status?.contexts.first != nil)
        let modes = add("USB network mode", #selector(noop), enabled: status?.usbNetMode != nil)
        let submenu = NSMenu()
        for mode in USBNetMode.allCases {
            let entry = NSMenuItem(title: mode.label, action: #selector(setMode(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = mode.rawValue
            entry.state = status?.usbNetMode == mode ? .on : .off
            submenu.addItem(entry)
        }
        modes.submenu = submenu
        if let esim, status != nil {
            let chip = NSMenu()
            chip.autoenablesItems = false
            let eid = NSMenuItem(title: "EID: \(esim.eid)", action: #selector(copyEID), keyEquivalent: "")
            eid.target = self
            eid.toolTip = "Click to copy"
            chip.addItem(eid)
            chip.addItem(.separator())
            if esim.profiles.isEmpty {
                chip.addItem(withTitle: "No profiles", action: nil, keyEquivalent: "").isEnabled = false
            }
            for profile in esim.profiles {
                let entry = NSMenuItem(title: title(of: profile), action: #selector(enableProfile(_:)),
                                       keyEquivalent: "")
                entry.target = self
                entry.representedObject = profile.iccid
                entry.state = profile.enabled ? .on : .off
                chip.addItem(entry)
            }
            if let notificationNote {
                chip.addItem(.separator())
                let note = chip.addItem(withTitle: notificationNote.title, action: nil, keyEquivalent: "")
                note.isEnabled = false
                note.toolTip = notificationNote.detail
            }
            add("eSIM", #selector(noop)).submenu = chip
        }
        _ = add("Send AT command…", #selector(sendCommand), enabled: status != nil)
        menu.addItem(.separator())
        _ = add(unseen.isEmpty ? "Messages…" : "Messages (\(unseen.count) new)…", #selector(showMessages),
                enabled: status != nil)
        _ = add("New message…", #selector(newMessage), enabled: status != nil)
        menu.addItem(.separator())
        _ = add("Refresh now", #selector(refreshNow))
        // Only an installed app can be a login item, not `swift run`.
        if Bundle.main.bundleURL.pathExtension == "app" {
            add("Open at login", #selector(toggleOpenAtLogin)).state =
                SMAppService.mainApp.status == .enabled ? .on : .off
        }
        _ = add("Quit", #selector(quit))
        item.menu = menu
    }

    @objc private func noop() {}

    @objc private func toggleOpenAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            show("Open at login was not changed", detail: error.localizedDescription)
        }
        rebuildMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func ask(_ message: String, detail: String, value: String) -> String? {
        let alert = makeAlert()
        alert.messageText = message
        alert.informativeText = detail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    private func show(_ message: String, detail: String) {
        let alert = makeAlert()
        alert.messageText = message
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func setAPN() {
        guard let context = status?.contexts.first,
              let apn = ask("Set APN", detail: "Applies to context \(context.cid) (\(context.type)). "
                  + "It is used the next time the modem attaches to the network.",
                  value: context.apn), apn != context.apn else { return }
        perform({ try $0.setAPN(apn, context: context) }) { error in
            if let error {
                self.show("The APN was not changed", detail: error.localizedDescription)
                self.refresh()
            } else {
                self.offerReboot()
            }
        }
    }

    /// A stored APN is only used once the modem attaches again; a reboot does that.
    private func offerReboot() {
        let alert = makeAlert()
        alert.messageText = "Reboot the modem now?"
        alert.informativeText = "The new APN is stored. The data connection keeps the old one until "
            + "the modem attaches to the network again. A reboot does that; the current data "
            + "connection drops while the modem restarts."
        alert.addButton(withTitle: "Reboot")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            refresh()
            return
        }
        rebootModem(note: "The modem is rebooting…") { $0.reboot() }
    }

    /// Run `work`, which ends in a reboot, and show `note` until the modem is back.
    private func rebootModem(note: String, _ work: @escaping (Modem) throws -> Void) {
        let started = ModemError.io(note)
        perform({ modem in
            try work(modem)
            // The modem is rebooting; drop the connection so the next poll reopens it.
            throw started
        }) { error in
            if error as? ModemError == started { self.reboot = RebootWatch(message: note) }
        }
    }

    @objc private func setMode(_ sender: NSMenuItem) {
        guard let mode = USBNetMode(rawValue: sender.tag), mode != status?.usbNetMode else { return }
        let alert = makeAlert()
        alert.messageText = "Switch the modem to \(mode.label)?"
        alert.informativeText = "The modem reboots and the current data connection drops. "
            + "macOS only has a built-in network driver for ECM."
        alert.addButton(withTitle: "Switch and Reboot")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        rebootModem(note: "The modem is rebooting into \(mode.label)…") { try $0.setUSBNetMode(mode) }
    }

    /// A poll that also reads the eSIM again.
    @objc private func refreshNow() {
        worker.async { self.esimLoaded = false }
        refresh()
    }

    @objc private func copyEID() {
        guard let eid = esim?.eid else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(eid, forType: .string)
    }

    @objc private func enableProfile(_ sender: NSMenuItem) {
        guard let iccid = sender.representedObject as? String,
              let profile = esim?.profiles.first(where: { $0.iccid == iccid }),
              !profile.enabled else { return }
        let alert = makeAlert()
        alert.messageText = "Switch the eSIM to \(profile.name)?"
        alert.informativeText = "The profile in use is replaced by \(title(of: profile)). "
            + "The data connection drops until the modem has registered with the new profile."
        alert.addButton(withTitle: "Switch")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        switchPending = true
        rebuildMenu()
        perform({ modem in
            try modem.enableESIMProfile(profile)
            self.esimLoaded = false
            // The eSIM has stored notifications about the switch.
            self.notifyAfter = Date()
            self.notifyRounds = 0
        }) { error in
            if let error {
                self.switchPending = false
                self.rebuildMenu()
                self.show("The eSIM profile was not changed", detail: error.localizedDescription)
            } else {
                self.switchingUntil = Date().addingTimeInterval(30)
                self.rebuildMenu()
            }
            self.refreshNow()
        }
    }

    @objc private func showMessages() {
        messagesWindow.update(messages, fresh: unseen)
        messagesWindow.show()
        acknowledge()
        rebuildMenu()
    }

    @objc private func newMessage() {
        compose(to: "")
    }

    private func compose(to number: String, text: String = "") {
        let alert = makeAlert()
        alert.messageText = "New message"
        alert.informativeText = "A long message, or one with characters such as ş or an emoji, "
            + "is sent in several parts. Your operator may charge for each part."
        let field = NSTextField(frame: NSRect(x: 0, y: 136, width: 340, height: 24))
        field.placeholderString = "Phone number, for example +491701234567"
        field.stringValue = number
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 340, height: 128))
        editor.isRichText = false
        editor.font = NSFont.systemFont(ofSize: 13)
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.string = text
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 340, height: 128))
        scroll.documentView = editor
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 160))
        box.addSubview(field)
        box.addSubview(scroll)
        alert.accessoryView = box
        alert.addButton(withTitle: "Send")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = number.isEmpty ? field : editor
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let recipient = field.stringValue
        let message = editor.string
        guard SMSEncoder.normalizedNumber(recipient) != nil, !message.isEmpty else {
            show("The message was not sent", detail: "Enter a phone number (digits, with or without "
                + "a leading +) and a text.")
            compose(to: recipient, text: message)
            return
        }
        let parts = SMSEncoder.partCount(message).parts
        perform({ try $0.sendMessage(to: recipient, text: message) }) { error in
            if let error {
                self.show("The message was not sent", detail: error.localizedDescription)
            } else {
                self.show("Message sent", detail: "To \(recipient)" + (parts > 1 ? ", in \(parts) parts." : "."))
            }
            self.refresh()
        }
    }

    private func delete(_ message: SMSMessage) {
        let alert = makeAlert()
        alert.messageText = "Delete this message?"
        alert.informativeText = "It is removed from the modem and cannot be restored."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform({ try $0.delete(message) }) { error in
            if let error { self.show("The message was not deleted", detail: error.localizedDescription) }
            self.refresh()
        }
    }

    @objc private func sendCommand() {
        guard let command = ask("Send AT command", detail: "The reply is shown when it arrives.",
                                value: "ATI"), !command.isEmpty else { return }
        var reply = ""
        perform({ reply = try $0.channel.command(command).lines.joined(separator: "\n") }) { error in
            self.show(command, detail: error?.localizedDescription ?? reply)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
app.run()
