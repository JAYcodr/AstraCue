import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

@MainActor final class GatewayRadio {
    private var process: Process?
    private var input: Pipe?
    var active: Bool { process?.isRunning == true }

    func set(_ on: Bool) {
        process?.standardOutput.flatMap { $0 as? Pipe }?.fileHandleForReading.readabilityHandler = nil
        input = nil
        if active { process?.terminate() }
        process = nil
        Sonar.shared.ambient.stop()
        UserDefaults.standard.set(false, forKey: "gatewayRadio")
        guard on else { return }
        let helper = Process(), output = Pipe()
        input = Pipe()
        helper.standardInput = input
        helper.standardOutput = output
        helper.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("astra-check")
        output.fileHandleForReading.readabilityHandler = { [weak self, weak helper] handle in
            guard let cue = handle.availableData.max() else { handle.readabilityHandler = nil; return }
            Task { @MainActor in
                if let helper, self?.process === helper { Sonar.shared.radio(cue) }
            }
        }
        do {
            try helper.run()
            process = helper
            UserDefaults.standard.set(true, forKey: "gatewayRadio")
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            input = nil
        }
    }
}

extension EnvironmentValues {
    @Entry var ribbonInk: Color? = nil
}

enum Ribbon: Int, CaseIterable {
    case original, amber, phosphor, virtual, pea
    var name: String { ["原色", "琥珀 CRT", "辐射绿", "红黑 VB", "豌豆绿"][rawValue] }
    var ink: Color {
        [.white, Color(red: 1, green: 0.74, blue: 0.34), Color(red: 0.37, green: 1, blue: 0.52),
         Color(red: 1, green: 0.32, blue: 0.29), Color(red: 0.79, green: 0.89, blue: 0.48)][rawValue]
    }
}

struct RibbonKnob: View {
    @AppStorage("ribbon") var position = 0
    var body: some View {
        let ribbon = Ribbon(rawValue: position) ?? .original
        Button {
            position = (ribbon.rawValue + 1) % Ribbon.allCases.count
            Sonar.shared.play([520,920], duration: 0.023, mechanical: true)
        } label: {
            ZStack {
                Circle().fill(LinearGradient(colors: [.gray, .black], startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().strokeBorder(.white.opacity(0.34))
                Capsule().fill(ribbon == .original ? Face.orange : ribbon.ink).frame(width: 2, height: 7)
                    .offset(y: -5).rotationEffect(.degrees(Double(ribbon.rawValue-2)*64))
            }.frame(width: 21, height: 21).padding(4)
        }.accessibilityLabel("色带旋钮 · " + ribbon.name).help("色带旋钮 · " + ribbon.name + " · 点击换档")
    }
}

struct Ranch: View {
    @Environment(\.ribbonInk) private var ribbonInk
    @EnvironmentObject var m: Model
    let accounts: [Account]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 6)], spacing: 6) {
            ForEach(accounts) { a in
                let selected = m.selected.contains(a.id)
                let e = m.lastResult(a.id)
                let state = PetState(a.off, e, risk: m.orbitRisks[a.id])
                let quota = m.quotas[a.id]
                let energy = quota?.fiveRemaining
                let feeding = m.feeding == a.id
                Button { m.toggle(a) } label: {
                    VStack(spacing: 5) {
                        HStack {
                            Text(m.displayName(for: a)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 1)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? (ribbonInk ?? Face.orange) : Face.dim)
                        }
                        PetSprite(slot: m.petSlots[a.id] ?? 0, state: state, feeding: feeding, motion: m.panelMotion, selected: selected, seed: a.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % 32 })
                        Text(feeding ? "★ 预热中" : state.rawValue).foregroundStyle(feeding ? Face.wait : state.tint)
                        HStack(spacing: 2) {
                            ForEach(0..<10, id: \.self) { i in
                                Rectangle().fill(Double(i*10) < (energy ?? 0) ? state.tint : Face.key)
                            }
                        }.frame(height: 5)
                        Text("5h " + (energy.map { String(format:"%.0f%%", $0) } ?? "—") + (quota?.stale == true ? " · 旧" : ""))
                            .monospacedDigit().foregroundStyle(Face.dim)
                    }.font(.system(size: 11, weight: .medium)).padding(9)
                        .background(Face.panel, in: Cut()).overlay(Cut().stroke(selected ? (ribbonInk ?? Face.orange) : Face.key))
                }.buttonStyle(.plain).disabled(m.busy || !m.supports(a)).id(a.id)
                    .overlay(alignment:.bottomTrailing) {
                        if m.supports(a), ["match","mismatch","unknown"].contains(m.results[a.id]?.kind) {
                            PrintAccountButton(account:a).padding(.trailing,2)
                        }
                    }
            }
        }.padding(2)
    }
}

enum PetState: String {
    case asleep = "冬眠 zz", sick = "发烧 ✚", alien = "⚠ 疑似 5.6", tired = "过载 · 吐魂", fit = "精神抖擞", idle = "待确认"
    init(_ off: Bool, _ e: Event?, risk: String?) {
        if off { self = .asleep }
        else if risk?.contains("5.6") == true || (e?.kind == "mismatch" && e?.prediction?.contains("5.6-luna") == true) { self = .alien }
        else if e?.reason == "HTTP 529" || e?.reason == "overloaded" { self = .tired }
        else if e?.kind == "mismatch" || risk != nil { self = .sick }
        else { self = e?.kind == "match" ? .fit : .idle }
    }
    var tint: Color {
        switch self {
        case .alien, .sick: Face.bad
        case .tired: Face.wait
        case .fit: Face.good
        default: Face.dim
        }
    }
}

enum RanchArt {
    // Nine bits per row, least significant bit on the left. Keep slot order stable.
    static let animals: [(name: String, rows: [Int])] = [
        ("狸花猫", [130,198,238,254,186,511,495,124,198]),
        ("垂耳犬", [0,124,254,511,443,511,341,56,108]),
        ("长耳兔", [68,238,238,254,186,254,108,124,198]),
        ("青蛙", [0,198,495,443,511,511,131,254,387]),
        ("企鹅", [56,124,254,146,186,511,325,68,198]),
        ("赤狐", [257,387,455,495,443,254,124,40,16]),
        ("章鱼", [56,124,254,254,186,254,511,341,273]),
        ("小熊", [198,495,511,254,186,198,238,124,68]),
        ("螃蟹", [0,325,455,68,511,254,387,254,325]),
        ("猫头鹰", [257,387,511,273,443,495,254,84,108]),
        ("小鸡", [48,24,124,254,186,254,496,124,40]),
        ("梅花鹿", [325,455,130,511,254,186,124,40,56]),
        ("蝴蝶", [68,387,471,511,238,124,238,198,130]),
        ("河豚", [0,40,60,382,503,510,318,60,40]),
        ("乌龟", [0,0,120,180,495,509,510,132,198]),
        ("鲸鱼", [42,16,0,270,447,507,254,124,0])
    ]
    static let badges = [[Int](), [4,14,31,14,4], [17,21,31,31], [14,17,17,17,14],
                         [4,21,14,21,4], [10,31,31,14,4], [28,14,31,14,7], [4,14,21,4,4]]
}

struct PetSprite: View {
    let slot: Int
    let state: PetState
    let feeding, motion: Bool
    let selected: Bool
    let seed: Int
    @State private var hovered = false
    @State private var hops = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: feeding || hovered ? 0.1 : 0.25, paused: !motion)) { tick in
            let time = motion ? tick.date.timeIntervalSinceReferenceDate : 0
            let beat = motion ? (Int(time * 4) + seed) % 32 : 0
            let phase = beat % 8
            let curious = hovered && motion && state != .asleep
            let ink = state.tint
            let accent = ribbon ?? Face.orange
            Canvas { ctx, _ in
                func stamp(_ rows: [Int], _ left: Int, _ top: Int, _ color: Color, pitch: Int = 2, scale: CGFloat = 1) {
                    for (y, row) in rows.enumerated() {
                        for x in 0..<9 where row & (1 << x) != 0 {
                            let rect = CGRect(x: left+x*pitch, y: top+Int((CGFloat(y*pitch)*scale).rounded()), width: pitch == 4 ? 3 : pitch, height: pitch == 4 && scale < 1 ? 2 : (pitch == 4 ? 3 : pitch))
                            ctx.fill(Path(rect), with: .color(color))
                        }
                    }
                }
                let animal = RanchArt.animals[slot % RanchArt.animals.count]
                let badge = RanchArt.badges[(slot / RanchArt.animals.count) % RanchArt.badges.count]
                stamp(badge, 3, 5, ink)
                var x = 17, y = 5
                switch state {
                case .fit:
                    y -= [0,0,0,0,0,4,2,0][phase]
                case .idle:
                    if phase >= 4 { y += 1 }
                case .alien:
                    stamp([4,14,21,17,31], 55, 6, ink)
                    if phase == 3 { x += 2 }
                case .asleep:
                    stamp([7,4,2,1,7], 55+phase, 15-phase*2, ink.opacity(1-Double(phase)/9))
                case .tired:
                    stamp([14,31,21,31,31,21], 56+Int(3*sin(Double(phase))), 10-phase, ink.opacity(1-Double(phase)/9))
                case .sick:
                    if phase == 3 || phase == 5 { x -= 2 }
                    stamp([2,7,2], 57, 5+phase, Face.wait)
                }
                let resting = state == .asleep || state == .tired
                let height: CGFloat = resting ? (phase >= 4 ? 0.72 : 0.66) : 1
                stamp(animal.rows, x, y + Int(35 * (1-height)), ink, pitch: 4, scale: height)
                if feeding {
                    let step = Int(time*10) % 10
                    stamp([4,4,31,4,4], 53-step, 2+step*2, Face.wait)
                    stamp([2,7,2], 5, 24-step*2, Face.wait)
                } else if curious {
                    stamp([10,31,31,14,4], 53, 3+phase/3, accent)
                }
            }
        }.frame(width: 70, height: 42)
        .contentShape(Rectangle())
        .accessibilityLabel(Text(RanchArt.animals[slot % RanchArt.animals.count].name))
        .onHover { hovered = $0 }
        .onChange(of: selected) { _, on in
            if on && motion && state != .asleep { hops += 1 }
        }
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: hops) { sprite, lift in
            sprite.offset(y: motion ? lift : 0)
        } keyframes: { _ in
            LinearKeyframe(2, duration: 0.07)
            CubicKeyframe(-6, duration: 0.13)
            CubicKeyframe(1, duration: 0.14)
            CubicKeyframe(0, duration: 0.08)
        }
    }
    @Environment(\.ribbonInk) private var ribbon
}

struct TornPaper: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: .zero)
        for i in 0...80 { p.addLine(to: CGPoint(x: rect.width * CGFloat(i)/80, y: i%2 == 0 ? 0 : 9)) }
        for i in (0...80).reversed() { p.addLine(to: CGPoint(x: rect.width * CGFloat(i)/80, y: rect.height - (i%2 == 0 ? 0 : 9))) }
        p.closeSubpath()
        return p
    }
}

private struct TicketSprite: View {
    let stamp: String
    // Each row describes half of a symmetrical 23-pixel print head.
    private var rows: [String] {
        switch stamp {
        case "VERIFIED":
            return [
                "    #      #",
                "    ##    ##",
                "    ###  ###",
                "    ########",
                "    #  #  ##",
                "    ########",
                "            ",
                "   #########",
                "  ##########",
                " ###########",
                " ###  ######",
                " ## ## #####",
                " ########## ",
                "  ######### ",
                "   ######   ",
                "     #######",
                "       #####",
                "    ####    "
            ]
        case "MISMATCH":
            return [
                "  ###       ",
                "  ####      ",
                "  #  ##   ##",
                "  #   ######",
                "  ## #######",
                "  ##########",
                "   #########",
                "  ###     ##",
                " ###       #",
                "###   ##   #",
                " ##   ##  ##",
                "  ##     ###",
                "  ########  ",
                "    ####### ",
                "      ###  #",
                "        ####",
                "     ##     ",
                "    ####    "
            ]
        case "MIX":
            return [
                "        ####","        #   ","        #   ","        #   ",
                "       ##   ","      ##   #","     ##     ","    ##   #  ",
                "   ##       ","  ##  ###   "," ##  #######"," #  ########",
                " #  ###  ###"," #  ###  ###"," ##  #######","  ##########"
            ]
        default:
            return [
                "         ###","       #####","     #######","    ########",
                "   #########","   ###   ###","   ###   ###","   ###   ###",
                "   #########","   ######## ","   #######  ","   #########",
                "   #########","   ### ### #","   ##   #   "
            ]
        }
    }

    var body: some View {
        Canvas { ctx, _ in
            var pixels = Path()
            for (y,row) in rows.enumerated() {
                for (x,c) in row.enumerated() where c == "#" {
                    for col in [x,22-x] {
                        pixels.addRect(CGRect(x:col*5,y:y*5,width:5,height:5))
                    }
                }
            }
            ctx.fill(pixels, with: .color(.white))
        }.frame(width:115,height:CGFloat(rows.count*5)).accessibilityHidden(true)
    }
}

private struct TicketRule: View {
    var checker = false
    var body: some View {
        Canvas { ctx, size in
            var ink = Path()
            if checker {
                for i in 0..<Int(size.width/6) {
                    ink.addRect(CGRect(x:i*6,y:i%2*6,width:6,height:6))
                }
            } else {
                for x in stride(from:0.0,to:size.width,by:12) {
                    ink.addRect(CGRect(x:x,y:0,width:7,height:2))
                }
            }
            ctx.fill(ink, with:.color(.black))
        }.frame(height:checker ? 12 : 2)
    }
}

enum TicketStock: String, CaseIterable {
    case classic = "热敏白", peach = "落日橘", mint = "薄荷绿", iris = "星云紫"
    var dye: Color {
        switch self {
        case .classic: .black
        case .peach: Color(red:0.84,green:0.24,blue:0.08)
        case .mint: Color(red:0.01,green:0.44,blue:0.35)
        case .iris: Color(red:0.38,green:0.24,blue:0.76)
        }
    }
}

struct Ticket: View {
    var stock: TicketStock = .classic
    var detached = false
    private var dye: Color { stock.dye }
    let card: ReportCard
    let verdict: String
    let coupon: String
    let printed = Date()
    let number = String(format:"%06d",Int.random(in:0...999999))

    init(_ card: ReportCard) {
        self.card = card
        let jokes: [(String,String)]
        switch card.stamp {
        case "VERIFIED":
            jokes = [
                ("本次抽检，工牌和脸终于对上了。","放心加班券"),
                ("原装出厂，连叹气都是满血的。","满血续杯券"),
                ("模型本人已到岗，请甲方开始改需求。","需求撤回券")
            ]
        case "MISMATCH":
            let luna = card.title.contains("astra") && card.lines.contains { $0.contains("不匹配") && $0.contains("5.6-luna") }
            jokes = luna ? [
                ("花 Astra 的钱，享 5.6 的福。","差价追讨券"),
                ("点的 Astra，取餐叫号却是 5.6。","重新出餐券"),
                ("Astra 负责收款，5.6 负责上班？","替身下班券")
            ] : [
                ("工牌是你的，指纹谁的？","当面对质券"),
                ("这位替身，请先去人事部报到。","替身下班券"),
                ("您点的原味，怎么吃出了盲盒味？","重新出餐券")
            ]
        case "MIX":
            jokes = [("摇匀后饮用，严禁据此认亲。","再调一杯券"),("两份指纹，一杯家庭伦理剧。","禁止认亲券")]
        default:
            jokes = [("证人正在转圈，本庭决定先吃饭。","带薪等候券"),("证据还在加载，法官已经下班。","择日再审券"),("陪审团掉线了，暂时放过键盘。","合法摸鱼券")]
        }
        (verdict,coupon) = jokes.randomElement()!
    }

    var seal: String {
        switch card.stamp {
        case "VERIFIED": "PURE BLOOD"
        case "MISMATCH": "CAUGHT IN 4K"
        case "MIX": "LAB MIX"
        default: "PENDING"
        }
    }
    private var headline: String {
        switch card.stamp {
        case "VERIFIED": "纯血战神"
        case "MISMATCH": "狸猫换太子"
        case "MIX": "血统鉴定书"
        default: "择日再审"
        }
    }

    private var banner: some View {
        HStack(spacing: 20) {
            TicketSprite(stamp:card.stamp)
            VStack(alignment:.leading,spacing:10) {
                Text(headline).font(.system(size:42,weight:.black)).tracking(3)
                MatrixText(word:seal,pitch:3)
            }
            Spacer(minLength:0)
            VStack(spacing: 6) {
                ForEach(0..<3,id: \.self) { _ in MatrixMark(icon:.star,pitch:2) }
            }
        }.padding(.horizontal,22).frame(height:126)
            .foregroundStyle(.white).background(dye,in:Cut())
    }

    // Encode the fingerprint in alternating wide and narrow thermal bars.
    private var barcode: some View {
        Canvas { ctx, size in
            let bins = FingerprintBarcode.bins(card.values,count:60)
            var ink = Path()
            for i in bins.indices {
                let value = Int(bins[i]*1_000_000) + i
                let x = CGFloat(i)*size.width/60
                let h = size.height - (i%10 < 2 ? 0 : 5)
                ink.addRect(CGRect(x:x,y:0,width:CGFloat(1+value%3),height:h))
                ink.addRect(CGRect(x:x+4,y:0,width:CGFloat(1+(value/3)%3),height:h))
            }
            ctx.fill(ink,with:.color(.black))
        }.frame(height:36)
    }

    // Mirror the 20 bits of the serial into a tiny collectible alien.
    private var mascot: some View {
        Canvas { context, _ in
            let seed = Int(number) ?? 0
            for y in 0..<7 {
                let bits = y == 3 ? 5 : (seed >> (3 * y)) & 7
                for x in 0..<5 where bits & (1 << min(x,4-x)) != 0 {
                    context.fill(Path(CGRect(x:x*7,y:y*7,width:7,height:7)),with:.color(dye))
                }
            }
        }.frame(width:35,height:49)
    }

    private var voucher: some View {
        VStack(spacing:12) {
            HStack(spacing:18) {
                mascot
                VStack(alignment:.leading,spacing:4) {
                    Text("ASTRACUE   /   BONUS   •   " + number).font(.system(size:13,weight:.bold,design:.monospaced))
                    Text(coupon).font(.system(size:26,weight:.black)).tracking(3)
                }
                Spacer()
                MatrixText(word:"X1",pitch:3)
            }.foregroundStyle(dye).padding(16)
                .background(dye.opacity(0.09),in:Cut())
                .overlay(Cut().stroke(dye,lineWidth:2))
            if detached {
                Text("「" + verdict + "」").font(.system(size:20,weight:.bold))
            }
            barcode
            Text("AC-" + number + "    /    仅限群聊使用 · 盖章即作废").font(.system(size:14,weight:.medium,design:.monospaced))
        }
    }

    var body: some View {
        VStack(spacing:14) {
            if !detached {
                details
            }
            voucher
        }.font(.system(size:17,design:.monospaced)).padding(.horizontal,40).padding(.vertical,30)
            .frame(width:560).foregroundStyle(.black).background(Color.white,in:TornPaper())
            .environment(\.colorScheme,.light)
    }

    private var details: some View {
        VStack(spacing:14) {
            TicketRule(checker:true)
            HStack {
                MatrixText(word:"ASTRACUE",pitch:3)
                Spacer()
                Text(card.stamp == "MIX" ? "赛博调酒台" : "赛博验身处").font(.system(size:20,weight:.black)).tracking(4)
            }
            HStack {
                Text(card.stamp == "MIX" ? "配方存根" : "验身判决书")
                Text("NO." + number)
                Spacer()
                Text(printed.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute()))
            }.font(.system(size:14,weight:.medium,design:.monospaced))
            banner
            Text("「" + verdict + "」").font(.system(size:21,weight:.bold)).minimumScaleFactor(0.8).lineLimit(1)
            TicketRule()
            HStack {
                Text(card.title).font(.system(size:22,weight:.heavy,design:.monospaced))
                Spacer()
                Text(card.stamp == "MIX" ? "BLEND" : "MODEL").bold()
            }
            if let rows = card.ticketRows {
                if let summary = card.lines.first, card.lines.count > rows.count {
                    Text(summary).frame(maxWidth:.infinity,alignment:.leading)
                }
                ForEach(rows.indices,id: \.self) { i in
                    let row = rows[i]
                    HStack(spacing:10) {
                        Text(row.name).fontWeight(.semibold)
                        Text(row.status).font(.system(size:15,weight:.bold))
                            .frame(width:66,height:24)
                            .foregroundStyle(row.status == "不匹配" ? .white : .black)
                            .background(row.status == "不匹配" ? Color.black : Color.white)
                            .border(.black,width:1)
                        Text(row.model).frame(maxWidth:.infinity,alignment:.trailing)
                    }
                }
            } else {
                ForEach(card.lines.indices,id: \.self) { i in
                    HStack(alignment:.top) {
                        Text(String(format:"%02d",i+1)).bold()
                        Text(card.lines[i]).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
            TicketRule()
            Text("仅供娱乐 · 数字指纹相似性无法证明后端身份或来源").font(.system(size:14))
            HStack(spacing:8) {
                Text("✂︎").font(.system(size:22))
                TicketRule()
                Text("沿虚线撕下").font(.system(size:13))
            }
        }
    }
}

struct Blend {
    let a, b: String
    let fraction: Double
    let values: [Double]

    init(_ a: String, _ b: String, _ fraction: Double, _ bank: DotScorer) {
        self.a = a
        self.b = b
        self.fraction = fraction
        values = zip(bank.profiles[a]!, bank.profiles[b]!).map { fraction*$0 + (1-fraction)*$1 }
    }

    static func dot(_ x: [Double], _ y: [Double]) -> Double {
        zip(x,y).reduce(0.0) { $0 + $1.0 * $1.1 }
    }

    // Project the target onto every line segment between two other profiles.
    static func fit(_ id: String, _ bank: DotScorer) -> Blend? {
        guard let target = bank.profiles[id] else { return nil }
        let names = bank.profiles.keys.filter { $0 != id }.sorted()
        let vectors = names.map { zip(bank.profiles[$0]!,target).map(-) }
        let norms = vectors.map { dot($0,$0) }
        var best: Blend?
        var loss = Double.infinity
        for i in names.indices {
            for j in 0..<i {
                let cross = dot(vectors[i], vectors[j])
                let length = norms[i]+norms[j]-2*cross
                let w = length > 1e-16 ? min(1,max(0,(norms[j]-cross)/length)) : 0.5
                let error = norms[j]+2*w*(cross-norms[j])+w*w*length
                if error < loss {
                    loss = error
                    best = Blend(names[i],names[j],w,bank)
                }
            }
        }
        return best
    }

    func lines(_ bank: DotScorer, target: String?) -> [String] {
        let percent = Int((fraction*100).rounded())
        var rows = ["\(percent)%  ×  " + a, "\(100-percent)%  ×  " + b]
        if let target, let q = bank.profiles[target] {
            let diff = zip(values,q).map(-)
            rows.append(String(format: "双模型最小二乘 · RMSE %.6f", sqrt(Self.dot(diff,diff)/Double(q.count))))
        } else {
            let norm = Self.dot(values,values)
            let scores = bank.profiles.compactMap { name, q -> (String,Double)? in
                guard name != a && name != b else { return nil }
                return (name, Self.dot(values,q)/sqrt(max(1e-30,norm*Self.dot(q,q))))
            }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            rows += scores.prefix(3).map { String(format:"cos %.4f  ·  ", $0.1) + $0.0 }
        }
        return rows
    }
}

struct MixingDesk: View {
    let bank: DotScorer
    @EnvironmentObject var m: Model
    @State private var first = ""
    @State private var second = ""
    @State private var ratio = 70.0
    @State private var reverse = false
    var body: some View {
        let ids = bank.profiles.keys.sorted()
        let a = ids.contains(first) ? first : ids.first ?? ""
        let others = ids.filter { $0 != a }
        let b = others.contains(second) ? second : others.first ?? ""
        if ids.count >= 3 {
            Picker("模式", selection: $reverse) {
                Text("调酒 · 找近亲").tag(false)
                Text("反推 · 双模型配方").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack {
                    Text("拖入下方 ↓").foregroundStyle(Face.dim)
                    ForEach(ids, id: \.self) { id in
                        Text(id).padding(6).background(Face.orange.opacity(0.14), in: Cut()).draggable(id)
                    }
                }
            }.frame(height: 31)
            picker(reverse ? "目标" : "基酒", a, ids, $first)
            if !reverse {
                picker("调味", b, others, $second)
                HStack {
                    Text("\(Int(ratio))%").monospacedDigit()
                    Slider(value: $ratio, in: 0...100, step: 1)
                    Text("\(100-Int(ratio))%").monospacedDigit()
                }
            }
            if let mix = reverse ? Blend.fit(a,bank) : Blend(a,b,ratio/100,bank) {
                let lines = mix.lines(bank, target: reverse ? a : nil)
                FingerprintBarcodeView(values: mix.values, tint: Face.orange).frame(height: 82).padding().dashboardCard()
                Text(reverse ? "最佳拟合  /  已排除目标自身" : "全库近亲  /  已排除两款原料").foregroundStyle(Face.dim)
                ForEach(lines, id: \.self) { line in
                    Text(line).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading).padding(8).background(Face.key, in: Cut())
                }
                Text("仅供娱乐 · 比例描述数字分布拟合，无法推断模型来源。").foregroundStyle(Face.dim)
                Button("复制血统鉴定书") {
                    m.copyImage(Ticket(ReportCard(title: reverse ? a : "1–355  /  混合指纹", lines: lines, values: mix.values, stamp: "MIX")))
                }.buttonStyle(FaceButton())
            }
        } else { Text("至少需要三个模型") }
    }

    func picker(_ label: String, _ current: String, _ names: [String], _ selection: Binding<String>) -> some View {
        HStack {
            Text(label).foregroundStyle(Face.dim)
            Text(current).lineLimit(1)
            Spacer()
            Image(systemName: "chevron.down")
        }.padding(10).background(Face.key, in: Cut()).overlay {
            CuePopup(titles: names, selected: names.firstIndex(of: current) ?? 0) { i in selection.wrappedValue = names[i] }
        }.dropDestination(for: String.self) { items, _ in
            guard let id = items.first, names.contains(id) else { return false }
            selection.wrappedValue = id
            return true
        }
    }
}

struct Fortune: View {
    @Environment(\.ribbonInk) private var ribbonInk
    let bank: DotScorer
    @State private var seed: Int?
    @State private var extra = 0
    @State private var offset = 0
    @State private var source = ""
    @EnvironmentObject var m: Model

    var body: some View {
        let ids = bank.profiles.keys.sorted()
        if let seed, !ids.isEmpty {
            let id = ids[(seed + offset) % ids.count]
            let p = bank.profiles[id]!
            let concentration = Blend.dot(p,p) * Double(p.count)
            let rank = bank.profiles.values.filter { Blend.dot($0,$0) < concentration / Double(p.count) }.count
            let luna = id.contains("5.6-luna")
            let ink = luna ? Face.wait : (ribbonInk ?? Face.orange)
            VStack(spacing: 14) {
                Text(extra == 0 ? "今日守护模型" : "加抽  /  第 \(extra) 签").foregroundStyle(Face.dim)
                VStack(spacing: 13) {
                    MatrixText(word: String(format: "%03d", ids.firstIndex(of: id)!+1), pitch: 3)
                    Canvas { ctx, _ in
                        for y in 0..<23 {
                            for x in 0...11 {
                                let i = (y*12+x)%p.count
                                let bit = Int(p[i]*1e8)%5
                                if bit < 2 || abs(11-y)+x == 11 {
                                    for col in [x,22-x] {
                                        ctx.fill(Path(CGRect(x: col*6, y: y*6, width: 5, height: 5)), with: .color(ink.opacity(bit == 0 ? 0.55 : 1)))
                                    }
                                }
                            }
                        }
                    }.frame(width: 138, height: 138)
                    Text(id).font(.headline)
                }.padding(20).frame(minWidth: 254).foregroundStyle(ink)
                    .background(Face.base, in: Cut()).overlay(Cut().stroke(ink))
                    .id(id).transition(.opacity.combined(with: .scale(scale: 0.94)))
                Text(luna ? "⚠ 今日大凶 · 小心降智，宜摸鱼" : rank >= ids.count * 2/3 ? "偏执狂 · 宜写 Rust 抓 Bug，忌重构祖传代码" :
                        rank < ids.count/3 ? "端水大师 · 宜糊弄周报，忌上线发版" : "巡航员 · 宜补测试，忌周五改接口")
                    .font(.headline).foregroundStyle(ink)
                Text(String(format: "集中度 %.2f × 均匀分布  ·  %@", concentration, source)).foregroundStyle(Face.dim)
                HStack {
                    Button("回到今日") { extra = 0; offset = 0 }.disabled(extra == 0)
                    Button("再抽一签") {
                        withAnimation(m.matrixMotion && !Theme.reduceMotion ? Dial.pop : nil) {
                            extra += 1
                            offset = (offset + Int.random(in: 1...max(1, ids.count-1))) % ids.count
                        }
                        Sonar.shared.play([440,660,880])
                    }
                }.buttonStyle(FaceButton())
                Text("全库 \(ids.count) 款 · 仅供娱乐").foregroundStyle(Face.dim)
            }.frame(maxWidth: .infinity)
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                    self.seed = nil
                    extra = 0
                    offset = 0
                }
        } else { ProgressView().task { await draw() } }
    }

    func draw() async {
        let now = Date()
        let day = Int(Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        let prefs = UserDefaults.standard
        if prefs.integer(forKey: "fortune.day") == day {
            seed = prefs.integer(forKey: "fortune.seed")
            source = prefs.string(forKey: "fortune.source") ?? "日期签"
            return
        }
        let report = try? await ObservationReport.read(now.addingTimeInterval(-86400)...now)
        let ok = report?.Total.OK ?? 0, failed = report?.Total.Failed ?? 0
        source = ok+failed > 0 ? "首抽前 24h · \(ok+failed) 次 / \(failed) 失败" : "日期签 · 无可用流量"
        let value = day/86400 * 7919 + ok*31 + failed*97
        prefs.set(day, forKey: "fortune.day")
        prefs.set(value, forKey: "fortune.seed")
        prefs.set(source, forKey: "fortune.source")
        seed = value
    }
}

enum ReceiptScope: Equatable {
    case round, recent, account(String)
}

// Keep the exact raster the user reviewed, including its randomized joke and serial.
struct ReceiptPreview: Identifiable {
    let id = UUID()
    let scope: ReceiptScope
    let ticket: Ticket
    let image: CGImage?
    let png: Data?

    @MainActor init(_ card: ReportCard, scope: ReceiptScope) {
        self.init(Ticket(card),scope:scope)
    }

    @MainActor init(_ ticket: Ticket, scope: ReceiptScope) {
        self.scope = scope
        self.ticket = ticket
        let renderer = ImageRenderer(content:ticket)
        renderer.scale = 2
        image = renderer.cgImage
        png = image.flatMap { NSBitmapImageRep(cgImage:$0).representation(using:.png,properties:[:]) }
    }

    @MainActor func copy(to board: NSPasteboard) -> Bool {
        guard let png else { return false }
        board.clearContents()
        return board.setData(png,forType:.png)
    }
}

extension Model {
    func previewReceipt(_ scope: ReceiptScope) {
        guard page == .accounts, lab == 0 else { return }
        let id: String?
        if case .account(let key) = scope { id = key } else { id = nil }
        guard let card = reportCard(round:scope == .round,anonymous:true,accountID:id) else { return }
        var ticket = Ticket(card)
        ticket.stock = ticketPreview?.ticket.stock ?? .classic
        ticketPreview = ReceiptPreview(ticket,scope:scope)
    }
}

struct PrintAccountButton: View {
    @EnvironmentObject private var m: Model
    let account: Account
    var body: some View {
        Button { m.previewReceipt(.account(account.id)) } label: {
            Image(systemName:"printer.fill").font(.system(size:13))
                .foregroundStyle(.white).frame(width:29,height:32).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("打印小票 " + m.displayName(for:account))
            .help("仅打印此账号的匿名验身小票")
    }
}

struct ReceiptDesk: View {
    @EnvironmentObject private var m: Model
    @Environment(\.ribbonInk) private var ribbonInk
    let receipt: ReceiptPreview
    @State private var message = ""

    private var scopes: [ReceiptScope] {
        (m.completed > 0 ? [.round] : []) + [.recent] + m.displayAccounts(at:.now)
            .filter { m.supports($0) && m.lastResult($0.id) != nil }
            .map { .account($0.id) }
    }
    private func title(_ scope: ReceiptScope) -> String {
        switch scope {
        case .round: return "本轮已完成"
        case .recent: return "最近结果"
        case .account(let id):
            guard let account = m.accounts.first(where: { $0.id == id }) else { return "单个账号" }
            return m.displayName(for:account)
        }
    }
    private func save() {
        guard let data = receipt.png else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = (receipt.ticket.detached ? "AstraCue-趣味券-" : "AstraCue-小票-") + receipt.ticket.number + ".png"
        panel.canCreateDirectories = true
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to:url,options:.atomic)
            message = "已保存 PNG"
        } catch { message = "保存失败，请换个位置重试" }
    }
    var body: some View {
        let choices = scopes
        let ink = ribbonInk ?? Face.orange
        VStack(spacing:12) {
            HStack(spacing:12) {
                Button { m.ticketPreview = nil } label: {
                    Image(systemName:"chevron.left").frame(width:32,height:32).background(Face.key,in:Cut())
                }.accessibilityLabel("返回检测")
                Text("赛博验身处").font(.headline)
                Spacer()
                HStack {
                    Text(title(receipt.scope)).truncationMode(.middle)
                    Spacer(minLength:4)
                    Image(systemName:"chevron.down")
                }.lineLimit(1).font(Face.label).padding(.horizontal,12).frame(width:226,height:32)
                    .background(Face.key,in:Cut()).overlay {
                        CuePopup(titles:choices.map(title),selected:choices.firstIndex(of:receipt.scope)) { i in
                            guard choices.indices.contains(i) else { return }
                            m.previewReceipt(choices[i])
                        }
                    }.accessibilityLabel("小票范围").help("选择本轮、最近或单个账号")
            }
            HStack(spacing:6) {
                ForEach(TicketStock.allCases,id: \.self) { stock in
                    let chosen = receipt.ticket.stock == stock
                    Button {
                        guard !chosen else { return }
                        var next = receipt.ticket
                        next.stock = stock
                        m.ticketPreview = ReceiptPreview(next,scope:receipt.scope)
                    } label: {
                        HStack(spacing:5) {
                            Circle().fill(stock == .classic ? .white : stock.dye).frame(width:10,height:10)
                            Text(stock.rawValue)
                        }.font(.system(size:12,weight:.semibold)).padding(.horizontal,9).frame(height:30)
                            .background(Face.key,in:Cut()).overlay(Cut().stroke(chosen ? ink : .clear,lineWidth:1.5))
                    }.accessibilityAddTraits(chosen ? .isSelected : [])
                }
                Spacer()
                Button {
                    var next = receipt.ticket
                    next.detached.toggle()
                    m.ticketPreview = ReceiptPreview(next,scope:receipt.scope)
                } label: {
                    Label(receipt.ticket.detached ? "拼回整票" : "撕下趣味券",systemImage:receipt.ticket.detached ? "receipt" : "scissors")
                        .font(.system(size:12,weight:.bold)).foregroundStyle(ink).frame(height:30)
                }
            }.buttonStyle(.plain)
            ScrollView {
                if let image = receipt.image {
                    Image(decorative:image,scale:2).resizable().scaledToFit()
                        .frame(maxWidth:404).padding(.vertical,8)
                        .frame(maxWidth:.infinity)
                        .accessibilityElement().accessibilityLabel(receipt.ticket.seal + " " + receipt.ticket.verdict)
                } else {
                    Text("小票过长，请在右上角选择单个账号").padding()
                }
            }.background(Face.panel,in:Cut())
            HStack {
                Text(message.isEmpty ? (receipt.ticket.detached ? "只导出趣味券" : "已匿名 · 导出整票") : message)
                    .font(.system(size:12)).foregroundStyle(Face.dim)
                Spacer()
                Button("再打一张") {
                    var next = Ticket(receipt.ticket.card)
                    next.stock = receipt.ticket.stock
                    next.detached = receipt.ticket.detached
                    m.ticketPreview = ReceiptPreview(next,scope:receipt.scope)
                }.buttonStyle(FaceButton()).help("保留检测结果，重新抽取判词和票号")
                Button("保存 PNG") { save() }.buttonStyle(FaceButton()).disabled(receipt.png == nil)
                Button {
                    message = receipt.copy(to:.general) ? "已复制，可粘贴分享" : "复制失败，请重试"
                } label: {
                    Label(receipt.ticket.detached ? "复制券" : "复制小票",systemImage:"doc.on.doc").font(.system(size:13,weight:.semibold))
                        .foregroundStyle(.black).frame(width:112,height:40).background(ink,in:Cut())
                }.disabled(receipt.png == nil)
            }
        }.padding(18).frame(maxWidth:.infinity,maxHeight:.infinity).background(FacePlate())
    }
}
