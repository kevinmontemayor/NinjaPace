//
//  WatchWorkoutRouteRecorder.swift
//  NinjaPaceWatch
//
//  Created by Kevin Montemayor on 11/27/26.
//

@preconcurrency import CoreLocation
import HealthKit

/// Coordinates remain in HealthKit, never in telemetry or the SwiftData profile.
@MainActor
final class WatchWorkoutRouteRecorder: NSObject, CLLocationManagerDelegate {
    static let maximumHorizontalAccuracy = 50.0
    // HealthKit validates read and share independently: each set containing
    // routes must also contain workouts, even if workout access was granted before.
    // An invalid set raises an NSException, which Swift do/catch cannot recover from.
    static let authorizationShareTypes: Set<HKSampleType> = [
        HKObjectType.workoutType(), HKSeriesType.workoutRoute()
    ]
    static let authorizationReadTypes: Set<HKObjectType> = [
        HKObjectType.workoutType(), HKSeriesType.workoutRoute()
    ]
    private let locationManager = CLLocationManager()
    private let store: HKHealthStore
    private var routeBuilder: HKWorkoutRouteBuilder?
    private var insertion: Task<Void, Never>?
    private var recording = false
    private var startedAt = Date.distantFuture
    private var lastTimestamp = Date.distantPast
    private var insertedPoints = false
    var paused = false
    var onAltitude: ((Double, Double, Date) -> Void)?
    var onStatus: ((String?) -> Void)?

    init(store: HKHealthStore) {
        self.store = store
        super.init()
        locationManager.delegate = self
        locationManager.activityType = .fitness
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 5
        locationManager.allowsBackgroundLocationUpdates = true
    }

    func start(at date: Date) {
        recording = true
        startedAt = date
        lastTimestamp = date.addingTimeInterval(-1)
        locationManager.requestWhenInUseAuthorization()
        updateAuthorization()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await store.requestAuthorization(
                    toShare: Self.authorizationShareTypes,
                    read: Self.authorizationReadTypes
                )
                guard recording else { return }
                if store.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized {
                    routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: .local())
                } else { onStatus?("Route permission unavailable") }
            } catch { onStatus?("Route permission unavailable") }
        }
    }

    func stop() {
        recording = false
        locationManager.stopUpdatingLocation()
    }

    func finish(with workout: HKWorkout) async {
        stop()
        await insertion?.value
        guard let routeBuilder, insertedPoints else { return }
        do { _ = try await routeBuilder.finishRoute(with: workout, metadata: nil) }
        catch { onStatus?("Workout saved; route unavailable") }
        self.routeBuilder = nil
    }

    private func updateAuthorization() {
        guard recording else { return }
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            onStatus?("Location unavailable; workout continues")
        default: break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.updateAuthorization() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard self.recording else { return }
            var accepted: [CLLocation] = []
            for location in locations.sorted(by: { $0.timestamp < $1.timestamp }) {
                guard CLLocationCoordinate2DIsValid(location.coordinate),
                      location.horizontalAccuracy >= 0, location.horizontalAccuracy <= Self.maximumHorizontalAccuracy,
                      location.timestamp >= self.startedAt, location.timestamp > self.lastTimestamp,
                      abs(location.timestamp.timeIntervalSinceNow) <= 10 else { continue }
                self.lastTimestamp = location.timestamp
                self.onAltitude?(location.altitude, location.verticalAccuracy, location.timestamp)
                if !self.paused { accepted.append(location) }
            }
            guard !accepted.isEmpty, let builder = self.routeBuilder else { return }
            let previous = self.insertion
            self.insertion = Task { @MainActor in
                await previous?.value
                do {
                    try await builder.insertRouteData(accepted)
                    self.insertedPoints = true
                } catch { self.onStatus?("Some route data unavailable") }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.recording else { return }
            self.onStatus?("Waiting for location")
        }
    }
}
