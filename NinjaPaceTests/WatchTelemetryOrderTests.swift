//
//  WatchTelemetryOrderTests.swift
//  NinjaPaceTests
//
//  Created by Kevin Montemayor on 8/21/26.
//

import Foundation
import Testing
@testable import NinjaPace

@MainActor
@Suite("Watch telemetry delivery order")
struct WatchTelemetryOrderTests {
    @Test("Heart rate survives WatchConnectivity and mirrored JSON delivery", arguments: ["indoor", "outdoor"])
    func heartRateTransport(location: String) throws {
        let phone = HealthStreamManager(startWatchServices: false)
        let packet: [String: Any] = [
            "sentAt": 100.0, "running": true, "paused": false,
            "workoutStartedAt": 90.0, "elapsedSeconds": 10, "hr": 142,
            "workoutLocation": location, "elevationVersion": 1
        ]
        let contextData = try PropertyListSerialization.data(fromPropertyList: packet, format: .binary, options: 0)
        let context = try #require(PropertyListSerialization.propertyList(from: contextData, format: nil) as? [String: Any])
        phone.applyWatchTelemetry(context)
        #expect(phone.heartRateBpm == 142)
        var next = packet
        next["sentAt"] = 101.0
        next["hr"] = 151
        let mirrorData = try JSONSerialization.data(withJSONObject: next)
        let mirror = try #require(JSONSerialization.jsonObject(with: mirrorData) as? [String: Any])
        phone.applyWatchTelemetry(mirror)
        #expect(phone.heartRateBpm == 151)
        phone.applyWatchTelemetry(context) // Buffered data cannot erase the newer BPM.
        #expect(phone.heartRateBpm == 151)
        phone.applyWatchTelemetry(["sentAt": 102.0, "running": false, "elapsedSeconds": 11])
    }

    @Test("Live message followed by mirror and checkpoint is applied once")
    func duplicateDelivery() {
        var order = WatchTelemetryOrder()
        #expect({ order.accept(sentAt: 100) }())
        #expect({ !order.accept(sentAt: 100) }())
        #expect({ !order.accept(sentAt: 100) }())
        #expect({ order.accept(sentAt: 101) }())
    }

    @Test("Buffered mirror data cannot replace a newer live snapshot")
    func delayedBatch() {
        var order = WatchTelemetryOrder()
        #expect({ order.accept(sentAt: 200) }())
        for timestamp in [100.0, 150, 199, 200] {
            #expect({ !order.accept(sentAt: timestamp) }())
        }
        #expect({ order.accept(sentAt: 201) }())
    }

    @Test("Invalid timestamps cannot poison subsequent telemetry")
    func invalidTimestamp() {
        var order = WatchTelemetryOrder()
        #expect({ !order.accept(sentAt: .nan) }())
        #expect({ !order.accept(sentAt: .infinity) }())
        #expect({ order.accept(sentAt: 100) }())
    }

    @Test("Legacy payloads remain accepted without resetting ordering")
    func legacyPayload() {
        var order = WatchTelemetryOrder()
        #expect({ order.accept(sentAt: 100) }())
        #expect({ order.accept(sentAt: nil) }())
        #expect({ !order.accept(sentAt: 99) }())
        #expect({ order.accept(sentAt: 101) }())
    }
}
