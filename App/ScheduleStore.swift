import Foundation
import SwiftData

@Model
final class CachedSchedule {
    var payload: Data
    init(payload: Data) { self.payload = payload }
}

@MainActor
final class ScheduleStore {
    private let container: ModelContainer
    private var snapshot: CachedSchedule?

    init(inMemory: Bool = false) throws {
        if !inMemory {
            _ = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: true)
        }
        let config = ModelConfiguration(isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        container = try ModelContainer(for: CachedSchedule.self, configurations: config)
        snapshot = try container.mainContext.fetch(FetchDescriptor<CachedSchedule>()).first
    }

    func load() -> ContestSchedule? {
        snapshot.flatMap { ContestSchedule.decodeCache($0.payload) }
    }

    func save(_ feed: ContestSchedule) throws {
        let data = try JSONEncoder().encode(feed)
        if let snapshot {
            snapshot.payload = data
        } else {
            let row = CachedSchedule(payload: data)
            container.mainContext.insert(row)
            snapshot = row
        }
        try container.mainContext.save()
    }
}

extension ContestSchedule {
    static func decodeCache(_ data: Data) -> ContestSchedule? {
        guard let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.contests.allSatisfy({ $0.platform.matches($0.url) && $0.startsAt < $0.endsAt })
        else { return nil }
        return saved
    }

    // nil means a failed request. An empty but valid list must clear canceled contests.
    static func merging(_ previous: Self?, platform: Platform, events: [Contest]?, now: Date) -> Self? {
        guard previous != nil || events != nil else { return nil }
        let seconds = now.timeIntervalSince1970
        var contests = previous?.contests ?? []
        let oldSuccess = previous?.sources.first { $0.platform == platform }?.lastSuccess
        if let events {
            contests.removeAll { $0.platform == platform }
            contests += events.filter { $0.platform == platform && platform.matches($0.url) }
        }
        var seen = Set<String>()
        contests = contests.filter { $0.startsAt > seconds && seen.insert($0.id).inserted }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
        var sources = previous?.sources.filter { $0.platform != platform } ?? []
        sources.append(SourceState(platform: platform, lastSuccess: events == nil ? oldSuccess : seconds,
                                   status: events == nil ? "error" : "ok"))
        return Self(contests: contests, sources: sources)
    }
}
