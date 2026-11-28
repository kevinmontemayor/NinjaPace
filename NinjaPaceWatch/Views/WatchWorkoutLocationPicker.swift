//
//  WatchWorkoutLocationPicker.swift
//  NinjaPaceWatch
//
//  Created by Kevin Montemayor on 11/27/26.
//

import SwiftUI

struct WatchWorkoutLocationPicker: View {
    @ObservedObject var manager: WatchWorkoutManager
    let onActivity: () -> Void
    private var theme: WatchTheme { .from(manager.themeKey) }

    var body: some View {
        List(WorkoutLocationMode.allCases) { mode in
            Button {
                manager.selectWorkoutLocation(mode)
                onActivity()
            } label: {
                HStack {
                    Text(mode.title)
                    Spacer()
                    if manager.selectedWorkoutLocation == mode { Image(systemName: "checkmark") }
                }
            }
            .disabled(!manager.canChangeWorkoutLocation)
            .foregroundStyle(theme.primaryTextColor)
            .listRowBackground(theme.surfaceColor)
            .accessibilityIdentifier("workoutLocationChoice." + mode.rawValue)
            .accessibilityValue(manager.selectedWorkoutLocation == mode ? "Selected" : "Not selected")
        }
        .navigationTitle("Run Location")
        .tint(theme.tint)
    }
}
