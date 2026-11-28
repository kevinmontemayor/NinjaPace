//
//  WorkoutHistoryStore.swift
//  NinjaPace
//
//  Created by Kevin Montemayor on 8/7/26.
//

import Foundation
import SwiftData

@MainActor
final class WorkoutHistoryStore {

    private let modelContext: ModelContext
    private let achievementUnlockManager: AchievementUnlockManager

    init(modelContext: ModelContext, achievementUnlockManager: AchievementUnlockManager) {
        self.modelContext = modelContext
        self.achievementUnlockManager = achievementUnlockManager
    }

    @discardableResult
    func saveWorkout(_ record: WorkoutRecord) throws -> [Achievement] {

        // 1. Fetch history BEFORE inserting the new workout.
        let descriptor = FetchDescriptor<WorkoutRecord>(
            sortBy: [
                SortDescriptor(\WorkoutRecord.startedAt, order: .reverse)
            ]
        )

        let existingWorkouts = try modelContext.fetch(descriptor)
        // A finalized snapshot can arrive again after relaunch or HealthKit recovery.
        // Leave the original row (including any goal edits) and achievements alone.
        guard !existingWorkouts.contains(where: { $0.id == record.id }) else { return [] }

        // 2. Determine everything that was already unlocked.
        let achievementsBefore =
            AchievementEngine(workouts: existingWorkouts)
                .unlockedAchievements

        // 3. Insert and persist the new workout.
        modelContext.insert(record)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(record)
            throw error
        }

        // 4. Build the new history.
        let updatedWorkouts = existingWorkouts + [record]

        // 5. Re-evaluate achievements.
        let achievementsAfter =
            AchievementEngine(workouts: updatedWorkouts)
                .unlockedAchievements

        // 6. Determine what THIS workout unlocked.
        //
        // Using allCases preserves our intended display order.
        let newlyUnlocked = Achievement.allCases.filter {
            achievementsAfter.contains($0) &&
            !achievementsBefore.contains($0)
        }

        // 7. Tell the presentation system.
        achievementUnlockManager.enqueue(newlyUnlocked)
        MonthlyChallengeStore.shared.evaluate(workouts: updatedWorkouts)

        return newlyUnlocked
    }

    func hasCompletedGoal(on date: Date, calendar: Calendar = .autoupdatingCurrent) throws -> Bool {
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return false }
        var descriptor = FetchDescriptor<WorkoutRecord>(predicate: #Predicate {
            $0.startedAt >= start && $0.startedAt < end && $0.wasGoalCompleted
        })
        descriptor.fetchLimit = 1
        return try !modelContext.fetch(descriptor).isEmpty
    }

    func currentWarriorLevel() throws -> WarriorProgressionLevel {
        let completedGoals = try modelContext.fetchCount(
            FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.wasGoalCompleted })
        )
        return .level(for: completedGoals)
    }
}
