//
//  OutdoorWorkoutTypes.swift
//  NinjaPace
//
//  Created by Kevin Montemayor on 11/27/26.
//

import Foundation
import HealthKit

nonisolated enum WorkoutLocationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case indoor, outdoor
    var id: String { rawValue }
    var title: String { self == .indoor ? "Indoor" : "Outdoor" }
    var hkLocationType: HKWorkoutSessionLocationType { self == .indoor ? .indoor : .outdoor }
}

nonisolated enum ElevationSource: String, Codable, Sendable { case barometer, gps, unavailable }

nonisolated struct ElevationProfilePoint: Codable, Equatable, Sendable {
    let elapsedSeconds: Int
    let distanceMiles: Double
    let elevationMeters: Double
}

nonisolated struct ElevationSummary: Codable, Equatable, Sendable {
    var startMeters: Double?
    var currentMeters: Double?
    var minimumMeters: Double?
    var maximumMeters: Double?
    // nil means no usable accumulation source, or an Indoor workout.
    var gainMeters: Double?
    var lossMeters: Double?
    var source: ElevationSource = .unavailable
    var profile: [ElevationProfilePoint] = []

    var telemetry: [String: Any] {
        var result: [String: Any] = ["elevationVersion": 1, "elevationSource": source.rawValue]
        for (key, value) in [
            ("startElevationMeters", startMeters), ("currentElevationMeters", currentMeters),
            ("minimumElevationMeters", minimumMeters), ("maximumElevationMeters", maximumMeters),
            ("elevationGainMeters", gainMeters), ("elevationLossMeters", lossMeters)
        ] { if let value, value.isFinite { result[key] = value } }
        return result
    }

    init() {}
    init(telemetry: [String: Any], mode: WorkoutLocationMode?) {
        func number(_ key: String) -> Double? {
            guard let value = (telemetry[key] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
            return value
        }
        startMeters = number("startElevationMeters")
        currentMeters = number("currentElevationMeters")
        minimumMeters = number("minimumElevationMeters")
        maximumMeters = number("maximumElevationMeters")
        if mode == .outdoor {
            gainMeters = number("elevationGainMeters").flatMap { $0 >= 0 ? $0 : nil }
            lossMeters = number("elevationLossMeters").flatMap { $0 >= 0 ? $0 : nil }
        }
        source = (telemetry["elevationSource"] as? String).flatMap(ElevationSource.init(rawValue:)) ?? .unavailable
        if mode == .outdoor, let points = telemetry["elevationProfile"] as? [[String: Any]] {
            var previousTime = -1
            profile = points.prefix(512).compactMap { item in
                // JSON and WatchConnectivity can bridge whole numbers as Double/NSNumber.
                guard let rawSeconds = (item["elapsedSeconds"] as? NSNumber)?.doubleValue,
                      let seconds = Int(exactly: rawSeconds), seconds >= 0, seconds > previousTime,
                      let miles = (item["distanceMiles"] as? NSNumber)?.doubleValue, miles.isFinite, miles >= 0,
                      let meters = (item["elevationMeters"] as? NSNumber)?.doubleValue, meters.isFinite else { return nil }
                previousTime = seconds
                return ElevationProfilePoint(elapsedSeconds: seconds, distanceMiles: miles, elevationMeters: meters)
            }
        }
    }
}

nonisolated enum ElevationFormatting {
    static func feet(_ meters: Double?) -> Double? {
        guard let meters, meters.isFinite else { return nil }
        return Measurement(value: meters, unit: UnitLength.meters).converted(to: .feet).value
    }
    static func value(_ meters: Double?) -> String {
        feet(meters)?.formatted(.number.precision(.fractionLength(0))) ?? "—"
    }
    static func display(_ meters: Double?) -> String {
        feet(meters).map { $0.formatted(.number.precision(.fractionLength(0))) + " FT" } ?? "—"
    }
}

/// Deadband commits meaningful vertical changes instead of summing sensor jitter.
nonisolated struct ElevationAccumulator: Sendable {
    static let thresholdMeters = 2.0
    private(set) var gain = 0.0
    private(set) var loss = 0.0
    private(set) var hasSamples = false
    private var baseline: Double?
    mutating func resetBaseline() { baseline = nil }
    mutating func add(_ meters: Double?, paused: Bool = false) {
        guard let meters, meters.isFinite else { return }
        guard !paused else { resetBaseline(); return }
        hasSamples = true
        guard let baseline else { self.baseline = meters; return }
        let delta = meters - baseline
        guard abs(delta) >= Self.thresholdMeters else { return }
        if delta > 0 { gain += delta } else { loss -= delta }
        self.baseline = meters
    }
}
