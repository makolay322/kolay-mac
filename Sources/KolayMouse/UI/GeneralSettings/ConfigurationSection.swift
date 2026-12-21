// MIT License
// Copyright (c) 2021-2026 LinearMouse

import SwiftUI

struct ConfigurationSection: View {
    @ObservedObject var configurationState = ConfigurationState.shared

    var body: some View {
        Section {
            HStack {
                Button(T("Reload Config")) {
                    configurationState.load()
                }
                .disabled(configurationState.loading)

                Button(T("Reveal Config in Finder…")) {
                    configurationState.revealInFinder()
                }
            }
        }
        .modifier(SectionViewModifier())
    }
}
