//
//  OutdoorWorkoutFixtures.swift
//  NinjaPace
//
//  Created by Kevin Montemayor on 11/27/26.
//

#if DEBUG
import Foundation

enum OutdoorWorkoutFixtures {
    static func record(mode: WorkoutLocationMode?) -> WorkoutRecord {
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(8 * 3600)
        let record = WorkoutRecord(startedAt: start, endedAt: start.addingTimeInterval(1800),
            goalMiles: 3, completedMiles: 3.14, steps: 6240, duration: 1800,
            workoutLocationRawValue: mode?.rawValue)
        if mode == .outdoor {
            var summary = ElevationSummary()
            summary.startMeters = 1324.5
            summary.currentMeters = 1457.4
            summary.minimumMeters = 1324.5
            summary.maximumMeters = 1494
            summary.gainMeters = 196
            summary.lossMeters = 151.2
            summary.profile = [1324.5, 1370, 1390, 1494, 1457.4].enumerated().map {
                ElevationProfilePoint(elapsedSeconds: $0.offset * 450, distanceMiles: Double($0.offset) * 3.14 / 4, elevationMeters: $0.element)
            }
            record.applyElevation(summary)
        }
        return record
    }
}
#endif
