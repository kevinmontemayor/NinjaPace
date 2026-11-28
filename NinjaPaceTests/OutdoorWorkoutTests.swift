//
//  OutdoorWorkoutTests.swift
//  NinjaPaceTests
//
//  Created by Kevin Montemayor on 11/27/26.
//

import Foundation
import SwiftData
import Testing
@testable import NinjaPace

@MainActor
@Suite("Outdoor workout telemetry, persistence, and trends", .serialized)
struct OutdoorWorkoutTests {
    @Test func countdownDoesNotAdvanceElapsedOrMarkWorkoutRunning() async throws {
        let phone = HealthStreamManager(startWatchServices: false)
        await phone.startWorkout()
        #expect(phone.isWorkoutStarting)
        #expect(!phone.isWorkoutRunning)
        phone.applyWatchTelemetry(["sentAt": 1.0, "starting": true, "running": false,
                                   "elapsedSeconds": 0, "workoutLocation": "outdoor", "elevationVersion": 1])
        #expect(phone.isWorkoutStarting)
        #expect(phone.activeWorkoutLocation == .outdoor)
        try await Task.sleep(for: .milliseconds(100))
        #expect(phone.renderedElapsedMilliseconds == 0)
        #expect(phone.elapsedString == "00:00:00.00")
        phone.applyWatchTelemetry(["sentAt": 2.0, "starting": false, "running": true,
                                   "elapsedSeconds": 0, "workoutLocation": "outdoor", "elevationVersion": 1])
        #expect(!phone.isWorkoutStarting)
        #expect(phone.isWorkoutRunning)
        phone.applyWatchTelemetry(["sentAt": 3.0, "starting": false, "running": false, "elapsedSeconds": 0])
        #expect(!phone.isWorkoutRunning)
        #expect(!phone.isWorkoutStarting)
    }

    @Test func cancelledCountdownReturnsPhoneToReadyWithoutHistory() throws {
        let container = try ModelContainer(for: WorkoutRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let phone = HealthStreamManager(startWatchServices: false)
        phone.workoutHistoryStore = WorkoutHistoryStore(modelContext: container.mainContext, achievementUnlockManager: AchievementUnlockManager())
        phone.applyWatchTelemetry(["sentAt": 1.0, "starting": true, "running": false, "elapsedSeconds": 0])
        phone.applyWatchTelemetry(["sentAt": 2.0, "starting": false, "running": false, "finalized": false, "elapsedSeconds": 0])
        #expect(!phone.isWorkoutStarting)
        #expect(!phone.isWorkoutRunning)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<WorkoutRecord>()) == 0)
    }

    @Test func finalSnapshotPersistsOnceWithProfile() throws {
        let container = try ModelContainer(for: WorkoutRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let phone = HealthStreamManager(startWatchServices: false)
        phone.workoutHistoryStore = WorkoutHistoryStore(modelContext: container.mainContext, achievementUnlockManager: AchievementUnlockManager())
        let id = UUID()
        var payload: [String: Any] = [
            "sentAt": 1000.0, "workoutStartedAt": 100.0, "workoutEndedAt": 700.0,
            "workoutID": id.uuidString, "running": false, "finalized": true,
            "elapsedSeconds": 600, "miles": 2.0, "steps": 3000,
            "workoutLocation": "outdoor", "elevationVersion": 1,
            "startElevationMeters": 100.0, "currentElevationMeters": 150.0,
            "minimumElevationMeters": 100.0, "maximumElevationMeters": 200.0,
            "elevationGainMeters": 100.0, "elevationLossMeters": 50.0,
            "elevationProfile": [
                ["elapsedSeconds": 0, "distanceMiles": 0.0, "elevationMeters": 100.0],
                ["elapsedSeconds": 600, "distanceMiles": 2.0, "elevationMeters": 150.0]
            ]
        ]
        phone.applyWatchTelemetry(payload)
        payload["sentAt"] = 1001.0
        phone.applyWatchTelemetry(payload)
        let rows = try container.mainContext.fetch(FetchDescriptor<WorkoutRecord>())
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.id == id)
        #expect(row.workoutLocation == .outdoor)
        #expect(row.elevationGainMeters == 100)
        #expect(row.elevationLossMeters == 50)
        #expect(row.endElevationMeters == 150)
        #expect(row.elevationProfile.count == 2)
        #expect(row.elevationGainFeet == nil)
        #expect(!phone.isWorkoutRunning)
    }

    @Test func newSessionClearsElevationAndActiveModeIsAuthoritative() {
        let phone = HealthStreamManager(startWatchServices: false)
        phone.applyWatchTelemetry(["sentAt": 100.0, "workoutStartedAt": 50.0, "running": true,
            "elevationVersion": 1, "workoutLocation": "outdoor", "currentElevationMeters": 1457.4,
            "elevationGainMeters": 196.0])
        phone.selectWorkoutLocation(.indoor)
        #expect(phone.activeWorkoutLocation == .outdoor)
        #expect(phone.elevationGainMeters == 196)
        phone.applyWatchTelemetry(["sentAt": 101.0, "running": false, "elevationVersion": 1, "workoutLocation": "outdoor"])
        #expect(phone.currentElevationMeters == nil)
        phone.applyWatchTelemetry(["sentAt": 200.0, "workoutStartedAt": 190.0, "running": true,
            "workoutLocation": "indoor", "elevationVersion": 1, "elevationGainMeters": 999.0])
        #expect(phone.activeWorkoutLocation == .indoor)
        #expect(phone.elevationGainMeters == nil)
        phone.applyWatchTelemetry(["sentAt": 199.0, "running": true, "elevationVersion": 1, "workoutLocation": "outdoor"])
        #expect(phone.activeWorkoutLocation == .indoor)
        phone.applyWatchTelemetry(["sentAt": 201.0, "running": false])
    }

    @Test func trendsExcludeUnknownAndMissingElevation() {
        let known = OutdoorWorkoutFixtures.record(mode: .outdoor)
        known.elevationGainMeters = 100
        known.completedMiles = 2
        let missing = OutdoorWorkoutFixtures.record(mode: .outdoor)
        missing.elevationGainMeters = nil
        missing.maximumElevationMeters = nil
        missing.completedMiles = 10
        let indoor = OutdoorWorkoutFixtures.record(mode: .indoor)
        indoor.completedMiles = 3
        indoor.elevationGainMeters = 900
        let legacy = OutdoorWorkoutFixtures.record(mode: nil)
        legacy.completedMiles = 4
        let result = OutdoorWorkoutTrends(workouts: [known, missing, indoor, legacy])
        #expect(result.outdoorCount == 2)
        #expect(result.indoorCount == 1)
        #expect(result.outdoorMiles == 12)
        #expect(result.indoorMiles == 3)
        #expect(result.totalGainMeters == 100)
        #expect(result.averageGainMeters == 100)
        #expect(result.maximumGainMeters == 100)
        #expect(result.gainMetersPerMile == 50)
        #expect(result.highestElevationMeters == 1494)
        #expect(OutdoorWorkoutTrends(workouts: [missing, indoor, legacy]).totalGainMeters == nil)
        let period = WorkoutTrendEngine(workouts: [known, missing, indoor, legacy]).periods(for: .monthly).first!
        #expect(WorkoutTrendMetric.elevationGain.value(for: period) == ElevationFormatting.feet(100))
    }

    @Test func legacyStoreMigratesWithoutInventingLocationOrElevation() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "history.store")
        let id = UUID()
        try autoreleasepool {
            let schema = Schema(PreOutdoorSchema.models)
            let old = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            old.mainContext.insert(PreOutdoorSchema.WorkoutRecord(id: id, startedAt: .now,
                endedAt: .now, goalMiles: 3, completedMiles: 4, steps: 1000,
                elevationGainFeet: 85, duration: 1800))
            try old.mainContext.save()
        }
        let schema = Schema([WorkoutRecord.self])
        let current = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let row = try #require(try current.mainContext.fetch(FetchDescriptor<WorkoutRecord>()).first)
        #expect(row.id == id)
        #expect(row.workoutLocation == nil)
        #expect(row.workoutLocationTitle == "Unknown")
        #expect(row.elevationGainMeters == nil)
        #expect(row.elevationProfile.isEmpty)
        #expect(row.elevationGainFeet == 85)
        #expect(row.wasGoalCompleted)
    }

    @Test func payloadRejectsInvalidProfileAndMissingIsNotZero() {
        let summary = ElevationSummary(telemetry: ["elevationGainMeters": -1.0,
            "currentElevationMeters": Double.nan, "elevationProfile": [
                ["elapsedSeconds": 10, "distanceMiles": 1.0, "elevationMeters": 100.0],
                ["elapsedSeconds": 9, "distanceMiles": 1.0, "elevationMeters": 99.0]
            ]], mode: .outdoor)
        #expect(summary.currentMeters == nil)
        #expect(summary.gainMeters == nil)
        #expect(summary.profile.count == 1)
        #expect(JSONSerialization.isValidJSONObject(summary.telemetry))
    }
}
