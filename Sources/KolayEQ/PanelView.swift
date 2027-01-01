import KolayKit
import SwiftUI

func panelContent(_ model: Model) -> AnyView { AnyView(EQPanel(model: model)) }
func settingsContent(_ model: Model) -> AnyView { AnyView(EQSettings(model: model)) }

private func decibels(_ value: Double) -> String {
    let zero = abs(value) < 0.05
    return String(format: zero ? "%.1f dB" : "%+.1f dB", locale: Locale(identifier: L("en", "tr")), zero ? 0 : value)
}

private func kilohertz(_ rate: Double) -> String {
    String(format: "%g kHz", locale: Locale(identifier: L("en", "tr")), rate / 1000)
}

private struct EQPanel: View {
    @ObservedObject var model: Model

    var body: some View {
        Card {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Equalizer", "Ekolayzer"))
                    status
                }
                Spacer()
                Toggle(L("Equalizer", "Ekolayzer"), isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
        }
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Label(L("Output to adjust", "Ayarlanacak çıkış"), systemImage: "hifispeaker")
                DevicePicker(model: model)
            }
            if let device = model.devices.first(where: { $0.uid == model.deviceUID }), let format = device.format, !device.formats.isEmpty {
                FormatPicker(model: model, current: format, formats: device.formats)
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(L("Headphone profile", "Kulaklık profili"), systemImage: "headphones")
                ProfilePicker(model: model)
                Hint(L("Corrects the sound of a specific headphone or speaker.", "Belirli bir kulaklık veya hoparlörün sesini düzeltir."))
            }
        }
        Card {
            HalfSlider(title: L("Bass", "Bas"), icon: "waveform.path.ecg", value: model.bass, range: Model.bassRange, set: model.setBass)
            Hint(L("Low notes, around 100 Hz and below.", "Kalın sesler, yaklaşık 100 Hz ve altı."))
            HalfSlider(title: L("Loudness (preamp)", "Ses seviyesi (preamp)"), icon: "speaker.wave.2", value: model.preamp,
                       range: Model.preampRange, set: model.setPreamp)
            PreampHint(model: model)
            if model.bass != 0 || model.preamp != 0 {
                Button(L("Reset both to 0", "İkisini de sıfırla")) {
                    model.setBass(0)
                    model.setPreamp(0)
                }
                .controlSize(.small)
            }
        }
        .disabled(!model.enabled)
        .opacity(model.enabled ? 1 : 0.5)
        Button(L("Try…", "Dene…")) { model.openLab() }
    }

    @ViewBuilder private var status: some View {
        if !model.enabled {
            Hint(L("Off, sound is unchanged", "Kapalı, ses değiştirilmiyor"))
        } else if let error = model.errorText {
            Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        } else if let device = model.running {
            Hint(L("Working", "Çalışıyor") + " · " + kilohertz(device.sampleRate))
        } else {
            Hint(L("Waiting: the chosen output is not connected", "Bekliyor: seçili çıkış bağlı değil"))
        }
    }
}

private struct PreampHint: View {
    @ObservedObject var model: Model

    var body: some View {
        let chain = model.chain()
        if chain.mayClip {
            Label(L("Too loud, may distort. Lower it.", "Fazla yüksek, ses bozulabilir. Biraz kıs."), systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange)
        } else {
            Hint(L("Lowered automatically to avoid distortion; total \(decibels(chain.preampDB)).",
                   "Bozulmayı önlemek için otomatik kısılır; toplam \(decibels(chain.preampDB))."))
        }
    }
}

/// Slider with half decibel steps.
private struct HalfSlider: View {
    let title: String
    let icon: String
    let value: Double
    let range: ClosedRange<Double>
    let set: (Double) -> Void

    var body: some View {
        StepSlider(title, icon: icon, value: Binding(get: { Int((value * 2).rounded()) }, set: { set(Double($0) / 2) }),
                   in: Int(range.lowerBound * 2)...Int(range.upperBound * 2), format: { decibels(Double($0) / 2) })
    }
}

private struct DevicePicker: View {
    @ObservedObject var model: Model

    var body: some View {
        Picker("", selection: Binding(get: { model.deviceUID }, set: { model.chooseDevice($0) })) {
            ForEach(model.devices, id: \.uid) { Text($0.name).tag(Optional($0.uid)) }
            if !model.devices.contains(where: { $0.uid == model.deviceUID }) {
                Text(L("Not connected", "Bağlı değil")).tag(model.deviceUID)
            }
        }
        .labelsHidden()
    }
}

/// Bit depth and sample rate, limited to what the device offers.
private struct FormatPicker: View {
    let model: Model
    let current: OutputFormat
    let formats: [OutputFormat]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L("Output quality", "Çıkış kalitesi"), systemImage: "waveform")
            HStack {
                Picker("", selection: Binding(get: { current.bits }, set: { choose(bits: $0, rate: current.rate) })) {
                    ForEach(Set(formats.map(\.bits)).sorted(), id: \.self) { Text("\($0) bit").tag($0) }
                }
                .labelsHidden()
                Picker("", selection: Binding(get: { current.rate }, set: { choose(bits: current.bits, rate: $0) })) {
                    ForEach(Set(formats.map(\.rate)).sorted(), id: \.self) { Text(kilohertz($0)).tag($0) }
                }
                .labelsHidden()
            }
        }
    }

    /// Keeps the other value if the device has that pair, otherwise takes the closest one it has.
    private func choose(bits: Int, rate: Double) {
        let wanted = OutputFormat(bits: bits, rate: rate)
        if formats.contains(wanted) { return model.chooseFormat(wanted) }
        let next = bits != current.bits
            ? formats.filter { $0.bits == bits }.min { abs($0.rate - rate) < abs($1.rate - rate) }
            : formats.filter { $0.rate == rate }.max { $0.bits < $1.bits }
        if let next { model.chooseFormat(next) }
    }
}

private struct ProfilePicker: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { model.profileName }, set: { model.chooseProfile($0) })) {
                Text(L("None", "Yok")).tag(String?.none)
                Divider()
                ForEach(model.profiles, id: \.self) { Text($0).tag(Optional($0)) }
            }
            .labelsHidden()
            Button(L("Add…", "Ekle…")) { model.importFile() }
                .help(L("Add a profile file", "Profil dosyası ekle"))
        }
    }
}

// MARK: settings

private struct EQSettings: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Headphone profiles", "Kulaklık profilleri")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Card {
                    ProfilePicker(model: model)
                    Hint(L("Accepts parametric EQ text files (.txt) in Equalizer APO format, for example from AutoEq.",
                           "Equalizer APO biçimindeki parametrik EQ metin dosyalarını (.txt) kabul eder; örneğin AutoEq'dan indirilenler."))
                    HStack {
                        Text(L("Rename or delete files in the folder.", "Adlandırma ve silme klasörden yapılır."))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Open profile folder", "Profil klasörünü aç")) { model.openFolder() }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Language", "Dil")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { model.language }, set: { model.language = $0 })) {
                    Text(L("System", "Sistem")).tag("system")
                    Text("English").tag("en")
                    Text("Türkçe").tag("tr")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
    }
}

// MARK: previews

/// Draws the panel with made-up devices and profiles; no audio device or setting is touched.
func renderPreviews(_ model: Model, _ shell: PanelApp, to directory: URL) {
    // Settings live only in this process.
    func defaults(_ values: [String: Any]) {
        UserDefaults.standard.setVolatileDomain(values.merging(["AppleLanguages": ["tr"], "language": "tr"]) { a, _ in a },
                                                forName: UserDefaults.argumentDomain)
    }
    let formats = [44100.0, 48000, 96000].flatMap { rate in [16, 24, 32].map { OutputFormat(bits: $0, rate: rate) } }
    let device = OutputDevice(id: 0, uid: "dac", name: "USB DAC", sampleRate: 48000,
                              format: OutputFormat(bits: 24, rate: 48000), formats: formats)
    model.devices = [device, OutputDevice(id: 1, uid: "hdmi", name: "Monitor", sampleRate: 48000)]
    model.profiles = ["Sennheiser HD600", "Simgot SuperMix 4"]
    model.profile = Profile(preamp: -4.2, filters: [Filter(kind: .peak, fc: 3000, gain: 4, q: 1)])
    model.running = device
    defaults(["enabled": true, "device": "dac", "profile": "Sennheiser HD600", "bass": 3.0, "preamp": 0.0])
    Preview.render(shell.panel(), "eq-panel", to: directory)
    Preview.render(shell.panel(), "eq-panel-dark", dark: true, to: directory)
    Preview.render(shell.panel(PanelApp.settingsTab), "eq-settings", to: directory)
    Preview.render(LabWindow.preview(model), "eq-lab", to: directory)
    model.running = nil
    defaults(["enabled": true, "device": "gone", "profile": "Sennheiser HD600", "bass": 0.0, "preamp": 6.0])
    Preview.render(shell.panel(), "eq-panel-not-connected", to: directory)
}
