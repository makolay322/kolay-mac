// MIT License
// Copyright (c) 2021-2026 LinearMouse

import SwiftUI

struct DetailView<T: View>: View {
    var schemeSpecific = true
    var content: () -> T

    @ObservedObject var schemeState = SchemeState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if schemeSpecific, !schemeState.isSchemeValid {
                Text(AppController.shared.pauseReason ?? NSLocalizedString("No device selected.", comment: ""))
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity
                    )
            } else {
                content()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
