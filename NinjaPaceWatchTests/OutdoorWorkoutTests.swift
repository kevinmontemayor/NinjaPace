//
//  OutdoorWorkoutTests.swift
//  NinjaPaceWatchTests
//
//  Created by Kevin Montemayor on 11/27/26.
//

import XCTest
import HealthKit
@testable import NinjaPaceWatch

@MainActor
final class OutdoorWorkoutTests: XCTestCase {
    func testRouteAuthorizationIncludesRequiredWorkoutSharing() {
        let types = WatchWorkoutRouteRecorder.authorizationShareTypes
        XCTAssertTrue(types.contains(HKSeriesType.workoutRoute()))
        XCTAssertTrue(types.contains(HKObjectType.workoutType()),
                      "HealthKit raises an NSException if route sharing omits workout sharing.")
    }

    func testRouteAuthorizationIncludesRequiredWorkoutReading() {
        let types = WatchWorkoutRouteRecorder.authorizationReadTypes
        XCTAssertTrue(types.contains(HKSeriesType.workoutRoute()))
        XCTAssertTrue(types.contains(HKObjectType.workoutType()),
                      "Workout sharing does not satisfy route reading: the read set must include workouts too.")
    }

    func testCountdownLocksModeAndStopCancelsPendingStart() async throws {
        let manager = WatchWorkoutManager()
        manager.configureOutdoorFixture(mode: .outdoor, running: false)
        manager.start()
        XCTAssertEqual(manager.startCountdown, 3)
        XCTAssertEqual(manager.pendingWorkoutLocation, .outdoor)
        XCTAssertFalse(manager.running)
        XCTAssertFalse(manager.canChangeWorkoutLocation)
        manager.selectWorkoutLocation(.indoor)
        XCTAssertEqual(manager.selectedWorkoutLocation, .outdoor)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(manager.startCountdown, 2)
        manager.start() // A repeated Start must not restart or duplicate the countdown.
        XCTAssertEqual(manager.startCountdown, 2)
        manager.stop()
        XCTAssertNil(manager.startCountdown)
        XCTAssertNil(manager.pendingWorkoutLocation)
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertFalse(manager.running, "A cancelled countdown must never start HealthKit later.")
        XCTAssertNil(manager.activeWorkoutLocation)
        XCTAssertTrue(manager.canChangeWorkoutLocation)
    }

    func testFlatNoiseDoesNotAccumulate() {
        var accumulator = ElevationAccumulator()
        for _ in 0..<500 {
            for value in [100.0, 100.3, 99.8, 100.4, 100.1, 99.9] { accumulator.add(value) }
        }
        XCTAssertEqual(accumulator.gain, 0)
        XCTAssertEqual(accumulator.loss, 0)
    }

    func testClimbDescentAndMissingValues() {
        var accumulator = ElevationAccumulator()
        for value in [100.0, 105, 110, 106, 101] { accumulator.add(value) }
        accumulator.add(nil)
        accumulator.add(.nan)
        XCTAssertEqual(accumulator.gain, 10)
        XCTAssertEqual(accumulator.loss, 9)
    }

    func testPauseJumpResetsBaseline() {
        var accumulator = ElevationAccumulator()
        accumulator.add(100)
        accumulator.add(105)
        accumulator.add(120, paused: true)
        accumulator.add(120)
        accumulator.add(125)
        XCTAssertEqual(accumulator.gain, 10)
        XCTAssertEqual(accumulator.loss, 0)
    }

    func testGPSQualityPauseAndBoundedProfile() {
        let tracker = WatchElevationTracker()
        tracker.start(mode: .outdoor, startSensors: false)
        tracker.acceptGPS(altitude: 100, verticalAccuracy: 99, date: .now)
        tracker.acceptGPS(altitude: 100, verticalAccuracy: 1, date: .now.addingTimeInterval(-60))
        XCTAssertNil(tracker.summary.currentMeters)
        tracker.acceptGPS(altitude: 100, verticalAccuracy: 1, date: .now)
        tracker.sampleProfile(elapsed: 0, miles: 0)
        tracker.paused = true
        tracker.acceptGPS(altitude: 120, verticalAccuracy: 1, date: .now)
        tracker.sampleProfile(elapsed: 5, miles: 1)
        XCTAssertEqual(tracker.summary.profile.count, 1)
        tracker.paused = false
        tracker.acceptGPS(altitude: 120, verticalAccuracy: 1, date: .now)
        XCTAssertEqual(tracker.summary.gainMeters, 0)
        for index in 1...3000 {
            tracker.sampleProfile(elapsed: index * 5, miles: Double(index) / 100, force: true)
        }
        XCTAssertLessThanOrEqual(tracker.summary.profile.count, 512)
        XCTAssertEqual(tracker.summary.profile.first?.elapsedSeconds, 0)
        XCTAssertEqual(tracker.summary.profile.last?.elapsedSeconds, 15000)
    }

    func testModeMappingLockAndStalePreference() {
        XCTAssertEqual(WorkoutLocationMode.indoor.hkLocationType, .indoor)
        XCTAssertEqual(WorkoutLocationMode.outdoor.hkLocationType, .outdoor)
        let defaults = UserDefaults.standard
        let oldMode = defaults.object(forKey: "workoutLocation")
        let oldTimestamp = defaults.object(forKey: "workoutLocationUpdatedAt")
        defer {
            defaults.set(oldMode, forKey: "workoutLocation")
            defaults.set(oldTimestamp, forKey: "workoutLocationUpdatedAt")
        }
        let manager = WatchWorkoutManager()
        manager.selectWorkoutLocation(.outdoor)
        manager.startFixture()
        manager.selectWorkoutLocation(.indoor)
        XCTAssertEqual(manager.activeWorkoutLocation, .outdoor)
        manager.applyPhoneSettings(["selectedWorkoutLocation": "indoor", "workoutLocationUpdatedAt": 1.0])
        XCTAssertEqual(manager.selectedWorkoutLocation, .outdoor)
        manager.applyPhoneSettings(["selectedWorkoutLocation": "indoor", "workoutLocationUpdatedAt": Date().timeIntervalSince1970 + 1])
        XCTAssertEqual(manager.activeWorkoutLocation, .outdoor)
        XCTAssertEqual(manager.selectedWorkoutLocation, .indoor)
    }

    func testIndoorAndMissingElevationNeverFabricateGain() {
        let payload: [String: Any] = ["currentElevationMeters": 1457.4, "elevationGainMeters": 196.0]
        let indoor = ElevationSummary(telemetry: payload, mode: .indoor)
        XCTAssertNil(indoor.gainMeters)
        XCTAssertEqual(ElevationFormatting.display(nil), "—")
        XCTAssertEqual(ElevationFormatting.feet(1)!, 3.280839895, accuracy: 0.00001)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(indoor.telemetry))
        XCTAssertNil(ElevationSummary().gainMeters)
    }
}
