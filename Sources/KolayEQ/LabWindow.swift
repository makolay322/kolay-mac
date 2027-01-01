import AppKit
import KolayKit
import SwiftUI

// The test window: two editable curves, level matched A/B and a blind comparison.
// It only overrides the chain while it is open; the panel's settings are never changed.

private struct Band: Identifiable {
    let id = UUID()
    var on = true
    var filter: Filter
}

private struct Side {
    var bands: [Band] = []
    var preamp = 0.0

    var active: [Filter] { bands.filter(\.on).map(\.filter) }

    init(_ profile: Profile = Profile(), bass: Double = 0) {
        preamp = profile.preamp
        bands = profile.filters.map { Band(filter: $0) }
        if bass != 0 { bands.append(Band(filter: Filter(kind: .lowShelf, fc: 100, gain: bass, q: 1))) }
    }

    func chain(_ sampleRate: Double) -> Chain {
        Chain(profile: Profile(preamp: preamp, filters: active), bass: 0, sampleRate: sampleRate)
    }
}

private enum Slot: Int, CaseIterable {
    case a, b, flat

    var title: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .flat: return L("Flat", "Düz")
        }
    }
}

private let maxBands = 20
private let frequencies = 20.0...20_000.0
private let gains = -18.0...18.0
private let widths = 0.1...10.0

private func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
    min(max(value, range.lowerBound), range.upperBound)
}

/// Average level of a chain for pink noise (equal energy per octave).
private func loudness(_ chain: Chain, _ sampleRate: Double) -> Double {
    let points = 200
    var power = 0.0
    for i in 0..<points {
        let f = 30 * pow(15_000.0 / 30, Double(i) / Double(points - 1))
        let db = chain.biquads.reduce(chain.preampDB) { $0 + $1.magnitudeDB(f, sampleRate: sampleRate) }
        power += pow(10, db / 10)
    }
    return 10 * log10(power / Double(points))
}

private final class Lab: ObservableObject {
    private let model: Model
    @Published var a: Side { didSet { apply() } }
    @Published var b: Side { didSet { apply() } }
    @Published var slot = Slot.a { didSet { apply() } }
    @Published var matched = true { didSet { apply() } }
    @Published var name = ""
    @Published var message = ""

    // Blind test: X and Y hide which of A and B is playing.
    @Published var blind = false
    @Published var playingY = false
    @Published var votesA = 0
    @Published var votesB = 0
    private var swapped = false

    init(_ model: Model) {
        self.model = model
        let side = Side(model.profile, bass: model.bass)
        a = side
        b = side
    }

    func attach() {
        model.trial = { [weak self] rate in self?.chain(rate) ?? Chain(profile: Profile(), bass: 0, sampleRate: rate) }
        model.applyFilters()
    }

    func detach() {
        model.trial = nil
        model.applyFilters()
    }

    private func apply() {
        if model.trial != nil { model.applyFilters() }
    }

    /// Matching only ever turns the louder ones down, so it cannot cause clipping.
    private func chain(_ sampleRate: Double) -> Chain {
        let all = [a.chain(sampleRate), b.chain(sampleRate), Side().chain(sampleRate)]
        var chosen = all[slot.rawValue]
        if matched || blind {
            let levels = all.map { loudness($0, sampleRate) }
            chosen.preampDB += (levels.min() ?? 0) - levels[slot.rawValue]
        }
        return chosen
    }

    // MARK: editing

    /// The side the editor works on; nil while listening to flat.
    var editing: ReferenceWritableKeyPath<Lab, Side>? {
        switch slot {
        case .a: return \Lab.a
        case .b: return \Lab.b
        case .flat: return nil
        }
    }

    var bands: [Band] {
        switch slot {
        case .a: return a.bands
        case .b: return b.bands
        case .flat: return []
        }
    }

    func change(_ id: UUID, _ edit: (inout Band) -> Void) {
        guard let path = editing,
              let i = self[keyPath: path].bands.firstIndex(where: { $0.id == id }) else { return }
        edit(&self[keyPath: path].bands[i])
    }

    func add(fc: Double = 1000, gain: Double = 0) {
        guard let path = editing, self[keyPath: path].bands.count < maxBands else { return }
        let filter = Filter(kind: .peak, fc: clamp(fc, frequencies), gain: clamp(gain, gains), q: 1.41)
        self[keyPath: path].bands.append(Band(filter: filter))
    }

    func remove(_ id: UUID) {
        guard let path = editing else { return }
        self[keyPath: path].bands.removeAll { $0.id == id }
    }

    func load(_ profileName: String) {
        guard let path = editing else { return }
        do {
            let url = profilesDir.appendingPathComponent(profileName + ".txt")
            self[keyPath: path] = Side(try Profile.parse(String(contentsOf: url, encoding: .utf8)))
            message = ""
        } catch {
            message = error.localizedDescription
        }
    }

    func copyFromOther() {
        if slot == .a { a = b } else if slot == .b { b = a }
    }

    /// Writes a new profile file; an existing one is never overwritten.
    func save() {
        guard let path = editing else { return }
        let side = self[keyPath: path]
        let base = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !base.hasPrefix(".") else { return message = L("Enter a name first.", "Önce bir ad yaz.") }
        guard !side.active.isEmpty else { return message = L("There is no enabled band.", "Açık bant yok.") }
        var lines = [String(format: "Preamp: %.1f dB", side.chain(model.running?.sampleRate ?? 48000).preampDB)]
        for (i, band) in side.bands.enumerated() {
            let f = band.filter
            let kind = f.kind == .peak ? "PK" : f.kind == .lowShelf ? "LSC" : "HSC"
            lines.append(String(format: "Filter %d: %@ %@ Fc %.0f Hz Gain %.1f dB Q %.2f",
                                i + 1, band.on ? "ON" : "OFF", kind, f.fc, f.gain, f.q))
        }
        var file = base, number = 2
        while FileManager.default.fileExists(atPath: profilesDir.appendingPathComponent(file + ".txt").path) {
            file = "\(base) \(number)"
            number += 1
        }
        do {
            try (lines.joined(separator: "\n") + "\n")
                .write(to: profilesDir.appendingPathComponent(file + ".txt"), atomically: true, encoding: .utf8)
            model.reloadLists()
            message = L("Saved: \(file)", "Kaydedildi: \(file)")
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: blind test

    func startBlind() {
        votesA = 0
        votesB = 0
        blind = true
        shuffle()
    }

    func play(y: Bool) {
        playingY = y
        slot = (y != swapped) ? .b : .a
    }

    func vote() {
        if slot == .a { votesA += 1 } else { votesB += 1 }
        shuffle()
    }

    private func shuffle() {
        swapped = Bool.random()
        play(y: false)
    }

    func endBlind() {
        blind = false
        slot = .a
        message = L("Blind test: A \(votesA), B \(votesB)", "Kör test: A \(votesA), B \(votesB)")
    }
}

// MARK: views

private struct LabView: View {
    @ObservedObject var model: Model
    @ObservedObject var lab: Lab

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatusRow(model: model)
            if lab.blind {
                BlindView(lab: lab)
            } else {
                SwitchRow(lab: lab)
                Graph(lab: lab)
                    .frame(height: 260)
                if lab.slot == .flat {
                    Hint(L("Flat: no filters. Choose A or B to edit.", "Düz: filtre yok. Düzenlemek için A veya B seç."))
                    Spacer()
                } else {
                    SourceRow(model: model, lab: lab)
                    BandList(lab: lab)
                }
                if !lab.message.isEmpty { Hint(lab.message) }
            }
        }
        .padding(14)
        .frame(minWidth: 820, idealWidth: 860, minHeight: 620, idealHeight: 660, alignment: .top)
    }
}

private struct StatusRow: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack {
            if !model.enabled {
                Label(L("The equalizer is off, you hear no change.", "Ekolayzer kapalı, değişiklik duyulmaz."),
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button(L("Turn on", "Aç")) { model.setEnabled(true) }
            } else if let device = model.running {
                Label(device.name, systemImage: "hifispeaker")
            } else {
                Label(model.errorText ?? L("The chosen output is not connected", "Seçili çıkış bağlı değil"),
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Spacer()
        }
        .font(.callout)
    }
}

private struct SwitchRow: View {
    @ObservedObject var lab: Lab

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Slot.allCases, id: \.rawValue) { slot in
                ChoiceButton(slot.title, caption: "⌘\(slot.rawValue + 1)", selected: lab.slot == slot) { lab.slot = slot }
                    .keyboardShortcut(KeyEquivalent(Character("\(slot.rawValue + 1)")), modifiers: .command)
                    .frame(width: 90)
            }
            Toggle(L("Match loudness", "Ses seviyesini eşitle"), isOn: $lab.matched)
                .padding(.leading, 8)
            Spacer()
            Button(L("Blind test", "Kör test")) { lab.startBlind() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct BlindView: View {
    @ObservedObject var lab: Lab

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text(L("X and Y are A and B in random order. Listen, then pick the one you prefer.",
                   "X ve Y, karışık sırayla A ve B. Dinle, sonra beğendiğini seç."))
            HStack(spacing: 12) {
                ChoiceButton("X", caption: "⌘1", selected: !lab.playingY) { lab.play(y: false) }
                    .keyboardShortcut("1", modifiers: .command)
                ChoiceButton("Y", caption: "⌘2", selected: lab.playingY) { lab.play(y: true) }
                    .keyboardShortcut("2", modifiers: .command)
            }
            .font(.largeTitle)
            .frame(width: 320, height: 90)
            Button(lab.playingY ? L("I prefer Y", "Y daha iyi") : L("I prefer X", "X daha iyi")) { lab.vote() }
                .keyboardShortcut(.return, modifiers: .command)
                .controlSize(.large)
            Text(L("Rounds: \(lab.votesA + lab.votesB)", "Tur: \(lab.votesA + lab.votesB)"))
                .foregroundStyle(.secondary)
            Button(L("Finish and show result", "Bitir ve sonucu göster")) { lab.endBlind() }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Both curves; the dots of the side being listened to can be dragged.
private struct Graph: View {
    @ObservedObject var lab: Lab

    private func x(_ f: Double, _ size: CGSize) -> CGFloat {
        CGFloat(log10(f / frequencies.lowerBound) / log10(frequencies.upperBound / frequencies.lowerBound)) * size.width
    }

    private func y(_ db: Double, _ size: CGSize) -> CGFloat {
        CGFloat((gains.upperBound - db) / (gains.upperBound - gains.lowerBound)) * size.height
    }

    private func frequency(_ x: CGFloat, _ size: CGSize) -> Double {
        let share = Double(x / max(size.width, 1))
        return clamp(frequencies.lowerBound * pow(frequencies.upperBound / frequencies.lowerBound, share), frequencies)
    }

    private func gain(_ y: CGFloat, _ size: CGSize) -> Double {
        let share = Double(y / max(size.height, 1))
        return clamp(gains.upperBound - share * (gains.upperBound - gains.lowerBound), gains)
    }

    private func curve(_ side: Side, _ size: CGSize) -> Path {
        let biquads = side.active.map { Biquad($0, sampleRate: 48000) }
        return Path { path in
            for i in 0...240 {
                let px = size.width * CGFloat(i) / 240
                let f = frequency(px, size)
                let db = biquads.reduce(0.0) { $0 + $1.magnitudeDB(f, sampleRate: 48000) }
                let point = CGPoint(x: px, y: y(db, size))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }

    private func grid(_ size: CGSize) -> some View {
        ZStack {
            Path { path in
                for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
                    path.move(to: CGPoint(x: x(f, size), y: 0))
                    path.addLine(to: CGPoint(x: x(f, size), y: size.height))
                }
                for db in [-12.0, -6, 0, 6, 12] {
                    path.move(to: CGPoint(x: 0, y: y(db, size)))
                    path.addLine(to: CGPoint(x: size.width, y: y(db, size)))
                }
            }
            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            ForEach([100.0, 1000, 10000], id: \.self) { f in
                Text(f < 1000 ? "\(Int(f))" : "\(Int(f / 1000))k")
                    .font(.caption2).foregroundStyle(.secondary)
                    .position(x: x(f, size) + 12, y: size.height - 8)
            }
            ForEach([-12.0, 0, 12], id: \.self) { db in
                Text("\(Int(db)) dB")
                    .font(.caption2).foregroundStyle(.secondary)
                    .position(x: 20, y: y(db, size) - 7)
            }
        }
    }

    private func dot(_ band: Band, _ size: CGSize) -> some View {
        Circle()
            .fill(band.on ? (lab.slot == .a ? Color.accentColor : Color.orange) : Color.gray)
            .frame(width: 13, height: 13)
            .contentShape(Circle().inset(by: -5))
            .position(x: x(band.filter.fc, size), y: y(band.filter.gain, size))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("graph")).onChanged { drag in
                lab.change(band.id) {
                    $0.filter.fc = frequency(drag.location.x, size).rounded()
                    $0.filter.gain = (gain(drag.location.y, size) * 10).rounded() / 10
                }
            })
    }

    var body: some View {
        GeometryReader { area in
            let size = area.size
            ZStack {
                grid(size)
                curve(lab.a, size).stroke(Color.accentColor, lineWidth: lab.slot == .a ? 2.5 : 1)
                curve(lab.b, size).stroke(Color.orange, lineWidth: lab.slot == .b ? 2.5 : 1)
                ForEach(lab.bands) { dot($0, size) }
            }
            .contentShape(Rectangle())
            .coordinateSpace(name: "graph")
            .gesture(SpatialTapGesture(count: 2).onEnded { tap in
                lab.add(fc: frequency(tap.location.x, size).rounded(),
                        gain: (gain(tap.location.y, size) * 10).rounded() / 10)
            })
        }
        .clipped()
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .help(L("Drag a dot to move a band; double click to add one.",
                "Bandı taşımak için noktayı sürükle; eklemek için çift tıkla."))
    }
}

private struct SourceRow: View {
    @ObservedObject var model: Model
    @ObservedObject var lab: Lab

    var body: some View {
        HStack {
            Menu(L("Load profile", "Profil yükle")) {
                ForEach(model.profiles, id: \.self) { name in Button(name) { lab.load(name) } }
            }
            .fixedSize()
            Button(lab.slot == .a ? L("Copy B here", "B'yi buraya kopyala") : L("Copy A here", "A'yı buraya kopyala")) {
                lab.copyFromOther()
            }
            Button(L("Add band", "Bant ekle")) { lab.add() }
            Spacer()
            TextField(L("New profile name", "Yeni profil adı"), text: $lab.name)
                .frame(width: 200)
                .onSubmit { lab.save() }
            Button(L("Save", "Kaydet")) { lab.save() }
        }
    }
}

private struct BandList: View {
    @ObservedObject var lab: Lab

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(lab.bands) { BandRow(lab: lab, band: $0) }
            }
        }
    }
}

private struct BandRow: View {
    let lab: Lab
    let band: Band

    private func binding<T>(_ path: WritableKeyPath<Band, T>) -> Binding<T> {
        Binding(get: { band[keyPath: path] }, set: { value in lab.change(band.id) { $0[keyPath: path] = value } })
    }

    private func limited(_ path: WritableKeyPath<Band, Double>, _ range: ClosedRange<Double>) -> Binding<Double> {
        let value = binding(path)
        return Binding(get: { value.wrappedValue }, set: { value.wrappedValue = clamp($0, range) })
    }

    /// Slider position on a logarithmic scale.
    private func logarithmic(_ path: WritableKeyPath<Band, Double>, _ range: ClosedRange<Double>) -> Binding<Double> {
        let value = limited(path, range)
        return Binding(get: { log10(value.wrappedValue) }, set: { value.wrappedValue = pow(10, $0) })
    }

    private func field(_ value: Binding<Double>, _ unit: String) -> some View {
        HStack(spacing: 2) {
            TextField("", value: value, format: .number.precision(.fractionLength(0...2)).grouping(.never))
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
            Text(unit).font(.caption).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: binding(\.on)).labelsHidden()
            Picker("", selection: binding(\.filter.kind)) {
                Text(L("Peak", "Tepe")).tag(Filter.Kind.peak)
                Text(L("Low shelf", "Alt raf")).tag(Filter.Kind.lowShelf)
                Text(L("High shelf", "Üst raf")).tag(Filter.Kind.highShelf)
            }
            .labelsHidden()
            .frame(width: 95)
            Slider(value: logarithmic(\.filter.fc, frequencies),
                   in: log10(frequencies.lowerBound)...log10(frequencies.upperBound))
            field(limited(\.filter.fc, frequencies), "Hz")
            Slider(value: limited(\.filter.gain, gains), in: gains)
            field(limited(\.filter.gain, gains), "dB")
            Slider(value: logarithmic(\.filter.q, widths), in: log10(widths.lowerBound)...log10(widths.upperBound))
                .frame(maxWidth: 110)
            field(limited(\.filter.q, widths), "Q")
            Button { lab.remove(band.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(L("Delete band", "Bandı sil"))
        }
        .opacity(band.on ? 1 : 0.5)
    }
}

// MARK: window

final class LabWindow: NSObject, NSWindowDelegate {
    private static var current: LabWindow?
    private let window: NSWindow
    private let lab: Lab

    private init(_ model: Model) {
        lab = Lab(model)
        window = NSWindow(contentViewController: NSHostingController(rootView: LabView(model: model, lab: lab)))
        super.init()
        window.title = L("Equalizer test", "Ekolayzer denemesi")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    static func show(_ model: Model) {
        let target = current ?? LabWindow(model)
        if current == nil {
            current = target
            target.lab.attach()
        }
        model.reloadLists()
        NSApp.activate(ignoringOtherApps: true)
        target.window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        lab.detach()
        Self.current = nil
    }

    /// For `--render`; nothing is attached to the audio.
    static func preview(_ model: Model) -> AnyView { AnyView(LabView(model: model, lab: Lab(model))) }
}
