/// Records, while a snapshot renders, the live contents drawn as their placeholder
/// because they have no poster (Stage 3f D-3).
@MainActor
final class SnapshotProbe {
    private(set) var placeholders: Set<AnyHashable> = []

    func drewPlaceholder(_ id: AnyHashable) {
        placeholders.insert(id)
    }
}
