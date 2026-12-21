// MIT License
// Copyright (c) 2021-2026 LinearMouse

import KolayKit
import SwiftUI

struct GeneralSettings: View {
    @Default(.menuBarVisibilityMode) var menuBarVisibilityMode
    @Default(.menuBarBatteryDisplayMode) var menuBarBatteryDisplayMode
    @Default(.showInDock) var showInDock
    @Default(.showPointerLocation) var showPointerLocation
    @Default(.pointerLocationTriggerModifier) var pointerLocationTriggerModifier
    @Default(.bypassEventsFromOtherApplications) var bypassEventsFromOtherApplications

    @ViewState private var startAtLogin = LoginItem.isEnabled

    var body: some View {
        DetailView(schemeSpecific: false) {
            Form {
                Section {
                    Picker(selection: $menuBarVisibilityMode.animation()) {
                        Text(T("Always")).tag(MenuBarVisibilityMode.always)
                        Text(T("When needed")).tag(MenuBarVisibilityMode.whenAttentionNeeded)
                        Text(T("Never")).tag(MenuBarVisibilityMode.never)
                    } label: {
                        Text(T("Show in menu bar"))
                    }
                    .modifier(PickerViewModifier())

                    if menuBarVisibilityMode != .never {
                        Picker(T("Show current battery"), selection: $menuBarBatteryDisplayMode.animation()) {
                            Text(T("Off")).tag(MenuBarBatteryDisplayMode.off)
                            batteryThresholdText(5).tag(MenuBarBatteryDisplayMode.below5)
                            batteryThresholdText(10).tag(MenuBarBatteryDisplayMode.below10)
                            batteryThresholdText(15).tag(MenuBarBatteryDisplayMode.below15)
                            batteryThresholdText(20).tag(MenuBarBatteryDisplayMode.below20)
                            Text(T("Always show")).tag(MenuBarBatteryDisplayMode.always)
                        }
                        .padding(.leading, 20)
                        .modifier(PickerViewModifier())
                    }

                    Toggle(isOn: $showInDock) {
                        Text(T("Show in Dock"))
                    }
                }
                .modifier(SectionViewModifier())

                Section {
                    Toggle(isOn: $startAtLogin) {
                        Text(T("Start at login"))
                    }
                    .onChange(of: startAtLogin) { _, enabled in
                        guard enabled != LoginItem.isEnabled else { return }
                        LoginItem.set(enabled)
                        startAtLogin = LoginItem.isEnabled
                    }
                }
                .modifier(SectionViewModifier())

                Section {
                    Toggle(isOn: $showPointerLocation.animation()) {
                        withDescription {
                            Text(T("Show pointer location"))
                            Text(T("Press \(pointerLocationTriggerModifier.label) twice to reveal the pointer."))
                        }
                    }

                    if showPointerLocation {
                        Picker(T("Trigger"), selection: $pointerLocationTriggerModifier.animation()) {
                            ForEach(PointerLocationTriggerModifier.allCases) { modifier in
                                Text(modifier.label).tag(modifier)
                            }
                        }
                        .padding(.leading, 20)
                        .modifier(PickerViewModifier())
                    }
                }
                .modifier(SectionViewModifier())

                Section {
                    Toggle(isOn: $bypassEventsFromOtherApplications) {
                        withDescription {
                            Text(T("Bypass events from other applications"))
                            Text(
                                T("If enabled, \(LinearMouse.appName) will not modify events sent by other applications, such as Logi Options+.")
                            )
                        }
                    }
                }
                .modifier(SectionViewModifier())

                ConfigurationSection()

                LoggingSection()

                Section {
                    Text(L(
                        "Based on LinearMouse (MIT License). Updates are in the gear menu of the menu bar panel.",
                        "LinearMouse (MIT Lisansı) temel alınmıştır. Güncellemeler menü çubuğu panelindeki dişli menüsündedir."
                    ))
                    .settingsDescriptionStyle()
                }
                .modifier(SectionViewModifier())
            }
            .modifier(FormViewModifier())
        }
    }

    private func batteryThresholdText(_ threshold: Int) -> Text {
        Text(T("\(formattedPercent(threshold)) or below"))
    }
}
