//
//  GoalReminderTests.swift
//  NinjaPaceTests
//
//  Created by Kevin Montemayor on 11/27/26.
//

import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import NinjaPace

private actor ReminderCenterStub: GoalReminderNotificationCenter {
    var pending: [UNNotificationRequest] = []
    var removedDelivered: [String] = []
    var suspendNextAdd = false
    var suspendedAdd: CheckedContinuation<Void, Never>?

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { true }
    func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
    func pendingRequests() async -> [UNNotificationRequest] { pending }
    func add(_ request: UNNotificationRequest) async throws {
        if suspendNextAdd {
            suspendNextAdd = false
            await withCheckedContinuation { suspendedAdd = $0 }
        }
        pending.removeAll { $0.identifier == request.identifier }
        pending.append(request)
    }
    func removePending(_ identifiers: [String]) async {
        pending.removeAll { identifiers.contains($0.identifier) }
    }
    func removeDelivered(_ identifiers: [String]) async { removedDelivered += identifiers }
    func blockNextAdd() { suspendNextAdd = true }
    func resumeAdd() { suspendedAdd?.resume(); suspendedAdd = nil }
    var isAddSuspended: Bool { suspendedAdd != nil }
}

@MainActor
@Suite("Completed goal reminders")
struct GoalReminderTests {
    private let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(60)

    private func setup() -> (GoalReminderManager, ReminderCenterStub, String) {
        let suite = "GoalReminderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: GoalReminderPreferences.enabledKey)
        let center = ReminderCenterStub()
        return (GoalReminderManager(center: center, defaultsSuiteName: suite), center, suite)
    }

    private func plans() -> [GoalReminderDayPlan] {
        [GoalReminderDayPlan(date: now, goalMiles: 3),
         GoalReminderDayPlan(date: Calendar.current.date(byAdding: .day, value: 1, to: now)!, goalMiles: 3)]
    }

    @Test("Completion cancels today's pending and delivered nudge, preserves tomorrow and celebration")
    func cancelAndRelaunch() async throws {
        let (manager, center, suite) = setup()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        await manager.refreshSchedule(plans: plans(), now: now)
        let initial = await center.pendingRequests()
        #expect(initial.count == 2)
        let todayID = try #require(initial.first?.identifier)
        #expect(initial.allSatisfy { ($0.trigger as? UNCalendarNotificationTrigger)?.repeats == false })
        await manager.markGoalCompletedAndCancelReminder(for: now)
        #expect(await center.pendingRequests().count == 1)
        #expect(await center.removedDelivered.contains(todayID))
        #expect(await manager.shouldSuppressReminder(identifier: todayID))
        #expect(await !manager.shouldSuppressReminder(identifier: "com.ninjapace.goal-achieved.test"))
        // Delayed older workouts must not erase today's completion.
        await manager.markGoalCompletedAndCancelReminder(for: now.addingTimeInterval(-86_400))
        let reopened = GoalReminderManager(center: center, defaultsSuiteName: suite)
        await reopened.refreshSchedule(plans: plans(), now: now)
        #expect(await center.pendingRequests().map(\.identifier) == [initial[1].identifier])
    }

    @Test("Completion while a request is being added cannot restore the nudge")
    func completionDuringScheduling() async {
        let (manager, center, suite) = setup()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        await center.blockNextAdd()
        let schedule = Task { await manager.refreshSchedule(plans: plans(), now: now) }
        for _ in 0..<200 {
            if await center.isAddSuspended { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(await center.isAddSuspended)
        await manager.markGoalCompletedAndCancelReminder(for: now)
        await center.resumeAdd()
        await schedule.value
        #expect(await center.pendingRequests().count == 1)
        let removed = await center.removedDelivered
        #expect(await !center.pendingRequests().contains { removed.contains($0.identifier) })
    }

    @Test("Saved history suppresses today's reminder after relaunch, but not an incomplete or older goal",
          arguments: [0, 1, 2])
    func savedHistory(scenario: Int) async throws {
        let (manager, center, suite) = setup()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let container = try ModelContainer(for: WorkoutRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let date = scenario == 2 ? now.addingTimeInterval(-86_400) : now
        context.insert(WorkoutRecord(startedAt: date, endedAt: date.addingTimeInterval(1800),
                                     goalMiles: 3, completedMiles: scenario == 1 ? 2 : 3,
                                     steps: 6000, duration: 1800))
        try context.save()
        let phone = HealthStreamManager(startWatchServices: false, goalReminderManager: manager)
        phone.workoutHistoryStore = WorkoutHistoryStore(modelContext: context,
                                                       achievementUnlockManager: AchievementUnlockManager())
        phone.goalMiles = 3
        await phone.refreshGoalNudges(now: now).value
        #expect(await manager.isGoalCompleted(on: now) == (scenario == 0))
        let requests = await center.pendingRequests()
        #expect(!requests.isEmpty)
        let today = Calendar.current.dateComponents([.year, .month, .day], from: now)
        #expect(requests.contains {
            guard let trigger = $0.trigger as? UNCalendarNotificationTrigger else { return false }
            return trigger.dateComponents.day == today.day && trigger.dateComponents.month == today.month
        } == (scenario != 0))
    }

    @Test("A finalized Watch workout received without live telemetry cancels only a completed goal",
          arguments: [false, true])
    func finalizedWatchCompletion(completed: Bool) async throws {
        let (manager, center, suite) = setup()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        await manager.refreshSchedule(plans: plans(), now: now)
        let container = try ModelContainer(for: WorkoutRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let phone = HealthStreamManager(startWatchServices: false, goalReminderManager: manager)
        phone.workoutHistoryStore = WorkoutHistoryStore(modelContext: context,
                                                       achievementUnlockManager: AchievementUnlockManager())
        phone.applyWatchTelemetry([
            "sentAt": 100.0, "running": false, "finalized": true,
            "workoutID": UUID().uuidString, "workoutGoalMiles": 3.0,
            "miles": completed ? 3.0 : 2.0, "elapsedSeconds": 1800,
            "workoutStartedAt": now.timeIntervalSince1970,
            "workoutEndedAt": now.addingTimeInterval(1800).timeIntervalSince1970
        ])
        #expect(try context.fetchCount(FetchDescriptor<WorkoutRecord>()) == 1)
        if completed {
            for _ in 0..<200 {
                if await center.pendingRequests().count == 1 { break }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        #expect(await manager.isGoalCompleted(on: now) == completed)
        #expect(await center.pendingRequests().count == (completed ? 1 : 2))
    }

    @Test("Watch reaching its goal cancels the reminder before stopping", arguments: ["indoor", "outdoor"])
    func liveWatchCompletion(location: String) async {
        let (manager, center, suite) = setup()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        await manager.refreshSchedule(plans: plans(), now: now)
        let phone = HealthStreamManager(startWatchServices: false, goalReminderManager: manager)
        phone.applyWatchTelemetry(["sentAt": 100.0, "running": true, "goalMiles": 3.0, "miles": 2.0,
                                   "workoutStartedAt": now.timeIntervalSince1970, "workoutLocation": location])
        #expect(await !manager.isGoalCompleted(on: now))
        phone.applyWatchTelemetry(["sentAt": 101.0, "running": true, "goalMiles": 3.0, "miles": 3.0])
        for _ in 0..<200 {
            if await center.pendingRequests().count == 1 { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(phone.isWorkoutRunning)
        #expect(await manager.isGoalCompleted(on: now))
        #expect(await center.pendingRequests().count == 1)
        phone.applyWatchTelemetry(["sentAt": 102.0, "running": false])
    }
}
