// MIT License
// Copyright (c) 2021-2026 LinearMouse

import SwiftUI

struct DisplayPickerSheet: View {
    @Binding var isPresented: Bool
    @ViewState private var selectedDisplay = ""
    @ViewState private var showDeleteAlert = false

    @ObservedObject private var schemeState: SchemeState = .shared

    private var shouldShowDeleteButton: Bool {
        // Only show if a display is selected and there are matching schemes
        let display = selectedDisplay.isEmpty ? nil : selectedDisplay
        return !selectedDisplay.isEmpty && schemeState.hasMatchingSchemes(
            forApp: schemeState.currentApp,
            forDisplay: display
        )
    }

    var body: some View {
        VStack(spacing: 18) {
            Form {
                DisplayPicker(selectedDisplay: $selectedDisplay)
            }
            .modifier(FormViewModifier())
            .frame(minHeight: 96)

            HStack(spacing: 8) {
                if shouldShowDeleteButton {
                    Button(T("Delete…"), action: onDelete)
                        .sheetDestructiveActionStyle()
                }
                Spacer()
                Button(T("Cancel")) {
                    isPresented = false
                }
                .sheetSecondaryActionStyle()
                .asCancelAction()
                Button(T("OK"), action: onOK)
                    .sheetPrimaryActionStyle()
                    .asDefaultAction()
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
        .frame(minWidth: 372)
        .onExitCommand {
            isPresented = false
        }
        .onAppear {
            selectedDisplay = schemeState.currentDisplay ?? ""
        }
        .alert(isPresented: $showDeleteAlert) {
            let displayName = selectedDisplay.isEmpty ? NSLocalizedString("All Displays", comment: "") : selectedDisplay

            return Alert(
                title: Text(T("Delete Configuration?")),
                message: Text(T("This will delete all settings for \"\(displayName)\".")),
                primaryButton: .destructive(Text(T("Delete"))) {
                    confirmDelete()
                },
                secondaryButton: .cancel()
            )
        }
    }

    private func onOK() {
        isPresented = false
        DispatchQueue.main.async {
            schemeState.currentDisplay = selectedDisplay.isEmpty ? nil : selectedDisplay
        }
    }

    private func onDelete() {
        showDeleteAlert = true
    }

    private func confirmDelete() {
        let display = selectedDisplay.isEmpty ? nil : selectedDisplay
        schemeState.deleteMatchingSchemes(forApp: schemeState.currentApp, forDisplay: display)
        isPresented = false
    }
}
