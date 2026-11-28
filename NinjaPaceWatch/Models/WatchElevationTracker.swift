//
//  WatchElevationTracker.swift
//  NinjaPaceWatch
//
//  Created by Kevin Montemayor on 11/27/26.
//

import CoreMotion
import Foundation

@MainActor
final class WatchElevationTracker {
    private let altimeter = CMAltimeter()
    private var generation = UUID()
    private var mode: WorkoutLocationMode = .indoor
    private var accumulator = ElevationAccumulator()
    private var accumulationSource: ElevationSource = .unavailable
    private var lastAbsolute: Date = .distantPast
    private var lastRelative: Date = .distantPast
    private var profileInterval = 5
    private var gpsWindow: [Double] = []
    private(set) var summary = ElevationSummary()
    var paused = false {
        didSet {
            if paused != oldValue {
                accumulator.resetBaseline()
                gpsWindow = []
            }
        }
    }

    func start(mode: WorkoutLocationMode, startSensors: Bool = true) {
        stop()
        generation = UUID()
        let token = generation
        self.mode = mode
        summary = ElevationSummary()
        accumulator = ElevationAccumulator()
        accumulationSource = .unavailable
        lastAbsolute = .distantPast
        lastRelative = .distantPast
        profileInterval = 5
        gpsWindow = []
        paused = false
        guard startSensors else { return }
        if CMAltimeter.isAbsoluteAltitudeAvailable() {
            altimeter.startAbsoluteAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let data else { return }
                let altitude = data.altitude
                let accuracy = data.accuracy
                Task { @MainActor in
                    guard let self, self.generation == token, accuracy >= 0, accuracy <= 20 else { return }
                    self.lastAbsolute = .now
                    self.acceptCurrent(altitude, source: .barometer)
                }
            }
        }
        if mode == .outdoor, CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let meters = data?.relativeAltitude.doubleValue else { return }
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.lastRelative = .now
                    self.accumulate(meters, source: .barometer)
                }
            }
        }
    }

    func acceptGPS(altitude: Double, verticalAccuracy: Double, date: Date) {
        guard mode == .outdoor, verticalAccuracy >= 0, verticalAccuracy <= 10,
              altitude.isFinite, abs(date.timeIntervalSinceNow) <= 10 else { return }
        gpsWindow.append(altitude)
        if gpsWindow.count > 3 { gpsWindow.removeFirst() }
        let sorted = gpsWindow.sorted()
        let filtered = sorted[sorted.count / 2]
        if Date.now.timeIntervalSince(lastAbsolute) > 15 { acceptCurrent(filtered, source: .gps) }
        if Date.now.timeIntervalSince(lastRelative) > 15 { accumulate(filtered, source: .gps) }
    }

    private func acceptCurrent(_ meters: Double, source: ElevationSource) {
        guard meters.isFinite else { return }
        // Suppress sub-meter display jitter while preserving meaningful changes.
        if let current = summary.currentMeters, abs(meters - current) < 0.5 { return }
        summary.currentMeters = meters
        summary.source = source
        guard !paused else { return }
        if summary.startMeters == nil { summary.startMeters = meters }
        summary.minimumMeters = min(summary.minimumMeters ?? meters, meters)
        summary.maximumMeters = max(summary.maximumMeters ?? meters, meters)
    }

    private func accumulate(_ meters: Double, source: ElevationSource) {
        guard mode == .outdoor else { return }
        if accumulationSource != source {
            accumulator.resetBaseline()
            accumulationSource = source
        }
        accumulator.add(meters, paused: paused)
        if summary.currentMeters == nil { summary.source = source }
        if accumulator.hasSamples {
            summary.gainMeters = accumulator.gain
            summary.lossMeters = accumulator.loss
        }
    }

    func sampleProfile(elapsed: Int, miles: Double, force: Bool = false) {
        guard mode == .outdoor, !paused, let meters = summary.currentMeters,
              elapsed >= 0, miles.isFinite, miles >= 0 else { return }
        if let last = summary.profile.last {
            guard elapsed > last.elapsedSeconds else { return }
            if !force {
                guard elapsed - last.elapsedSeconds >= profileInterval,
                      abs(meters - last.elevationMeters) >= 0.5 || miles - last.distanceMiles >= 0.005
                        || elapsed - last.elapsedSeconds >= 30 else { return }
            }
        }
        // Bound the final WC payload; retain the full run rather than its last hour.
        if summary.profile.count >= 512 {
            summary.profile = summary.profile.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element)
            profileInterval *= 2
        }
        summary.profile.append(ElevationProfilePoint(elapsedSeconds: elapsed, distanceMiles: miles, elevationMeters: meters))
    }

    func stop() {
        generation = UUID()
        altimeter.stopAbsoluteAltitudeUpdates()
        altimeter.stopRelativeAltitudeUpdates()
    }
}
