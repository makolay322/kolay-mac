import KolayKit
import SwiftUI

func panelContent(_ model: Model) -> AnyView { AnyView(EQPanel(model: model)) }
func settingsContent(_ model: Model) -> AnyView { AnyView(EQSettings(model: model)) }

private func decibels(_ value: Double) -> String {
    let zero = abs(value) < 0.05
    return String(format: zero ? "%.1f dB" : "%+.1f dB", locale: Locale(identifier: L("en", "tr")), zero ? 0 : value)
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
    }

    @ViewBuilder private var status: some View {
        if !model.enabled {
            Hint(L("Off, sound is unchanged", "Kapalı, ses değiştirilmiyor"))
        } else if let error = model.errorText {
            Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        } else if let device = model.running {
            Hint(L("Working", "Çalışıyor") + " · " + String(format: "%g kHz", locale: Locale(identifier: L("en", "tr")), device.sampleRate / 1000))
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
                Text(L("Headphone profiles", "Kulaklık profilleri")).font(.headline)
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
                Text(L("Exact values", "Kesin değerler")).font(.headline)
                Card {
                    NumberRow(title: L("Bass", "Bas"), hint: L("−12 to +12 dB, low shelf at 100 Hz", "−12 ile +12 dB, 100 Hz low shelf"),
                              value: model.bass, range: Model.bassRange, set: model.setBass)
                    Divider()
                    NumberRow(title: "Preamp", hint: L("−20 to +20 dB, added to the automatic level", "−20 ile +20 dB, otomatik seviyeye eklenir"),
                              value: model.preamp, range: Model.preampRange, set: model.setPreamp)
                    PreampHint(model: model)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Language", "Dil")).font(.headline)
                Picker("", selection: Binding(get: { model.language }, set: { model.language = $0 })) {
                    Text(L("System", "Sistem")).tag("system")
                    Text("English").tag("en")
                    Text("Türkçe").tag("tr")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        .padding(18)
        .frame(width: 420)
    }
}

/// Reads both "1.5" and "1,5" whatever the region of the Mac.
final class DecibelFormatter: Formatter {
    override func string(for value: Any?) -> String? {
        (value as? Double).map { String(format: "%g", locale: Locale(identifier: L("en", "tr")), $0) }
    }

    override func getObjectValue(_ result: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for text: String,
                                 errorDescription: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        let plain = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "−", with: "-")
        guard let value = Double(plain), value.isFinite else { return false }
        result?.pointee = value as NSNumber
        return true
    }
}

private struct NumberRow: View {
    let title: String
    let hint: String
    let value: Double
    let range: ClosedRange<Double>
    let set: (Double) -> Void

    var body: some View {
        let binding = Binding(get: { value }, set: { set($0) })
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Hint(hint)
            }
            Spacer()
            TextField(title, value: binding, formatter: DecibelFormatter())
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
            Text("dB").foregroundStyle(.secondary)
            Stepper(title, value: binding, in: range, step: 0.5).labelsHidden()
        }
    }
}

// MARK: previews

/// Draws the panel with made-up devices and profiles; no audio device or setting is touched.
func renderPreviews(_ shell: PanelApp, to directory: URL) {
    shell.openSettings = {}
    // Settings live only in this process.
    func defaults(_ values: [String: Any]) {
        UserDefaults.standard.setVolatileDomain(values.merging(["AppleLanguages": ["tr"], "language": "tr"]) { a, _ in a },
                                                forName: UserDefaults.argumentDomain)
    }
    let device = OutputDevice(id: 0, uid: "dac", name: "USB DAC", sampleRate: 48000)
    model.devices = [device, OutputDevice(id: 1, uid: "hdmi", name: "Monitor", sampleRate: 48000)]
    model.profiles = ["Sennheiser HD600", "Simgot SuperMix 4"]
    model.profile = Profile(preamp: -4.2, filters: [Filter(kind: .peak, fc: 3000, gain: 4, q: 1)])
    model.running = device
    defaults(["enabled": true, "device": "k5", "profile": "Sennheiser HD600", "bass": 3.0, "preamp": 0.0])
    Preview.render(shell.panel(), "eq-panel", to: directory)
    Preview.render(shell.panel(), "eq-panel-dark", dark: true, to: directory)
    Preview.render(settingsContent(model), "eq-settings", to: directory)
    model.running = nil
    defaults(["enabled": true, "device": "gone", "profile": "Sennheiser HD600", "bass": 0.0, "preamp": 6.0])
    Preview.render(shell.panel(), "eq-panel-not-connected", to: directory)
}
