import Foundation
import SwiftData

/// One-time, idempotent cleanup of exact-duplicate `SavedSegment` rows left by the old
/// long-press flow (repeated pins at the same spot). Safe to run at every launch and
/// whenever a segments list appears: a second run finds nothing to delete. A segment the user named is never
/// removed here, so a deliberate segment cannot disappear without a word.
enum SegmentCleanup {
    @MainActor
    static func run(in context: ModelContext) {
        let descriptor = FetchDescriptor<SavedSegment>()
        guard let all = try? context.fetch(descriptor), !all.isEmpty else { return }
        let records: [SegmentDeduping.Record] = all.map { segment in
            SegmentDeduping.Record(id: segment.id, start: segment.start, end: segment.end,
                                   createdAt: segment.createdAt,
                                   hasCustomName: !SegmentDeduping.isAutomaticName(segment.name))
        }
        let remove: Set<UUID> = Set(SegmentDeduping.idsToRemove(records))
        guard !remove.isEmpty else { return }
        for segment in all where remove.contains(segment.id) {
            context.delete(segment)
        }
        try? context.save()
    }
}
