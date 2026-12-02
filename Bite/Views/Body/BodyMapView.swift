import SwiftUI

/// From the fasting plan: the two bodies it compares, today's and the one on the day it shows.
/// They are looked at here, never kept: your own body and goal stay as you set them.
struct BodyPreview: Equatable {
    var sex: Sex
    var heightCm: Double
    var now: BodyNumbers
    var then: BodyNumbers
    /// The day's name, as the plan writes it.
    var day: String
}

/// What your body screen keeps between visits, as JSON.
struct BodyMapSettings: Codable, Equatable {
    static let key = "bodymap2"

    var sex: String
    var heightCm: Double
    var now: BodyNumbers
    var goal: BodyNumbers
    var outfit = BodyOutfit.fat.rawValue
    var move = BodyMove.auto.rawValue
    var tone = 1
    /// Your tape measures, in cm, once you have typed them.
    var waist: Double?
    var neck: Double?
    var hips: Double?
    /// You turned the bodies once: the hint has done its job.
    var turned = false
    /// You set your weight here: your weighings no longer move it.
    var weightTouched = false

    var frame: BodyFrame { BodyFrame(sex: Sex(rawValue: sex) ?? .female, heightCm: heightCm) }

    /// Both bodies kept inside what a human can be.
    mutating func settle() {
        heightCm = min(max(heightCm.rounded(), 140), 210)
        tone = min(max(tone, 0), BodyInk.tones.count - 1)
        now = frame.settle(now, goal: false)
        goal = frame.settle(goal, goal: true)
    }

    static func load() -> BodyMapSettings? {
        UserDefaults.standard.string(forKey: key)
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(BodyMapSettings.self, from: $0) }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(text, forKey: BodyMapSettings.key)
    }

    /// The first visit: your numbers from the goal calculator and your weighings, your body fat
    /// estimated from them (Deurenberg), and a first goal to look at: the muscle you have at an
    /// athletic body fat.
    static func fresh(currentKg: Double?) -> BodyMapSettings {
        let defaults = UserDefaults.standard
        let sex = Sex(rawValue: defaults.string(forKey: "body.sex") ?? "") ?? .female
        let height = defaults.object(forKey: "body.height") != nil ? defaults.double(forKey: "body.height") : (sex == .male ? 176 : 164)
        let kg = currentKg ?? (defaults.object(forKey: "body.weight") != nil ? defaults.double(forKey: "body.weight") : (sex == .male ? 80 : 65))
        let age = defaults.object(forKey: "body.age") != nil ? defaults.integer(forKey: "body.age") : 30
        let you = FastingBody(sex: sex, age: age, heightCm: height, weightKg: kg, moving: .usual(for: .light))
        let frame = BodyFrame(sex: sex, heightCm: height)
        let now = frame.settle(BodyNumbers(kg: kg, fat: (you.fatShare * 100).rounded()), goal: false)
        var settings = BodyMapSettings(sex: sex.rawValue, heightCm: height, now: now, goal: frame.firstGoal(from: now))
        settings.settle()
        return settings
    }
}

/// Your body: you now beside the body you want, drawn in ink and moving on one stage, each made
/// of two numbers, a weight and a body fat. The fat is printed on the body in amber dots, so the
/// change shows before a word is read. You pick yourself from bodies at your weight and the goal
/// the same way; it says how long the change takes naturally and what it takes. Under them,
/// every body at your height, muscle down and fat across. It shows a build, never a picture of
/// you, and it says so.
struct BodyMapView: View {
    /// Your weight now: the trend of your weighings.
    let currentKg: Double?
    /// Opened from the fasting plan: only the stage, with the plan's two bodies.
    var preview: BodyPreview?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var scheme

    @State private var map: BodyMapSettings
    @State private var studio = BodyStudio()
    @State private var stageOnScreen = true
    @State private var frameOpen: Bool
    @State private var tapeOpen: Bool
    @State private var methodOpen: Bool
    /// A body in the chart became the goal.
    @State private var chosen = 0

    private static let lineupSize = CGSize(width: 58, height: 125)

    init(currentKg: Double?, preview: BodyPreview? = nil) {
        self.currentKg = currentKg
        self.preview = preview
        let defaults = UserDefaults.standard
        #if DEBUG
        // A screenshot that sets the screen up starts from a first visit, whatever the shot before kept.
        let staged = defaults.volatileDomain(forName: UserDefaults.argumentDomain).keys.contains { $0.hasPrefix("bodymap") && $0 != BodyMapSettings.key }
        let open = (frame: defaults.bool(forKey: "bodymap.frame"), tape: defaults.bool(forKey: "bodymap.tape"), method: defaults.bool(forKey: "bodymap.method"))
        #else
        let staged = false, open = (frame: false, tape: false, method: false)
        #endif
        var map = (staged ? nil : BodyMapSettings.load()) ?? BodyMapSettings.fresh(currentKg: currentKg)
        // Your weighings move you here, until you set your weight yourself.
        if let currentKg, !map.weightTouched, abs(currentKg - map.now.kg) >= 0.25 {
            map.now.kg = currentKg
        }
        if let preview {
            map.sex = preview.sex.rawValue
            map.heightCm = preview.heightCm
            map.now = preview.now
            map.goal = preview.then
        }
        #if DEBUG
        // `-bodymap.now 85:30` and `-bodymap.goal 72:15` (kilos and body fat), `-bodymap.sex`,
        // `-bodymap.height`, `-bodymap.outfit fat|body|clothes`, `-bodymap.move auto|stand|walk|strike|flex`,
        // `-bodymap.tone 0...4`, `-bodymap.waist 100`, `-bodymap.neck 40`, and `-bodymap.frame`,
        // `-bodymap.tape`, `-bodymap.method YES` to open a fold, set the screen up for screenshots.
        func numbers(_ key: String) -> BodyNumbers? {
            let parts = (defaults.string(forKey: key) ?? "").split(separator: ":").compactMap { Double($0) }
            return parts.count == 2 ? BodyNumbers(kg: parts[0], fat: parts[1]) : nil
        }
        if let sex = defaults.string(forKey: "bodymap.sex") { map.sex = sex }
        if defaults.object(forKey: "bodymap.height") != nil { map.heightCm = defaults.double(forKey: "bodymap.height") }
        if let now = numbers("bodymap.now") {
            map.now = now
            map.weightTouched = true
        }
        if let goal = numbers("bodymap.goal") { map.goal = goal }
        if let outfit = defaults.string(forKey: "bodymap.outfit") { map.outfit = outfit }
        if let move = defaults.string(forKey: "bodymap.move") { map.move = move }
        if defaults.object(forKey: "bodymap.tone") != nil { map.tone = defaults.integer(forKey: "bodymap.tone") }
        if defaults.object(forKey: "bodymap.waist") != nil { map.waist = defaults.double(forKey: "bodymap.waist") }
        if defaults.object(forKey: "bodymap.neck") != nil { map.neck = defaults.double(forKey: "bodymap.neck") }
        #endif
        map.settle()
        _map = State(initialValue: map)
        _frameOpen = State(initialValue: open.frame)
        _tapeOpen = State(initialValue: open.tape)
        _methodOpen = State(initialValue: open.method)
    }

    private enum Which {
        case now, goal
    }

    private enum Anchor: Hashable {
        case stage, now, goal, chart, bottom
    }

    private var frame: BodyFrame { map.frame }
    private var sex: Sex { frame.sex }
    private var female: Bool { sex == .female }
    private var outfit: BodyOutfit { BodyOutfit(rawValue: map.outfit) ?? .fat }
    private var move: BodyMove { BodyMove(rawValue: map.move) ?? .auto }
    private var glass: Bool { scheme == .dark }
    private var ink: BodyInk { BodyInk(tone: map.tone, cutOut: glass) }
    private var heightText: String { "\(Int(map.heightCm)) " + "cm" }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        stagePane
                            .glassGroup()
                            .id(Anchor.stage)
                        if preview == nil {
                            bodyPane(.now)
                                .glassGroup(after: 30)
                                .id(Anchor.now)
                            bodyPane(.goal)
                                .glassGroup(after: 30)
                                .id(Anchor.goal)
                            chartPane(reader)
                                .glassGroup(after: 30)
                                .id(Anchor.chart)
                            method
                                .padding(.top, 14)
                                .id(Anchor.bottom)
                        }
                    }
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .overlay(alignment: .top) { RoomTop() }
                .roomBackground()
                .navigationTitle("Your body")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .keyboardDone()
                .onAppear {
                    studio.scale = displayScale
                    studio.start()
                    request()
                }
                .onChange(of: map) { _, settings in
                    keep(settings)
                    request()
                }
                .onChange(of: scheme) { _, _ in request() }
                .onChange(of: studio.phase) { _, _ in request() }
                // Your weighings can arrive after the screen opens.
                .onChange(of: currentKg) { _, kilograms in
                    guard let kilograms, !map.weightTouched, preview == nil else { return }
                    update { $0.now.kg = kilograms }
                }
                .sensoryFeedback(Feel.click, trigger: chosen)
                #if DEBUG
                .task {
                    // `-anchor now|goal|chart|bottom` scrolls there, for screenshots.
                    guard let anchor = UserDefaults.standard.string(forKey: "anchor") else { return }
                    try? await Task.sleep(for: .seconds(1))
                    switch anchor {
                    case "now": reader.scrollTo(Anchor.now, anchor: .top)
                    case "goal": reader.scrollTo(Anchor.goal, anchor: .top)
                    case "chart": reader.scrollTo(Anchor.chart, anchor: .top)
                    case "bottom": reader.scrollTo(Anchor.bottom, anchor: .bottom)
                    default: break
                    }
                }
                #endif
            }
        }
    }

    /// Every change goes through here: both bodies settle back inside what a human can be.
    private func update(_ change: (inout BodyMapSettings) -> Void) {
        var next = map
        change(&next)
        next.settle()
        if next != map { map = next }
    }

    /// What is kept for next time. A fast's day is only looked at: there, how the bodies are
    /// drawn is kept and your own numbers stay as they were.
    private func keep(_ settings: BodyMapSettings) {
        guard preview != nil else {
            settings.save()
            return
        }
        var mine = BodyMapSettings.load() ?? BodyMapSettings.fresh(currentKg: currentKg)
        mine.outfit = settings.outfit
        mine.move = settings.move
        mine.tone = settings.tone
        mine.turned = settings.turned
        mine.save()
    }

    private func numbers(_ which: Which) -> BodyNumbers {
        which == .now ? map.now : map.goal
    }

    private func percentText(_ percent: Double) -> String {
        (percent / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    private func signedWeight(_ kilos: Double) -> String {
        (kilos < 0 ? "−" : "+") + abs(kilos).weightText
    }

    private func bmi(_ body: BodyNumbers) -> Double {
        body.kg / pow(map.heightCm / 100, 2)
    }

    /// What the studio should draw now: the stage's two bodies, the pickers' and the chart's.
    private func request() {
        let frame = self.frame
        studio.show([(stageKey(map.now), frame, map.now), (stageKey(map.goal), frame, map.goal)])
        guard preview == nil else { return }
        studio.want(lineupPictures(map.now), in: .now)
        studio.want(lineupPictures(map.goal), in: .goal)
        studio.want(chartPictures, in: .chart)
    }

    private func stageKey(_ body: BodyNumbers) -> String {
        let sliders = frame.sliders(body)
        return "\(map.sex)|\(Int((sliders.muscle * 1000).rounded()))|\(Int((sliders.weight * 1000).rounded()))"
    }

    private func picture(_ body: BodyNumbers, _ size: CGSize) -> BodyPicture {
        BodyPicture(frame: frame, body: body, tone: map.tone, cutOut: glass, size: size)
    }

    // MARK: The stage

    private var stagePane: some View {
        VStack(alignment: .leading, spacing: 14) {
            if preview == nil { frameRow }
            stage
            stageLabels
        }
    }

    /// Your sex, height and skin in one line, a tap to change them.
    private var frameRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.respond) { frameOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(hex: BodyInk.tones[map.tone]))
                        .overlay { Circle().strokeBorder(Theme.ink.opacity(0.25), lineWidth: 1) }
                        .frame(width: 14, height: 14)
                    Text(verbatim: "\(sex.title) · \(heightText)")
                        .font(.ui(15))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                        .rotationEffect(.degrees(frameOpen ? 180 : 0))
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Sex, height and skin"))
            .accessibilityValue(Text(verbatim: "\(sex.title), \(heightText)"))
            if frameOpen {
                VStack(spacing: 0) {
                    Picker("Sex", selection: sexBinding) {
                        ForEach(Sex.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 12)
                    HStack(spacing: 10) {
                        Text("Height")
                            .font(.ui(16))
                            .foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text(verbatim: heightText)
                            .font(.number(17))
                            .monospacedDigit()
                            .foregroundStyle(Theme.ink)
                            .contentTransition(.numericText(value: map.heightCm))
                        StepButton(systemImage: "minus", label: "Shorter", value: map.heightCm) {
                            withAnimation(Motion.respond) { update { $0.heightCm -= 1 } }
                        }
                        StepButton(systemImage: "plus", label: "Taller", value: map.heightCm) {
                            withAnimation(Motion.respond) { update { $0.heightCm += 1 } }
                        }
                    }
                    .frame(minHeight: 54)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                    HStack(spacing: 0) {
                        Text("Skin")
                            .font(.ui(16))
                            .foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        tones
                    }
                    .frame(minHeight: 54)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                }
                .transition(.opacity)
            }
        }
    }

    /// A woman and a man of the same numbers differ, so switching moves both bodies the way the
    /// average one moves: lighter and a little fatter as a woman.
    private var sexBinding: Binding<Sex> {
        Binding(
            get: { sex },
            set: { next in
                guard next != sex else { return }
                let kilos: Double = next == .female ? -12 : 12, fat: Double = next == .female ? 8 : -8
                withAnimation(Motion.respond) {
                    update {
                        $0.sex = next.rawValue
                        $0.now = BodyNumbers(kg: $0.now.kg + kilos, fat: $0.now.fat + fat)
                        $0.goal = BodyNumbers(kg: $0.goal.kg + kilos, fat: $0.goal.fat + fat)
                        $0.weightTouched = true
                    }
                }
            }
        )
    }

    private var tones: some View {
        HStack(spacing: 0) {
            ForEach(BodyInk.tones.indices, id: \.self) { index in
                let on = map.tone == index
                Button {
                    withAnimation(Motion.respond) { update { $0.tone = index } }
                } label: {
                    Circle()
                        .fill(Color(hex: BodyInk.tones[index]))
                        .overlay { Circle().strokeBorder(Theme.ink.opacity(0.25), lineWidth: 1) }
                        .frame(width: 26, height: 26)
                        .padding(4)
                        .overlay {
                            if on { Circle().strokeBorder(Theme.ink, lineWidth: 2) }
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Skin tone"))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(Feel.tick, trigger: map.tone)
    }

    /// Now and goal, alive on one stage: what they wear above, how they move below, a drag to turn.
    private var stage: some View {
        let ready = studio.stage.allSatisfy { $0 != nil }
        return ZStack {
            if let gpu = studio.gpu {
                BodyStageView(
                    gpu: gpu,
                    bodies: studio.stage,
                    ink: ink,
                    outfit: outfit,
                    move: reduceMotion && move == .auto ? .stand : move,
                    running: stageOnScreen && scenePhase == .active,
                    still: reduceMotion,
                    onTurn: {
                        guard !map.turned else { return }
                        withAnimation(.easeOut(duration: 0.4)) { map.turned = true }
                    }
                )
                .opacity(ready ? 1 : 0)
                .animation(.easeOut(duration: 0.35), value: ready)
            } else if studio.phase == .missing {
                HStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { index in
                        BodyFigureShape(build: BodyFigure.build(bmi: bmi(index == 0 ? map.now : map.goal)), female: female)
                            .fill(Theme.ink.opacity(0.85))
                            .aspectRatio(BodyFigure.grid.width / BodyFigure.grid.height, contentMode: .fit)
                            .padding(.vertical, 56)
                            .frame(maxWidth: .infinity)
                    }
                }
                #if DEBUG
                .overlay(alignment: .center) {
                    Text(verbatim: BodyGPU.failure ?? "")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.over)
                        .padding(8)
                }
                #endif
            } else {
                ProgressView()
                    .tint(Theme.ink)
            }
            VStack(spacing: 0) {
                StageChoice(options: BodyOutfit.allCases, selection: outfitBinding) { $0.title }
                if !map.turned, studio.gpu != nil {
                    Label("Drag to turn", systemImage: "arrow.left.and.right")
                        .font(.ui(12))
                        .foregroundStyle(Theme.tertiary)
                        .padding(.top, 8)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                StageChoice(options: BodyMove.allCases, selection: moveBinding) { $0.title }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1 / 1.08, contentMode: .fit)
        .background(glass ? Color(hex: 0x131417) : Theme.inset)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY > 60 } action: { stageOnScreen = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Your body now and your goal, moving. Drag to turn them."))
    }

    private var outfitBinding: Binding<BodyOutfit> {
        Binding(get: { outfit }, set: { value in update { $0.outfit = value.rawValue } })
    }

    private var moveBinding: Binding<BodyMove> {
        Binding(get: { move }, set: { value in update { $0.move = value.rawValue } })
    }

    /// Under each body its weight, then one bar: lean in grey, fat in the amber of the dots, as
    /// long as the body is heavy. The two bars side by side are the change.
    private var stageLabels: some View {
        // A fast's day keeps the plan's own numbers, to the gram: they are only looked at here.
        let now = preview?.now ?? map.now, goal = preview?.then ?? map.goal
        let heaviest = max(now.kg, goal.kg)
        return HStack(alignment: .top, spacing: 0) {
            stageLabel(when: preview == nil ? Text("Now") : Text("Today"), body: now, delta: nil, heaviest: heaviest)
            stageLabel(when: preview.map { Text(verbatim: $0.day) } ?? Text("Goal"), body: goal, delta: goal.kg - now.kg, heaviest: heaviest)
        }
    }

    private func stageLabel(when: Text, body: BodyNumbers, delta: Double?, heaviest: Double) -> some View {
        let gainsFat = (preview?.then ?? map.goal).fatKg > (preview?.now ?? map.now).fatKg
        return VStack(spacing: 0) {
            when
                .font(.ui(14))
                .foregroundStyle(Theme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(body.kg.formatted(.number.precision(.fractionLength(1))))
                    .bigNumber(32)
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: body.kg))
                Text(verbatim: "kg")
                    .font(.ui(16))
                    .foregroundStyle(Theme.secondary)
            }
            CompositionBar(lean: body.leanKg, fat: body.fatKg, full: heaviest)
                .frame(width: 128, height: 8)
                .padding(.top, 6)
                .padding(.bottom, 7)
                .accessibilityHidden(true)
            Text("\(percentText(body.fat)) fat")
                .font(.ui(15))
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
                .contentTransition(.numericText(value: body.fat))
            if let delta {
                Group {
                    if abs(delta) < 0.05 {
                        Text("Same weight")
                    } else {
                        Text(verbatim: signedWeight(delta))
                    }
                }
                .font(.ui(15, .medium))
                .monospacedDigit()
                .foregroundStyle(delta > 0.05 && gainsFat ? Theme.watchText : Theme.onTarget)
                .contentTransition(.numericText(value: delta))
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: You now, your goal

    private func bodyPane(_ which: Which) -> some View {
        let body = numbers(which), level = frame.level(body)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(which == .now ? "You now" : "Your goal")
                    .font(.ui(20, .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 4)
                weightStepper(which)
            }
            if which == .now {
                Text("Which one looks like you?")
                    .font(.ui(15))
                    .foregroundStyle(Theme.secondary)
            }
            picker(which)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) { readout(body, level) }
                VStack(alignment: .leading, spacing: 2) { readout(body, level) }
            }
            if level == .beyond {
                Text("That much lean mass at \(heightText) is more than most people build without drugs. At \(body.kg.weightText), the natural range starts at \(percentText(frame.naturalLeast(kg: body.kg).rounded(.up))) fat.")
                    .font(.ui(14))
                    .foregroundStyle(Theme.watchText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            if which == .now {
                tape
            } else {
                time
            }
        }
        .animation(Motion.settle, value: level == .beyond)
    }

    @ViewBuilder private func readout(_ body: BodyNumbers, _ level: MuscleLevel) -> some View {
        Text("\(percentText(body.fat)) fat")
            .font(.ui(22, .semibold))
            .monospacedDigit()
            .foregroundStyle(Theme.ink)
            .contentTransition(.numericText(value: body.fat))
            .lineLimit(1)
            .fixedSize()
        Text("\(level.title), \(body.leanKg.weightText) lean")
            .font(.ui(15))
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    private func weightStepper(_ which: Which) -> some View {
        let kg = numbers(which).kg
        return HStack(spacing: 6) {
            StepButton(systemImage: "minus", label: "Lighter", value: kg) { step(which, by: -0.5) }
            Text(kg.weightText)
                .font(.number(17))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: kg))
                .frame(minWidth: 68)
            StepButton(systemImage: "plus", label: "Heavier", value: kg) { step(which, by: 0.5) }
        }
    }

    private func step(_ which: Which, by kilos: Double) {
        withAnimation(Motion.respond) {
            update {
                if which == .now {
                    $0.now.kg += kilos
                    $0.weightTouched = true
                } else {
                    $0.goal.kg += kilos
                }
            }
        }
    }

    private func setFat(_ which: Which, _ fat: Double) {
        update {
            if which == .now { $0.now.fat = fat } else { $0.goal.fat = fat }
        }
    }

    /// Five bodies at one weight, standing on the slider that sets the body fat: tap the closest,
    /// slide to fine-tune.
    private func picker(_ which: Which) -> some View {
        let body = numbers(which), choices = frame.choices(around: body)
        let range = sliderRange(body, choices: choices), size = Self.lineupSize
        let nearest = choices.min { abs(Double($0) - body.fat) < abs(Double($1) - body.fat) }
        return VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(proxy.size.width - 28, 1), span = max(range.upperBound - range.lowerBound, 1)
                ForEach(choices, id: \.self) { fat in
                    let option = BodyNumbers(kg: body.kg, fat: Double(fat)), level = frame.level(option)
                    let on = fat == nearest && abs(Double(fat) - body.fat) <= 2
                    Button {
                        withAnimation(Motion.respond) { setFat(which, Double(fat)) }
                    } label: {
                        VStack(spacing: 1) {
                            BodyThumb(picture: picture(option, size), studio: studio, bmi: bmi(option), dim: level == .beyond)
                            Text(verbatim: percentText(Double(fat)))
                                .font(.ui(15, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.ink)
                            Text(verbatim: level.short)
                                .font(.ui(12))
                                .foregroundStyle(level == .beyond ? Theme.tertiary : Theme.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(width: size.width + 8)
                        }
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                        .selectedFill(on, in: RoundedRectangle(cornerRadius: 16, style: .continuous), off: .clear)
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(Text("\(percentText(Double(fat))) body fat, \(level.title)"))
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .position(x: 14 + width * CGFloat((Double(fat) - range.lowerBound) / span), y: proxy.size.height / 2)
                }
            }
            .frame(height: size.height + 52)
            FatSlider(
                value: Binding(get: { body.fat }, set: { setFat(which, $0) }),
                range: range,
                natural: frame.naturalLeast(kg: body.kg),
                label: which == .now ? Text("Your body fat") : Text("Goal body fat")
            )
        }
    }

    /// The slider's ends: the five bodies with a little room either side, and always the body itself.
    private func sliderRange(_ body: BodyNumbers, choices: [Int]) -> ClosedRange<Double> {
        let fats = frame.fatRange(kg: body.kg)
        let first = Double(choices.first ?? fats.lowerBound), last = Double(choices.last ?? fats.upperBound)
        let low = min(max(Double(fats.lowerBound), first - 2), body.fat)
        let high = max(min(Double(fats.upperBound), last + 2), body.fat)
        return low...max(high, low + 1)
    }

    private func lineupPictures(_ body: BodyNumbers) -> [BodyPicture] {
        frame.choices(around: body).map { picture(BodyNumbers(kg: body.kg, fat: Double($0)), Self.lineupSize) }
    }

    /// Your body fat from a tape measure, for when no body looks quite like you. The fields start
    /// empty: a number you did not type is never offered as yours.
    private var tape: some View {
        let measured = map.waist.flatMap { waist in map.neck.flatMap { neck in frame.tape(waist: waist, neck: neck, hips: map.hips ?? 0) } }
        let typed = map.waist != nil && map.neck != nil && (!female || map.hips != nil)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(Motion.settle) { tapeOpen.toggle() }
            } label: {
                HStack(spacing: 10) {
                    SymbolTile(systemImage: "ruler", color: Theme.ink, glyph: Theme.ink)
                    Text("Not sure? Measure it")
                        .font(.ui(15))
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                        .rotationEffect(.degrees(tapeOpen ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if tapeOpen {
                VStack(alignment: .leading, spacing: 12) {
                    Text(female ? "Relaxed, the tape level: the waist at the navel, the neck just under the larynx, the hips at their widest." : "Relaxed, the tape level: the waist at the navel, the neck just under the Adam's apple.")
                        .font(.ui(14))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        tapeField("Waist", value: \.waist)
                        tapeField("Neck", value: \.neck)
                        if female { tapeField("Hips", value: \.hips) }
                    }
                    if let measured, typed {
                        Button {
                            withAnimation(Motion.respond) { setFat(.now, measured.rounded()) }
                            Feel.play(.click)
                        } label: {
                            Text("Use \(percentText(measured.rounded()))")
                        }
                        .buttonStyle(SoftButtonStyle())
                        .transition(.opacity)
                    } else if typed {
                        Text("The waist must be wider than the neck.")
                            .font(.ui(14))
                            .foregroundStyle(Theme.watchText)
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.top, 2)
    }

    private func tapeField(_ title: LocalizedStringKey, value: WritableKeyPath<BodyMapSettings, Double?>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.ui(13))
                .foregroundStyle(Theme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                TextField(title, value: Binding(get: { map[keyPath: value] }, set: { measure in
                    // Anything a body cannot measure is not kept.
                    map[keyPath: value] = measure.flatMap { $0 > 10 && $0 < 250 ? $0 : nil }
                }), format: .number.precision(.fractionLength(0...1)), prompt: Text(verbatim: "0"))
                .keyboardType(.decimalPad)
                .font(.number(22))
                .foregroundStyle(Theme.ink)
                Text(verbatim: "cm")
                    .font(.ui(14))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.insetRadius, style: .continuous))
    }

    /// How long from now to the goal, naturally: the time big, what changes and how fast, then
    /// what it takes each day.
    private var time: some View {
        let plan = frame.plan(from: map.now, to: map.goal)
        let when = Calendar.current.date(byAdding: .day, value: Int(plan.months * 30.44), to: .now) ?? .now
        let moving = plan.months >= 0.25
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if !moving {
                        Text("You are there")
                    } else if plan.months < 2 {
                        let weeks = max(1, Int((plan.months * 4.35).rounded()))
                        Text("About \(weeks) weeks")
                    } else if plan.months > 30 {
                        Text("Years, not months")
                    } else {
                        let months = Int(plan.months.rounded())
                        Text("About \(months) months")
                    }
                }
                .bigNumber(28)
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
                if moving, plan.months <= 30 {
                    Text("Around \(when.formatted(.dateTime.month(.wide).year()))")
                        .font(.ui(15))
                        .foregroundStyle(Theme.secondary)
                }
            }
            if moving {
                VStack(spacing: 8) {
                    if abs(plan.fatChange) >= 0.1 {
                        changeRow(Color(hex: BodyInk.fatHex), Text("\(signedWeight(plan.fatChange)) of fat"), pace: Text("\(plan.fatPerWeek.weeklyWeightText) a week"))
                    }
                    if plan.leanChange >= 0.3 {
                        changeRow(Theme.ink.opacity(0.4), Text("\(signedWeight(plan.leanChange)) of lean mass"), pace: Text("\(plan.leanPerMonth.weeklyWeightText) a month"))
                    } else if plan.leanChange < -1 {
                        changeRow(Theme.ink.opacity(0.4), Text("\(signedWeight(plan.leanChange)) of lean mass"), pace: nil)
                    }
                }
                if plan.leanChange < -1 {
                    Text("This goal has less lean mass than you: muscle you would lose. Lifting and protein hold on to it.")
                        .font(.ui(14))
                        .foregroundStyle(Theme.watchText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1)
                VStack(alignment: .leading, spacing: 10) {
                    need(MacroTile(macro: .protein), Text("\(proteinText(plan.proteinGrams)) of protein a day"))
                    if plan.kcalPerDay < 0 {
                        need(SymbolTile(systemImage: "flame.fill", color: Theme.energy, glyph: Theme.energyDeep), Text("\((-plan.kcalPerDay).kcalText) kcal a day under what you burn"))
                    } else if plan.kcalPerDay > 0 {
                        need(SymbolTile(systemImage: "flame.fill", color: Theme.energy, glyph: Theme.energyDeep), Text("\(plan.kcalPerDay.kcalText) kcal a day over what you burn"))
                    }
                    need(SymbolTile(systemImage: "dumbbell.fill", color: Theme.ink, glyph: Theme.ink), Text("Lifting 2 to 4 times a week"))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func proteinText(_ grams: Double) -> String {
        Measurement(value: grams, unit: UnitMass.grams).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))
        )
    }

    /// What changes and how fast, in one line: a dot in its color, the kilos, the pace. The dot
    /// stays small and close: in French the line is full, and a wider dot breaks it in two.
    private func changeRow(_ color: Color, _ what: Text, pace: Text?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            what
                .font(.ui(15, .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            if let pace {
                pace
                    .font(.ui(14))
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// One thing the change takes: its tile and one line.
    private func need(_ tile: some View, _ text: Text) -> some View {
        HStack(spacing: 10) {
            tile
            text
                .font(.ui(15))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Every body

    /// The chart's grid, in points, so its marks land on the bodies without measuring them. The
    /// names stay put on the left and the bodies scroll beside them, like a frozen column.
    private enum Grid {
        static let name: CGFloat = 96
        static let cell: CGFloat = 64
        static let gap: CGFloat = 2
        static let head: CGFloat = 22
        // Five rows and their heads stand in one screen of an iPhone 16.
        static let row: CGFloat = 117
        static let thumb = CGSize(width: 43, height: 94)

        static func x(_ column: Int) -> CGFloat { CGFloat(column) * (cell + gap) + cell / 2 }
        static func y(_ row: Int) -> CGFloat { head + gap + CGFloat(row) * (Self.row + gap) + 4 + thumb.height / 2 }
    }

    /// The rows' muscle, as the fat-free mass index for the height, and the columns' body fat.
    private var rows: [Double] { female ? [14, 15.5, 17, 18.5, 20] : [17, 19, 21, 23, 25] }
    private var columns: [Double] { female ? [16, 20, 24, 28, 32, 36, 40, 45] : [8, 12, 16, 20, 25, 30, 35, 40] }

    private struct ChartColumn: Hashable {
        let index: Int
    }

    /// The column halfway between you and your goal.
    private var focusColumn: Int {
        let middle = (map.now.fat + map.goal.fat) / 2
        return columns.indices.min { abs(columns[$0] - middle) < abs(columns[$1] - middle) } ?? 0
    }

    private func cellBody(row: Int, column: Int) -> BodyNumbers {
        let lean = frame.leanKg(index: rows[row]), fat = columns[column]
        return BodyNumbers(kg: lean / (1 - fat / 100), fat: fat)
    }

    /// The chart's bodies, those of the columns it opens on first: they are the ones on screen,
    /// and the rest are drawn while you look at them.
    private var chartPictures: [BodyPicture] {
        let focus = focusColumn
        let nearest = columns.indices.sorted { abs($0 - focus) < abs($1 - focus) }
        return nearest.flatMap { column in
            rows.indices.map { row in picture(cellBody(row: row, column: column), Grid.thumb) }
        }
    }

    private func chartPane(_ reader: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: "Every body at \(heightText)")
            // The chart's three marks, drawn as they are on it, each with its name.
            HStack(spacing: 14) {
                mark(Text(map.now.kg.weightText)) {
                    Line()
                        .stroke(Theme.ink.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 4]))
                        .frame(width: 18, height: 2)
                }
                mark(Text("You")) {
                    Circle()
                        .fill(Theme.ink)
                        .frame(width: 11, height: 11)
                }
                mark(Text("Goal")) {
                    Circle()
                        .strokeBorder(Theme.onTarget, lineWidth: 2.5)
                        .frame(width: 13, height: 13)
                }
            }
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 0) {
                rowNames
                ScrollViewReader { across in
                    ScrollView(.horizontal) {
                        chart(reader)
                    }
                    .scrollIndicators(.hidden)
                    .contentMargins(.trailing, Theme.margin, for: .scrollContent)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    // The bodies fade as they pass under the names.
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08)], startPoint: .leading, endPoint: .trailing)
                    }
                    .padding(.trailing, -Theme.margin)
                    // It opens on you and your goal, wherever they stand across.
                    .onAppear {
                        // A turn of the run loop first, so the row is laid out before it scrolls.
                        let column = ChartColumn(index: focusColumn)
                        DispatchQueue.main.async { across.scrollTo(column, anchor: .center) }
                    }
                    .onChange(of: map.sex) { _, _ in across.scrollTo(ChartColumn(index: focusColumn), anchor: .center) }
                }
            }
            Text("Tap a body to make it your goal.")
                .font(.ui(14))
                .foregroundStyle(Theme.secondary)
        }
    }

    private func mark(_ name: Text, @ViewBuilder sign: () -> some View) -> some View {
        HStack(spacing: 6) {
            sign()
            name
                .font(.ui(14))
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
        }
    }

    /// Each row's muscle, by name and lean mass, beside its bodies.
    private var rowNames: some View {
        VStack(alignment: .leading, spacing: Grid.gap) {
            Color.clear
                .frame(width: Grid.name, height: Grid.head)
            ForEach(rows.indices, id: \.self) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: frame.level(index: rows[row]).title)
                        .font(.ui(14, .medium))
                        .foregroundStyle(Theme.ink)
                    Text("\(frame.leanKg(index: rows[row]).weightText) lean")
                        .font(.ui(13))
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.trailing, 8)
                .frame(width: Grid.name, height: Grid.row, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(width: Grid.name)
    }

    private func chart(_ reader: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: Grid.gap) {
            HStack(spacing: Grid.gap) {
                ForEach(columns.indices, id: \.self) { column in
                    Text(verbatim: percentText(columns[column]))
                        .font(.ui(13))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                        .frame(width: Grid.cell, height: Grid.head)
                        .id(ChartColumn(index: column))
                }
            }
            .accessibilityHidden(true)
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: Grid.gap) {
                    ForEach(columns.indices, id: \.self) { column in
                        chartCell(row: row, column: column, reader: reader)
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            chartMarks
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func chartCell(row: Int, column: Int, reader: ScrollViewProxy) -> some View {
        let body = cellBody(row: row, column: column)
        return Button {
            withAnimation(Motion.respond) {
                update { $0.goal = BodyNumbers(kg: (body.kg * 2).rounded() / 2, fat: body.fat) }
            }
            chosen += 1
            withAnimation(reduceMotion ? nil : Motion.settle) { reader.scrollTo(Anchor.stage, anchor: .top) }
        } label: {
            VStack(spacing: 2) {
                BodyThumb(picture: picture(body, Grid.thumb), studio: studio, bmi: bmi(body))
                Text(verbatim: "\(Int(body.kg.rounded())) kg")
                    .font(.ui(13, .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
            }
            .padding(.top, 4)
            .frame(width: Grid.cell, height: Grid.row, alignment: .top)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text("Make \(body.kg.weightText) at \(percentText(body.fat)) fat your goal"))
    }

    /// Over the grid: the dashed line of your weight, you as a dot, your goal as a ring, and the
    /// way between them in green.
    private var chartMarks: some View {
        let rows = self.rows, columns = self.columns, frame = self.frame
        let now = map.now, goal = map.goal
        let width = Grid.x(columns.count - 1) + Grid.cell / 2, height = Grid.y(rows.count - 1) + Grid.row
        // A body fat to a place across: between the columns, or on past the first and the last.
        func x(_ fat: Double) -> CGFloat {
            var low = 0
            while low < columns.count - 2, fat > columns[low + 1] { low += 1 }
            let t = (fat - columns[low]) / (columns[low + 1] - columns[low])
            return Grid.x(low) + CGFloat(t) * (Grid.x(low + 1) - Grid.x(low))
        }
        // A body to its place: down by its muscle between the rows, across by its fat.
        func spot(_ body: BodyNumbers) -> CGPoint {
            let index = frame.index(leanKg: body.leanKg)
            var row = 0.0
            if index >= rows[rows.count - 1] {
                row = Double(rows.count - 1)
            } else if index > rows[0] {
                var r = 0
                while r < rows.count - 2, index > rows[r + 1] { r += 1 }
                row = Double(r) + (index - rows[r]) / (rows[r + 1] - rows[r])
            }
            let r0 = Int(row), r1 = min(r0 + 1, rows.count - 1), t = CGFloat(row - Double(r0))
            return CGPoint(x: x(body.fat), y: Grid.y(r0) * (1 - t) + Grid.y(r1) * t)
        }
        return Canvas { context, _ in
            let me = spot(now), aim = spot(goal)
            let line = rows.indices.map { row in CGPoint(x: x(100 * (1 - frame.leanKg(index: rows[row]) / now.kg)), y: Grid.y(row)) }
            let left = Grid.x(0) - 28, right = Grid.x(columns.count - 1) + 28
            var clipped = context
            clipped.clip(to: Path(CGRect(x: left, y: 0, width: right - left, height: height)))
            var dashed = Path()
            dashed.addLines(line)
            clipped.stroke(dashed, with: .color(Theme.ink.opacity(0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 5]))
            var way = Path()
            way.move(to: me)
            way.addLine(to: aim)
            clipped.stroke(way, with: .color(Theme.onTarget.opacity(0.9)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            let ring = Path(ellipseIn: CGRect(x: aim.x - 10, y: aim.y - 10, width: 20, height: 20))
            context.fill(ring, with: .color(Theme.page.opacity(0.6)))
            context.stroke(ring, with: .color(Theme.onTarget), lineWidth: 3)
            context.fill(Path(ellipseIn: CGRect(x: me.x - 11, y: me.y - 11, width: 22, height: 22)), with: .color(Theme.page.opacity(0.8)))
            context.fill(Path(ellipseIn: CGRect(x: me.x - 8, y: me.y - 8, width: 16, height: 16)), with: .color(Theme.ink))
        }
        .frame(width: width, height: height)
    }

    // MARK: How it is worked out

    /// The sources and the limits, folded away: there for whoever wants them, never in the way.
    private var method: some View {
        // Percentages go in as values, so each language writes its own: 0.7%, 0,7 %.
        let share = { (percent: Double) in (percent / 100).formatted(.percent.precision(.fractionLength(0...1))) }
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(Motion.settle) { methodOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("How this is worked out")
                        .font(.ui(14, .medium))
                        .foregroundStyle(Theme.secondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                        .rotationEffect(.degrees(methodOpen ? 180 : 0))
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if methodOpen {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Lean mass is everything that isn't fat: muscle, bone, organs and water. The muscle levels use the fat-free mass index adjusted for height (Kouri, 1995): about 25 is as much as most men build without drugs, about 21 for women. The tape is the US Navy's method (Hodgdon and Beckett, 1984), right to within about 3 or 4 points.")
                    Text("The time assumes you lose about \(share(0.7)) of your weight a week, between \(share(0.5)) and \(share(1)), which keeps muscle (Helms, 2014), and gain lean mass at typical natural rates, slower the more you have: about 1 kg a month for a man new to lifting, half that for a woman. Doing both at once works best when you are new to lifting or carry some fat.")
                    Text("Protein is about 2.2 g for each kilo of lean mass (Helms, 2014; Morton, 2018). The kcal count a kilo of fat as 7,700 kcal, the way Today does.")
                    Text("The body is MakeHuman's (CC0), with its own skeleton and skin weights, shaped from these numbers by its muscle and weight targets. It shows a build, not you: real bodies carry fat in their own places.")
                }
                .font(.ui(13))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
    }
}

/// A body as one bar: lean in grey, fat in the amber its dots are printed in, as long as the body
/// is heavy against `full`.
private struct CompositionBar: View {
    let lean: Double
    let fat: Double
    let full: Double

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 2, unit = width / CGFloat(max(full, 1))
            HStack(spacing: 2) {
                Capsule()
                    .fill(Theme.ink.opacity(0.32))
                    .frame(width: max(CGFloat(lean) * unit, 2))
                Capsule()
                    .fill(Color(hex: BodyInk.fatHex))
                    .frame(width: max(CGFloat(fat) * unit, 2))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.count, value: lean)
            .animation(Motion.count, value: fat)
        }
    }
}

/// A straight line across its frame, for the chart's dashed mark.
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// A small choice floating on the stage: a capsule of words, the chosen one lit.
private struct StageChoice<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    withAnimation(Motion.respond) { selection = option }
                } label: {
                    Text(verbatim: title(option))
                        .font(.ui(13, .medium))
                        .foregroundStyle(on ? Theme.selectedInk : Theme.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .selectedFill(on, in: Capsule(), off: .clear)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.fill, in: Capsule())
        .sensoryFeedback(Feel.tick, trigger: selection)
    }
}
