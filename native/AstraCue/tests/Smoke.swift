import SwiftUI
import AppKit

@main struct Smoke {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard ProcessInfo.processInfo.environment["ASTRACUE_TEST"] == "fixture" else { fatalError() }
        Dial.registerFonts()
        let suite = "AstraCueSmoke-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let path = CommandLine.arguments[1] + "/" + suite + ".sqlite"
        let fixture = Model(defaults: defaults, timelinePath: path + ".pulse")
        do {
            let ranchSuite = suite + ".pets"
            let defaults = UserDefaults(suiteName: ranchSuite)!
            defer { defaults.removePersistentDomain(forName: ranchSuite) }
            let fixture = Model(defaults: defaults, timelinePath: path + ".herd")
            precondition(fixture.ranch)
            precondition(Set(RanchArt.animals.map(\.rows)).count == 16)
            precondition(Set(RanchArt.badges).count == 8)
            let herd = (0..<128).map { Account(id: "pet-\($0)", label: "Pet", plan: "", off: false, models: ["A"]) }
            fixture.update(herd)
            let slots = fixture.petSlots
            precondition(Set(slots.values) == Set(0..<128))
            fixture.ranch = false
            let reopenedRanch = Model(defaults: defaults, timelinePath: path + ".ranch")
            precondition(!reopenedRanch.ranch)
            reopenedRanch.update(herd.reversed())
            precondition(reopenedRanch.petSlots == slots)
            reopenedRanch.update(Array(herd.dropFirst()))
            precondition(reopenedRanch.petSlots[herd[1].id] == 1)
            reopenedRanch.update(herd)
            precondition(reopenedRanch.petSlots == slots)
        }
        let midnight = Calendar.current.startOfDay(for: Date())
        func record(_ id: String, _ kind: String, _ offset: Double, _ target: String = "A", _ reason: String? = nil) {
            fixture.logCheck(Event(kind: kind, reason: reason), id: id, target: target,
                             date: midnight.addingTimeInterval(offset), source: "手动")
        }
        record("one", "mismatch", -60)
        record("one", "mismatch", -50)
        record("two", "mismatch", -40, "B")
        precondition(fixture.pulseInbox.title.isEmpty)
        record("two", "mismatch", -30)
        precondition(fixture.pulseInbox.alerts.count == 1)
        fixture.pulseInbox = PulseInbox()
        record("three", "mismatch", -20)
        record("one", "unknown", -10, "A", "HTTP 529")
        record("one", "match", -5, "B")
        precondition(fixture.pulseInbox.title.isEmpty)
        record("one", "match", 0)
        record("one", "match", 0)
        precondition(fixture.pulseInbox.recoveries == ["one"])
        let reboot = Model(defaults: defaults, timelinePath: path + ".pulse")
        let then = midnight.addingTimeInterval(60)
        let today = try reboot.pulse(PulsePeriod.today.range(at: then))
        let yesterday = try reboot.pulse(PulsePeriod.yesterday.range(at: then))
        precondition(today.map(\.recovered) == [true,false] && yesterday.count == 7)
        precondition(yesterday.prefix(2).map(\.phase) == ["新出现", "持续"])
        precondition(yesterday[5].phase == "等待复核" && today[0].phase == "重新匹配")
        let report = PulseReport(rows: yesterday)
        precondition(report.accounts == 3 && report.groups.count == 3)
        precondition(report.groups.contains { $0.accounts.count == 3 && $0.rows.count == 4 })
        reboot.logCheck(Event(kind: "mismatch"), id: "four", target: "A", date: then, source: "Orbit")
        precondition(reboot.pulseInbox.title.isEmpty)
        record("five", "mismatch", 2000)
        precondition(fixture.pulseInbox.alerts.isEmpty)
        print("Pulse aggregation, deduplication, expiry, midnight, model isolation and recovery OK")
        let m = Model(defaults: defaults, timelinePath: path)
        m.ranch = false // List interactions precede the ranch snapshot.
        precondition(!m.dotLoading)
        let panel = CuePanel(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.appearance = NSAppearance(named: .darkAqua)
        func snapshot(_ name: String, compact: Bool = false, source: Model? = nil, canvas: CGSize? = nil) async throws {
            let size = canvas ?? CGSize(width: compact ? 422 : 596, height: compact ? 84 : 760)
            let root = PanelContent(compact: compact, switchMode: {}, hide: {})
                .environmentObject(source ?? m).defaultAppStorage(defaults).frame(width: size.width,height: size.height)
            let v = NSHostingView(rootView: root)
            panel.contentView = v
            panel.setContentSize(size)
            panel.setFrameOrigin(NSPoint(x: -4000,y: -4000))
            panel.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(name == "human" ? 1100 : 540))
            v.layoutSubtreeIfNeeded()
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]+"/"+name+".png"))
        }
        // Capture the running SwiftUI view without invoking the helper or using the system screen.
        func captureDisplay(_ face: Model) async throws {
            guard ProcessInfo.processInfo.environment["ASTRACUE_CAPTURE"] == "1", let v = panel.contentView else { return }
            let dir = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("motion")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var frames: [NSBitmapImageRep] = []
            for i in 0..<108 {
                let start = ContinuousClock.now
                switch i {
                case 9: face.choose("gpt-6.3-astra")
                case 23: face.choose("gpt-6-luna")
                case 37: face.choose("gpt-6.1-terra")
                case 50, 61, 72:
                    face.testing = true
                    face.busy = true
                    face.batch = Set(face.picked.map(\.id))
                    for a in face.picked { face.results[a.id] = Event(kind: "progress", question: (i-50)/11 + 1) }
                case 83:
                    for a in face.picked { face.results[a.id] = Event(kind: "match") }
                    face.testing = false
                    face.busy = false
                case 100: face.foldedPrint = true
                default: break
                }
                v.layoutSubtreeIfNeeded()
                let bitmap = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: bitmap)
                frames.append(bitmap)
                try await Task.sleep(until: start.advanced(by: .milliseconds(50)), tolerance: .milliseconds(1), clock: .continuous)
            }
            face.foldedPrint = false
            for (i,bitmap) in frames.enumerated() {
                try bitmap.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(String(format: "%03d.png", i)))
            }
        }

        func click(_ x: CGFloat, _ top: CGFloat) async throws {
            try await Task.sleep(for: .milliseconds(540))
            let point = NSPoint(x: x, y: panel.frame.height - top)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                panel.sendEvent(event)
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        func captureCurrent(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(380))
            let view = panel.contentView!
            view.layoutSubtreeIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]+"/"+name+".png"))
        }
        func waitForJob() async throws {
            for _ in 0..<500 where m.busy { try await Task.sleep(for: .milliseconds(60)) }
            precondition(!m.busy && m.error == nil, m.error ?? "timeout")
        }
        do {
            // Reference composition, isolated from the request-count and history fixtures.
            let faceSuite = suite + ".face"
            let faceDefaults = UserDefaults(suiteName: faceSuite)!
            defer { faceDefaults.removePersistentDomain(forName: faceSuite) }
            let face = Model(defaults: faceDefaults, timelinePath: path + ".face")
            face.ranch = false // Exercise list row hit targets.
            let names = ["Vega", "Altair", "Sirius", "Deneb", "Orion", "Atlas"]
            let ids = ["02f5", "3dbf", "521a", "14f1", "18b8", "2ef2"]
            face.update(names.indices.map { i in
                Account(id: ids[i], label: names[i], plan: "Plus", off: i >= 4, models: ["gpt-6.1-terra"])
            })
            face.concurrency = 3
            let now = Date()
            let slots = (0..<4).map { i in
                OrbitSlot(id: ids[i], reset: now.timeIntervalSince1970 + [3600.0,9660,14460,18780][i],
                          stale: false, weekUsed: [67.0,60,8,76][i])
            }
            face.receiveQuotas(slots, records: [:], at: now)
            for i in 0..<4 {
                let id = ids[i]
                face.batch.insert(id)
                let kinds = ["MMMMMUMM","XXMXMMMMUUMM","MM","MMMMUMM"][i]
                for (n, symbol) in kinds.enumerated().reversed() {
                    let kind = symbol == "M" ? "match" : symbol == "X" ? "mismatch" : "unknown"
                    face.logCheck(Event(kind: kind), id: id, target: face.target,
                                  date: now.addingTimeInterval(-Double(120*i+n*60)), source: "手动")
                }
                face.results[id] = Event(kind: i == 1 ? "mismatch" : "match")
                face.checkedAt[id] = now.addingTimeInterval(-Double(120*i))
            }
            try await snapshot("Home-Terra", source: face)
            if ProcessInfo.processInfo.environment["CUE_STAGE_FRAMES"] == "1" {
                let output = URL(fileURLWithPath: CommandLine.arguments[1])
                var frame = 0
                let original = face.target
                for act in MatrixWord.Act.allCases {
                    try await click(130, 145)
                    try await captureCurrent("click-" + String(act.rawValue))
                    precondition(face.target == original && !face.testing)
                    let show = MatrixWord.Show(act: act, from: "TERRA", reverse: false)
                    for i in 0...Int(act.duration*60) {
                        let age = Double(i)/60
                        let stage = Canvas { c, _ in
                            MatrixWord.draw(&c, word: "TERRA", show: show, age: age,
                                            ink: Face.orange, pointer: nil, folded: false)
                        }.frame(width: 504, height: 96)
                        let renderer = ImageRenderer(content: stage)
                        let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
                        let file = output.appendingPathComponent(String(format: "%03d.png", frame))
                        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
                        frame += 1
                    }
                }
                return
            }
            let before = face.selected
            try await click(140, 350)
            precondition(face.expanded.contains(ids[0]) && face.selected == before)
            face.expanded.removeAll()
            try await click(245, 356)
            precondition(face.countdown && face.selected == before)
            try await click(456, 356)
            precondition(face.timelineAccount == ids[0] && face.timelineEvent == face.observations(ids[0]).first?.id)
            face.navigate(.accounts)
            face.rename(ids[0], to: "  晨星  ")
            precondition(face.displayName(for: face.accounts[0]) == "晨星" && face.search("晨星").count == 1)
            face.assignGroup(ids[0], "  主力  ")
            face.countdown = true
            let saved = Model(defaults: faceDefaults, timelinePath: path + ".face")
            precondition(saved.nicknames[ids[0]] == "晨星")
            precondition(saved.groups[ids[0]] == "主力" && saved.countdown)
            face.assignGroup(ids[0], " ")
            precondition(face.groups.isEmpty)
            face.countdown = false
            face.masked = true
            precondition(face.search("晨星").isEmpty && face.displayName(for: face.accounts[0]) != "晨星")
            face.masked = false
            face.rename(ids[0], to: "")
            precondition(face.displayName(for: face.accounts[0]) == names[0])
            print("Account disclosure, nickname persistence, masking and reset OK")
            if ProcessInfo.processInfo.environment["ASTRACUE_CAPTURE"] == "1" {
                let demo = Model(defaults: faceDefaults, timelinePath: path + ".motion")
                demo.update(face.accounts.map { Account(id: $0.id, label: $0.label, plan: $0.plan, off: $0.off,
                    models: ["gpt-6.1-terra", "gpt-6.3-astra", "gpt-6-luna"]) })
                demo.concurrency = 4
                demo.choose("gpt-6.1-terra")
                demo.receiveQuotas(slots, records: [:], at: now)
                try await snapshot("animation-start", source: demo)
                try await captureDisplay(demo)
            }
            let nine = face.accounts + ["A", "B", "C"].map {
                Account(id: $0, label: $0, plan: "Plus", off: false, models: [face.target])
            }
            func sample(_ id: String, _ age: Double, _ kind: String, _ target: String = "A") -> TimelineSample {
                TimelineSample(account: id, row: Observation(target: target, source: "手动",
                    date: now.addingTimeInterval(-age), event: Event(kind: kind), bank: nil))
            }
            let checks = [sample("C", -1, "match"), sample("A", 0, "mismatch"), sample("A", 1, "mismatch"),
                          sample("A", 30, "match"), sample("B", 1801, "unknown"), sample("C", 86400, "match", "B"),
                          sample("C", 86401, "mismatch")]
            let grid = TimelineGrid(checks, now: now, day: nil, target: nil)
            precondition(grid.counts == [0,2,1,2] && grid.records.count == 3 && grid.bars.count == 48)
            precondition(grid.bars[47] == 1 && grid.lanes["A"]?[47] == 3 && grid.lanes["C"]?[0] == 1)
            precondition(grid.lanes["B"]?[46] == 2 && grid.week.count == 7)
            precondition(grid.visible(Array(nine.prefix(8)), expanded: false).count == 8)
            precondition(grid.visible(nine, expanded: false).map(\.id) == ["A","B"])
            precondition(grid.visible(nine, expanded: true).count == 9)
            let clean = TimelineGrid(checks, now: now, day: nil, target: "B")
            precondition(clean.fallback && clean.records.count == 1 && clean.visible(nine, expanded: false).isEmpty)
            face.navigate(.timeline)
            for n in 1...40 {
                face.logCheck(Event(kind: n % 5 == 0 ? "mismatch" : "match", prediction: "gpt-6-luna"),
                    id: ids[n % 4], target: "gpt-6.3-astra", date: now.addingTimeInterval(-Double(n*1900)), source: "手动")
            }
            let cells = MatrixCell.cells(face.observations(ids[0]))
            precondition(cells.count == 2 && cells["gpt-6.3-astra"]?.count == 10)
            precondition(cells[face.target]?.latest.date == now)
            precondition(cells.values.allSatisfy { !$0.summary.contains(names[0]) && !$0.summary.contains(ids[0]) })
            let eventID = face.observations(ids[0]).last!.id
            face.navigate(.timeline, account: ids[0], event: eventID)
            try await snapshot("history-event", source: face)
            face.navigate(.timeline)
            try await snapshot("grid", source: face)
            try await click(407, 66)
            try await captureCurrent("model-matrix")
            try await click(525, 78)
            try await captureCurrent("redacted-preview")
            let output = URL(fileURLWithPath: CommandLine.arguments[1])
            let previewImage = try Data(contentsOf: output.appendingPathComponent("redacted-preview.png"))
            let matrixImage = try Data(contentsOf: output.appendingPathComponent("model-matrix.png"))
            precondition(matrixImage != previewImage)
            print("Quota switch, history hit target, group persistence and matrix preview OK")
            try await snapshot("grid-wide", source: face, canvas: CGSize(width: 840, height: 950))
            face.update(nine)
            try await snapshot("grid-folded", source: face)
            face.update(Array(nine.suffix(3)))
            for i in 0..<12 {
                face.logCheck(Event(kind: "match"), id: "C", target: "A",
                              date: now.addingTimeInterval(-Double(i * 3600)), source: "手动")
            }
            let recent = TimelineGrid(face.observations("C").map { TimelineSample(account: "C", row: $0) },
                                      now: now, day: nil, target: nil)
            precondition(recent.fallback && recent.records.count == 8 && recent.records.first?.row.date == now)
            try await snapshot("grid-clean", source: face)
            print("Rolling 48 columns, deduplicated bars, account folding and fallback OK")
        }
        try await snapshot("empty")
        m.refresh()
        try await waitForJob()
        precondition(m.accounts.count == 5 && m.picked.count == 2 && m.pickedOff == 0)
        precondition(m.actionTitle(m.picked).hasPrefix("开始检测"))
        m.masked = true
        try await snapshot("masked")
        m.masked = false
        try await snapshot("imported")
        func anchors(_ view: NSView) -> [HelpAnchor] {
            if let anchor = view as? HelpAnchor { return [anchor] }
            return view.subviews.flatMap { anchors($0) }
        }

        func clickHelp(_ title: String) async throws {
            guard let region = anchors(panel.contentView!).first(where: { $0.title == title }) else {
                fatalError("Missing control: \(title)")
            }
            let rect = region.convert(region.bounds, to: nil)
            try await click(rect.midX, panel.frame.height - rect.midY)
        }

        func popup(_ title: String) -> NSPopUpButton {
            let region = anchors(panel.contentView!).first { $0.title == title }!
            let rect = region.convert(region.bounds, to: nil)
            let button = panel.contentView!.hitTest(NSPoint(x: rect.maxX - 12, y: rect.midY)) as! NSPopUpButton
            precondition(button.isEnabled && button.menu != nil)
            precondition(panel.contentView!.hitTest(NSPoint(x: rect.minX + 5, y: rect.midY)) === button)
            return button
        }
        let target = popup("选择检测模型")
        let parallel = popup("账号并发数")
        precondition(target.numberOfItems == 2 && parallel.numberOfItems == 8)
        func select(_ button: NSPopUpButton, _ index: Int) {
            button.selectItem(at: index)
            precondition(button.sendAction(button.action, to: button.target))
        }
        select(target, 0)
        precondition(m.target == "gpt-5.6-luna")
        select(target, 1)
        precondition(m.target == "gpt-6.3-astra")
        select(parallel, 7)
        precondition(m.concurrency == 8)
        select(parallel, 2)
        precondition(m.concurrency == 3)
        print("Model and concurrency popup hit areas and actions OK")
        let pin = anchors(panel.contentView!).first { $0.title == "固定面板" }!
        // The fixture window is off-screen, so force AppKit's deferred tracking update.
        pin.updateTrackingAreas()
        let tips = anchors(panel.contentView!)
        precondition(tips.count >= 10, "missing help regions \(tips.map(\.title))")
        precondition(pin.bounds.width >= 25 && !pin.trackingAreas.isEmpty, "pin bounds \(pin.bounds) areas \(pin.trackingAreas.count)")
        precondition(pin.hitTest(.zero) == nil && pin.detail.contains("其他应用"))
        HoverHelp.shared.display(pin)
        try await Task.sleep(for: .milliseconds(150))
        let helpPanel = panel.childWindows!.first!
        precondition(helpPanel.ignoresMouseEvents && !helpPanel.isKeyWindow)
        let tipView = helpPanel.contentView!
        let tipBitmap = tipView.bitmapImageRepForCachingDisplay(in: tipView.bounds)!
        tipView.cacheDisplay(in: tipView.bounds, to: tipBitmap)
        try tipBitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+"/hover.png"))
        HoverHelp.shared.dismiss()
        precondition(!helpPanel.isVisible)
        print("Hover anchors, passthrough and independent help panel OK")
        try await clickHelp("时间线")
        precondition(m.page == .timeline)
        try await clickHelp("子代理")
        precondition(m.page == .dot && !m.timelineOpen)
        try await clickHelp("检测")
        precondition(m.page == .accounts && !m.showDot)
        print("Persistent page navigation OK")
        let clock = Date()
        let later = OrbitSlot(id:"studio", reset:clock.timeIntervalSince1970+7300, stale:false, weekUsed:81)
        let sooner = OrbitSlot(id:"work01", reset:clock.timeIntervalSince1970+2000, stale:false, weekUsed:18)
        m.receiveQuotas([later, sooner], records: [:], at: clock)
        precondition(m.displayAccounts(at:clock).first?.id == "work01")
        precondition(m.displayAccounts(at:clock.addingTimeInterval(2100)).first?.id == "studio")
        precondition(m.quotas["work01"]?.remaining == 82)
        try await snapshot("matrix")
        for (i, y) in [371,380,401,423,436,436].enumerated() {
            let type: NSEvent.EventType = i == 0 ? .leftMouseDown : i == 5 ? .leftMouseUp : .leftMouseDragged
            let event = NSEvent.mouseEvent(with: type, location: NSPoint(x:26,y:panel.frame.height-CGFloat(y)),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            panel.sendEvent(event)
            try await Task.sleep(for: .milliseconds(65))
        }
        precondition(m.manualIDs == ["studio","work01"], "drag order: " + m.manualIDs.joined())
        let reopened = Model(defaults: defaults, timelinePath: path)
        precondition(reopened.manualIDs == m.manualIDs)
        m.receiveQuotas([sooner, later], records: [:], at: clock)
        precondition(m.displayAccounts(at:clock).first?.id == "studio")
        m.setOrder([])
        precondition(m.displayAccounts(at:clock).first?.id == "work01")
        print("Native matrix quota, expiry, drag, persistence and reset OK")
        try await click(442,308)
        precondition(m.hasAll && m.pickedOff == 3,"unexpected selection \(m.selected)")
        try await click(547,308)
        precondition(m.picked.count == 3 && m.pickedOff == 3)
        try await snapshot("offOnly")
        try await click(42,486)
        try await click(42,550)
        precondition(m.picked.map(\.id) == ["spare"])
        try await snapshot("selected")
        m.select()
        m.testOnly(m.accounts[1])
        precondition(m.batch == ["spare"] && m.hasAll)
        try await waitForJob()
        precondition(m.count("match") == 1 && m.accounts[1].off)
        m.select()
        precondition(m.actionTitle(m.picked).hasPrefix("检测 "))
        m.start()
        for _ in 0..<500 where m.results["north"]?.kind != "waiting" { try await Task.sleep(for: .milliseconds(60)) }
        precondition(m.results["north"]?.seconds == 300 && m.results["north"]?.reason == "HTTP 529")
        try await snapshot("waiting529")
        m.retryNow("north")
        try await waitForJob()
        precondition(m.results["north"]?.retried == true)
        precondition(m.completed == 5 && m.count("match") == 2 && m.count("mismatch") == 2 && m.count("unknown") == 1)
        try await snapshot("results")
        let beforePrinting = m.selected
        try await clickHelp("赛博验身")
        try await captureCurrent("receipt-round")
        precondition(m.ticketPreview?.scope == .round && m.ticketPreview?.ticket.card.ticketRows?.count == 5)
        let choice = panel.contentView!.hitTest(NSPoint(x:490,y:panel.frame.height-34)) as! NSPopUpButton
        precondition(choice.numberOfItems == 7)
        select(choice,1)
        precondition(m.ticketPreview?.scope == .recent)
        try await click(34,34)
        precondition(m.ticketPreview == nil)
        try await click(207,424)
        try await captureCurrent("receipt-single")
        guard let single = m.ticketPreview else { fatalError("missing row ticket") }
        precondition(single.scope == .account("studio") && single.ticket.card.stamp == "MISMATCH")
        precondition(single.ticket.card.ticketRows?.count == 1 && !single.ticket.card.lines.joined().contains("@"))
        let board = NSPasteboard.withUniqueName()
        precondition(single.copy(to:board) && board.data(forType:.png) == single.png && single.png != nil)
        var styled = single.ticket
        styled.stock = .iris
        let purple = ReceiptPreview(styled,scope:single.scope)
        precondition(purple.png != nil && purple.png != single.png)
        m.ticketPreview = purple
        try await captureCurrent("receipt-iris")
        styled.detached = true
        let voucher = ReceiptPreview(styled,scope:single.scope)
        precondition(voucher.image!.height < purple.image!.height && voucher.ticket.number == single.ticket.number)
        precondition(voucher.copy(to:board) && board.data(forType:.png) == voucher.png)
        m.ticketPreview = voucher
        try await captureCurrent("receipt-voucher")
        board.releaseGlobally()
        try await click(34,34)
        precondition(m.ticketPreview == nil && m.selected == beforePrinting && m.hasAll && !m.busy)
        print("Receipt entry, scope picker, single account, anonymous PNG and preview clipboard equality OK")
        let wasRanch = m.ranch
        m.ranch = true
        m.receiveQuotas(m.accounts.enumerated().map { i, a in
            OrbitSlot(id:a.id, reset:0, stale:false, fiveUsed:Double(i*19), weekUsed:77)
        }, records:[:], at:Date())
        m.feeding = "work01"
        try await snapshot("ranch")
        for ribbon in Ribbon.allCases where ribbon != .original {
            defaults.set(ribbon.rawValue, forKey:"ribbon")
            try await snapshot("ribbon-\(ribbon.rawValue)")
        }
        defaults.removeObject(forKey:"ribbon")
        m.receiveQuotas([sooner, later], records:[:], at:clock)
        m.feeding = nil
        m.ranch = wasRanch
        try await snapshot("list-restored")
        precondition(PetState(false, Event(kind:"unknown", reason:"HTTP 529"), risk:nil) == .tired)
        precondition(PetState(true, nil, risk:nil) == .asleep)
        precondition(PetState(false, Event(kind:"mismatch", prediction:"gpt-5.6-luna"), risk:nil) == .alien)
        let slot = OrbitSlot(id:"A", reset:0, stale:false, fiveUsed:25, weekUsed:90)
        precondition(PanelQuota(slot, record:OrbitRecord(), date:Date()).fiveRemaining == 75)
        precondition(m.models == ["gpt-5.6-luna", "gpt-6.3-astra"])
        let score = m.results["studio"]!
        precondition(score.topCandidates?.count == 3 && score.confidence != nil && (score.validNumbers ?? 0) > 0)
        precondition(m.results["north"]?.topCandidates?.isEmpty == true && m.results["north"]?.confidence == nil)
        try await click(160,371)
        precondition(m.expanded.contains("work01") && m.hasAll)
        try await snapshot("details")
        let savedResults = m.results
        m.testing = true
        for a in m.accounts.prefix(3) { m.results[a.id] = Event(kind:"progress",question:2) }
        precondition(m.count("progress") == 3)
        try await snapshot("parallel")
        m.testing = false
        m.results = savedResults
        precondition(FingerprintBarcode.bins([1,2,3,4,5],count:2) == [6,9])
        let bank = m.scorer!
        precondition(bank.profiles.count == 83)
        let tiny = DotScorer(profiles:["a":[1,0],"b":[0,1],"c":[1,0],"d":[1,1]])
        precondition(tiny.relatives("a").map { $0.0 } == ["c","d","b"])
        precondition(DotScorer.favorites([1,4,2,4,3,2]) == [2,4,5,3,6])
        func saveCard(_ name:String) throws {
            let data = m.reportCard()!.png()!
            let bitmap = NSBitmapImageRep(data:data)!
            precondition(bitmap.pixelsWide == 1440 && bitmap.pixelsHigh > 600)
            try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+"/"+name+".png"))
        }
        try saveCard("report")
        let ticket = Ticket(m.reportCard(anonymous:true)!)
        precondition(!ticket.card.lines.joined().contains("@"))
        precondition(ticket.seal.contains("CAUGHT"))
        func printTicket(_ sample: Ticket, _ name: String) throws {
            let receipt = ImageRenderer(content: sample)
            receipt.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: receipt.cgImage!)
            precondition(bitmap.pixelsWide == 1120)
            let receiptData = bitmap.representation(using:.png,properties:[:])!
            try receiptData.write(to: URL(fileURLWithPath: CommandLine.arguments[1]+"/"+name+".png"))
        }
        try printTicket(ticket,"ticket")
        for (stamp,status,model) in [("VERIFIED","匹配",m.target),("REVIEW","待确认","—")] {
            let rows = [TicketRow(name:"Account 01",status:status,model:model)]
            let sample = ReportCard(ticketRows:rows,title:m.target,lines:["本轮 · " + status + " 1",status],
                                    values:ticket.card.values,stamp:stamp)
            try printTicket(Ticket(sample),"ticket-"+stamp)
        }
        try printTicket(Ticket(ReportCard(title:"混合指纹",lines:["70% × A","30% × B"],values:ticket.card.values,stamp:"MIX")),"ticket-MIX")
        let blendBank = DotScorer(profiles: ["A":[1,0],"B":[0,1],"C":[0.7,0.3]])
        let fit = Blend.fit("C",blendBank)!
        precondition(abs(fit.values[0]-0.7)<1e-8 && fit.a != "C" && fit.b != "C")
        precondition(Blend("A","B",0.7,blendBank).lines(blendBank,target:nil).last!.contains("1.0000"))
        m.masked = true
        precondition(!m.reportCard()!.lines.joined().contains(m.accounts[0].label))
        m.masked = false
        precondition(!CuePanel.dismissesOnOutsideClick(compact: true, pinned: false))
        precondition(!CuePanel.dismissesOnOutsideClick(compact: true, pinned: true))
        precondition(!CuePanel.dismissesOnOutsideClick(compact: false, pinned: true))
        precondition(CuePanel.dismissesOnOutsideClick(compact: false, pinned: false))
        try await snapshot("compact",compact:true)
        m.refresh()
        try await waitForJob()
        precondition(m.hasAll && m.completed == 5)
        m.start()
        m.stop()
        precondition(!m.busy && m.count("cancelled") == 5 && m.count("unknown") == 0)
        precondition(m.hasResults && m.finished.count == 5)
        let restored = Model(defaults: defaults, timelinePath: path)
        restored.update(m.accounts)
        precondition(restored.checkedAt.count == 5 && restored.anomalies == ["studio","north","extra"])
        precondition(restored.batch.isEmpty && restored.hasResults && restored.finished.count == 5)
        precondition(restored.observations("spare").count == 2)
        let legacyPath = path + ".migration"
        for _ in 0..<2 {
            let migrated = Model(defaults: defaults, timelinePath: legacyPath)
            let old = migrated.observations("spare")
            precondition(old.count == 1 && old.first?.source == "旧版")
        }
        restored.notes["studio"] = "开发"
        restored.favorite("studio")
        let profile = Model(defaults: defaults, timelinePath: path)
        profile.update(Array(m.accounts.reversed()))
        precondition(profile.ordered.first?.id == "studio" && profile.search("开发").count == 1)
        profile.masked = true
        precondition(profile.search("开发").isEmpty && profile.alias("studio") == m.alias("studio"))
        precondition(profile.search("example.com").isEmpty)
        restored.smart = true
        restored.select()
        precondition(restored.plan(at: Date()).map(\.id) == ["studio"])
        precondition(restored.plan(at: Date().addingTimeInterval(21601)).map(\.id) == ["work01","studio"])
        let dates = restored.checkedAt
        var rows = m.accounts
        rows[0] = Account(id: "work01", label: "new", plan: "pro", off: true, models: [m.target])
        restored.update(rows)
        precondition(restored.checkedAt == dates && !restored.selected.contains("work01"))
        rows[1] = Account(id: "spare", label: "", plan: "", off: false, models: [])
        restored.update(rows)
        precondition(restored.results["spare"] == nil && restored.available.count == 4)
        m.smart = true
        m.start()
        precondition(m.batch == ["studio"])
        try await waitForJob()
        precondition(m.reportRows(round: true).map(\.id) == ["studio"])
        precondition(m.reportRows(round: false).count == 5)
        precondition(m.reportCard(round: true)?.lines.count == 2)
        precondition(m.actionTitle(m.picked).hasPrefix("复测"))
        print("First, mixed, retest and round-only report scopes OK")
        m.smart = false
        let t = Date()
        for (index, kind) in ["mismatch","unknown","match"].enumerated() {
            m.logCheck(Event(kind: kind, reason: kind == "unknown" ? "HTTP 529" : nil),
                       id: "work01", target: m.target, date: t.addingTimeInterval(Double(index)), source: "手动")
            let episode = Episode.latest(m.observations("work01"))
            precondition(episode != nil && (episode?.end != nil) == (index == 2))
        }
        m.timelineOpen = true
        try await snapshot("directory")
        m.timelineAccount = "work01"
        try await snapshot("timeline")
        precondition(!anchors(panel.contentView!).contains { $0.title == "时间线模型" })
        let mixed = [Observation(target: "B", source: "手动", date: t, event: Event(kind: "match"), bank: nil),
                     Observation(target: "A", source: "Orbit", date: t.addingTimeInterval(-1), event: Event(kind: "mismatch"), bank: nil)]
        let all = TimelineHistory(mixed, target: nil)
        precondition(all.entries.map(\.target) == ["B", "A"] && all.models == ["A", "B"])
        precondition(all.episodes.count == 1 && all.episodes["A"]?.end == nil)
        let onlyB = TimelineHistory(mixed, target: "B")
        precondition(onlyB.entries.count == 1 && onlyB.entries.first?.target == "B" && onlyB.episodes.isEmpty)
        m.timelineOpen = false
        let obs = try await ObservationReport.read(PulsePeriod.recent.range(at: Date()))
        precondition(obs.Total.rate == "66.7%" && obs.Total.Speed.Median == 90 && obs.Total.Canceled == 1)
        precondition(obs.Trend.reduce(0,+) == 3 && obs.Failures.values.reduce(0,+) == 1)
        precondition(obs.Total.Speed.P95 != nil)
        precondition(obs.Models.count == 2 && obs.Models.last?.First.Median == nil)
        let observatoryView = NSHostingView(rootView: ObservatoryDashboard().background(Color(nsColor: .windowBackgroundColor)))
        panel.contentView = observatoryView
        panel.setContentSize(CGSize(width: 820, height: 510))
        try await Task.sleep(for: .milliseconds(500))
        observatoryView.layoutSubtreeIfNeeded()
        let shot = observatoryView.bitmapImageRepForCachingDisplay(in: observatoryView.bounds)!
        observatoryView.cacheDisplay(in: observatoryView.bounds, to: shot)
        try shot.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]+"/observatory.png"))
        print("Observatory helper, decoding and dashboard OK")
        let pulseView = NSHostingView(rootView: PulseDashboard(model: m))
        panel.contentView = pulseView
        panel.setContentSize(CGSize(width: 440, height: 550))
        try await Task.sleep(for: .milliseconds(540))
        pulseView.layoutSubtreeIfNeeded()
        let image = pulseView.bitmapImageRepForCachingDisplay(in: pulseView.bounds)!
        pulseView.cacheDisplay(in: pulseView.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]+"/pulse.png"))
        print("Timeline migration, aliases, search, smart selection and recovery OK")
        m.choose("gpt-5.6-luna")
        precondition(m.picked.map(\.id) == ["studio"] && m.results.isEmpty)
        m.concurrency = 1
        m.start()
        try await waitForJob()
        precondition(m.count("match") == 1)
        m.choose("gpt-6.3-astra")
        precondition(m.results["studio"]?.kind == "mismatch")
        m.choose("gpt-5.6-luna")
        precondition(m.results["studio"]?.kind == "match")
        m.timelineOpen = true
        m.timelineAccount = "studio"
        try await snapshot("models")
        let historyPicker = popup("时间线模型")
        precondition(historyPicker.itemTitles == ["全部模型", "gpt-5.6-luna", "gpt-6.3-astra"])
        precondition(historyPicker.indexOfSelectedItem == 0)
        select(historyPicker, 2)
        try await Task.sleep(for: .milliseconds(80))
        precondition(historyPicker.indexOfSelectedItem == 2 && m.target == "gpt-5.6-luna")
        m.timelineOpen = false
        print("Target selection, isolated history, clickable details and top 3 OK")
        m.showDot = true
        try await snapshot("dot")
        precondition(panel.canBecomeKey)
        let nums = (0..<300).map { String(($0 * $0) % 355 + 1) }.joined(separator: ",")
        m.dotInput = "=== Q01 | demo ===\n\(nums)\n=== Q02 | demo ===\nAgent errored: fixture"
        m.pasteAndParseDot()
        for _ in 0..<500 where m.dotParsing { try await Task.sleep(for: .milliseconds(20)) }
        precondition(m.dotCollapsed && m.dotResults.first?.topCandidates.count == 3, m.dotError ?? "dot")
        try saveCard("dotCard")
        try await snapshot("dotResults")
        try await click(160,277)
        try await Task.sleep(for:.milliseconds(450))
        let view = panel.contentView!
        view.layoutSubtreeIfNeeded()
        let expanded = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: expanded)
        try expanded.representation(using: .png, properties: [:])!.write(to:
            URL(fileURLWithPath: CommandLine.arguments[1] + "/expanded.png"))
        try await clickHelp("编辑回复")
        precondition(!m.dotCollapsed)
        try await Task.sleep(for: .milliseconds(540))
        guard let editor = panel.firstResponder as? NSTextView else { fatalError("Editor did not focus") }
        editor.insertText("test", replacementRange: NSRange(location: 0, length: 0))
        precondition(m.dotInput.hasPrefix("test"))
        let selectAll = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        precondition(panel.performKeyEquivalent(with: selectAll))
        precondition(editor.selectedRange().length == editor.string.utf16.count)
        print("Dot edit focus, input and Cmd+A OK")

        m.lab = 1
        try await snapshot("museum")
        m.lab = 3
        try await snapshot("fortune")
        m.lab = 4
        try await snapshot("mix")
        m.lab = 2
        m.human = "7 17 42 123 19 42 89 211 17 7 343 5 3 11 22 42 32 50 1 2 188 99 222 87"
        let human = HumanSample(m.human,bank:bank)
        precondition(human.ready && human.top.count == 3 && human.histogram[41] == 3)
        precondition(!HumanSample(m.human + " 356",bank:bank).ready)
        precondition(!HumanSample("2 4",bank:bank).ready)
        precondition(bank.rank(human.histogram,gptOnly:true).allSatisfy { $0.model.contains("gpt") })
        try await snapshot("human")
        try saveCard("humanCard")
        var escaped = false
        panel.dismiss = { escaped = true }
        panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!)
        precondition(escaped)
        let orbit = Orbit(m, defaults: defaults)
        precondition(!orbit.enabled)
        let now = 100000.0
        for count in [1,2,3,4,10] {
            let pool = (0..<count).map { OrbitSlot(id: String($0), reset: 0, stale: false) }
            var records = [String:OrbitRecord]()
            let gap = 18000.0 / Double(count)
            for i in 0..<(count*8) {
                let t = now + gap*Double(i)
                let plan = OrbitPlan(pool, records, now: t)
                precondition(plan.due == String(i % count))
                records[plan.due!] = OrbitRecord(last: t, heldUntil: t+18000)
                precondition(OrbitPlan(pool, records, now: t+1).due == nil)
            }
        }
        let sample = Date()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: sample)!
        precondition(orbit.budget.limit == 30)
        orbit.setLimit(60)
        orbit.pauseScheduling(true)
        precondition(!orbit.budget.reserve(at: sample) && orbit.budget.limit == 60)
        orbit.pauseScheduling(false)
        precondition(orbit.budget.available(at: sample) && orbit.budget.limit == 60)
        orbit.setLimit(0)
        precondition(!orbit.budget.reserve(at: sample))
        orbit.refreshOnly()
        for _ in 0..<200 where orbit.reading { try await Task.sleep(for: .milliseconds(50)) }
        precondition(orbit.slots.count == 5 && orbit.slots.contains { $0.skip == "disabled" })
        precondition(orbit.slots.contains { $0.skip == "week" && $0.weekUsed == 100 && $0.fiveUsed == 35 && $0.reset > 0 })
        precondition(orbit.records.isEmpty && !orbit.enabled)
        precondition(m.quotas["studio"]?.remaining == 0 && m.quotas["studio"]?.next(at: Date()) != nil)
        precondition(m.quotas["work01"]?.remaining == 82)
        var active = OrbitSlot(id: "a", reset: now + 600, stale: false)
        precondition(active.window(OrbitRecord(), now: now).confirmed)
        active.estimated = true
        precondition(!active.window(OrbitRecord(), now: now).confirmed)
        active.skip = "week"
        precondition(OrbitPlan([active], [:], now: now).count == 0)
        orbit.toggle()
        for _ in 0..<200 where !orbit.status.contains("预算不足") { try await Task.sleep(for: .milliseconds(50)) }
        precondition(orbit.status.contains("预算不足") && orbit.records.isEmpty)
        orbit.setLimit(3)
        orbit.start()
        for _ in 0..<200 where orbit.lastEvent.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        precondition(orbit.pending == ["work01"], orbit.status + orbit.lastEvent)
        precondition(m.observations("work01").contains { $0.source == "Orbit" && $0.target == "gpt-6-luna" })
        precondition(orbit.budget.reserved(at: sample) == 3)
        precondition(!orbit.budget.reserve(at: sample) && orbit.budget.available(at: tomorrow))
        let dashboard = NSHostingView(rootView: OrbitDashboard(orbit: orbit))
        panel.contentView = dashboard
        panel.setContentSize(dashboard.fittingSize)
        try await Task.sleep(for: .milliseconds(540))
        let bitmap = dashboard.bitmapImageRepForCachingDisplay(in: dashboard.bounds)!
        dashboard.cacheDisplay(in: dashboard.bounds, to: bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+"/orbit.png"))
        orbit.toggle()
        orbit.flag("studio", "Astra 指纹异常 · gpt-5.6-luna")
        let restoredOrbit = Orbit(m, defaults: defaults)
        precondition(!restoredOrbit.budget.available(at: sample))
        precondition(restoredOrbit.pending.count == 2)
        let slots = [OrbitSlot(id:"work01",reset:0,stale:false),OrbitSlot(id:"extra",reset:0,stale:false)]
        precondition(OrbitPlan(slots,restoredOrbit.records,now:now).count == 1)
        for open in [false,true] {
            let v = NSHostingView(rootView: RiskCard(orbit: restoredOrbit, ids: restoredOrbit.pending, expanded: open, inset: 30))
            panel.contentView = v
            panel.setContentSize(NSSize(width:open ? 396 : 224, height:open ? 215 : 61))
            try await Task.sleep(for: .milliseconds(150))
            v.layoutSubtreeIfNeeded()
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in:v.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+(open ? "/risks.png" : "/slim.png")))
        }
        restoredOrbit.acknowledge("studio")
        restoredOrbit.flag("studio","Astra 指纹异常 · gpt-5.6-luna")
        precondition(restoredOrbit.pending == ["work01"] && restoredOrbit.risks.count == 2)
        restoredOrbit.restore("work01")
        precondition(restoredOrbit.pending.isEmpty && restoredOrbit.risks == ["studio"])
        let demo = Model(defaults: defaults, timelinePath: path + ".matrix")
        let labels = ["Orion · 01", "Vega · 02", "Altair · 03", "Sirius · 04", "Lyra · 05", "Atlas · 06"]
        let demoAccounts = labels.enumerated().map { i, label in
            Account(id: "demo-\(i)", label: label, plan: "Plus", off: i >= 4, models: ["gpt-6-luna"])
        }
        demo.update(demoAccounts)
        let stamp = Date()
        var demoSlots = [OrbitSlot]()
        for i in 0..<4 {
            let id = demoAccounts[i].id
            let end = stamp.addingTimeInterval(Double([138,24,263,85][i])*60)
            demoSlots.append(OrbitSlot(id:id, reset:end.timeIntervalSince1970, stale:false,
                                       weekUsed:[36,18,81,53][i], estimated:i == 3))
            demo.batch.insert(id)
            for j in 0..<12 {
                let mismatch = (i == 2 && j > 6) || (j == 3 && i == 0)
                let kind = mismatch ? "mismatch" : (j == 6 && i == 3 ? "unknown" : "match")
                let event = Event(kind: kind, prediction: mismatch ? "gpt-5.6-luna" : "gpt-6-luna")
                let time = stamp.addingTimeInterval(-Double((12-j)*3+i)*60)
                demo.logCheck(event, id: id, target: demo.target, date: time, source: "手动")
                demo.results[id] = event
                demo.checkedAt[id] = time
            }
        }
        demo.receiveQuotas(demoSlots, records: [:], at: stamp)
        let automatic = ["demo-1","demo-3","demo-0","demo-2","demo-4","demo-5"]
        precondition(demo.displayAccounts(at: stamp).map(\.id) == automatic && demo.picked.count == 4)
        precondition(demo.quotas["demo-3"]?.estimated == true)
        try await snapshot("Matrix-Native", source: demo)
        demo.moveAccount("demo-2", to:"demo-1", at: stamp)
        demo.update(demoAccounts.reversed())
        precondition(demo.displayAccounts(at: stamp).map(\.id) == ["demo-2","demo-1","demo-3","demo-0","demo-4","demo-5"])
        demo.setOrder([])
        precondition(demo.displayAccounts(at: stamp).map(\.id) == automatic)
        precondition(MatrixText.supports("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._/"))
        precondition(!MatrixText.supports("星云"))
        for (id, title) in [("gpt-6.3-astra", "ASTRA"), ("gpt-5.6-luna", "LUNA"),
                            ("gpt-6.1-terra", "TERRA"), ("gpt-6.2-sol", "SOL"),
                            ("gpt-7-nova-max", "NOVA-MAX"), ("gpt-5.4", "GPT-5.4"),
                            ("other-model", "OTHER-MODEL"), ("gpt-7-星云", "星云")] {
            precondition(MatrixWord.title(for: id) == title)
        }
        for id in ["gpt-6.1-terra", "gpt-6.2-sol", "gpt-7-nova-max"] {
            demo.update([Account(id: "demo-0", label: "Orion", plan: "Plus", off: false, models: [id])])
            precondition(demo.target == id)
            try await snapshot(MatrixWord.title(for: id), source: demo)
        }
        print("Dynamic model names and alphabet OK")
        print("Four enabled accounts, estimated reset, manual order after reimport OK")
        print("Orbit cadence, three Luna probes + automatic risk, persistence, acknowledgement and recovery OK")
        print("Single account, history, off change, unsupported removal, Dot bank, collapse and Esc OK")
        print("Swift selection, off-only, all, results, refresh and cancellation OK")
    }
}
