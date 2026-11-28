//
//  OutdoorWorkoutTrends.swift
//  NinjaPace
//
//  Created by Kevin Montemayor on 11/27/26.
//

import Foundation

struct OutdoorWorkoutTrends: Equatable {
    var totalGainMeters: Double?
    var averageGainMeters: Double?
    var highestElevationMeters: Double?
    var maximumGainMeters: Double?
    var gainMetersPerMile: Double?
    var outdoorMiles = 0.0
    var indoorMiles = 0.0
    var outdoorCount = 0
    var indoorCount = 0

    init(workouts: [WorkoutRecord] = []) {
        let outdoor = workouts.filter { $0.workoutLocation == .outdoor }
        let indoor = workouts.filter { $0.workoutLocation == .indoor }
        outdoorCount = outdoor.count
        indoorCount = indoor.count
        func miles(_ runs: [WorkoutRecord]) -> Double {
            runs.reduce(0) { $0 + ($1.completedMiles.isFinite ? max(0, $1.completedMiles) : 0) }
        }
        outdoorMiles = miles(outdoor)
        indoorMiles = miles(indoor)
        let gains = outdoor.compactMap(\.resolvedElevationGainMeters)
        if !gains.isEmpty {
            totalGainMeters = gains.reduce(0, +)
            averageGainMeters = gains.reduce(0, +) / Double(gains.count)
            maximumGainMeters = gains.max()
        }
        highestElevationMeters = outdoor.compactMap { $0.maximumElevationMeters }
            .filter(\.isFinite).max()
        // Numerator and denominator must describe the same known-gain runs.
        let ratioEligible = outdoor.filter {
            $0.resolvedElevationGainMeters != nil && $0.completedMiles.isFinite && $0.completedMiles > 0
        }
        let ratioMiles = miles(ratioEligible)
        if ratioMiles > 0 {
            gainMetersPerMile = ratioEligible.compactMap(\.resolvedElevationGainMeters).reduce(0, +) / ratioMiles
        }
    }
}
