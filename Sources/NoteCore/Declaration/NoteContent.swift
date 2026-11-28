import SwiftUI

/// A declaration of a note's contents (Stage 3a, NF-API-1): a collection of contents, a
/// collection of connectors, or a combination built by `NoteContentBuilder`.
///
/// Declarations name collections, never single contents: evaluating one costs
/// O(number of collections) and reads no element (A-2).
public protocol NoteContent<ID> {
    associatedtype ID: Hashable & Sendable

    /// Adds this declaration's collections to `declaration`, in order. Called by `Note`;
    /// apps declare contents with `NoteContents` and `NoteConnectors` instead.
    @MainActor func _declare(into declaration: inout NoteDeclaration<ID>)
}

/// The collections a note's declaration produced, in declaration order (A-3).
public struct NoteDeclaration<ID: Hashable & Sendable> {
    var sources: [ContentSource<ID>] = []
    var connectors: [ConnectorRecord<ID>] = []

    init() {}
}

/// Builds a note's declaration from collections, `if`, `if/else` and optionals (A-1).
/// Elements are combined pairwise, so every element shares the note's `ID`.
@resultBuilder
public enum NoteContentBuilder {
    public static func buildPartialBlock<C: NoteContent>(first: C) -> C { first }

    public static func buildPartialBlock<Accumulated: NoteContent, Next: NoteContent>(
        accumulated: Accumulated, next: Next
    ) -> NoteContentPair<Accumulated, Next> where Accumulated.ID == Next.ID {
        NoteContentPair(first: accumulated, second: next)
    }

    public static func buildOptional<C: NoteContent>(_ content: C?) -> NoteOptionalContent<C> {
        NoteOptionalContent(content: content)
    }

    public static func buildEither<First: NoteContent, Second: NoteContent>(
        first: First
    ) -> NoteConditionalContent<First, Second> where First.ID == Second.ID {
        NoteConditionalContent(storage: .first(first))
    }

    public static func buildEither<First: NoteContent, Second: NoteContent>(
        second: Second
    ) -> NoteConditionalContent<First, Second> where First.ID == Second.ID {
        NoteConditionalContent(storage: .second(second))
    }

    public static func buildLimitedAvailability<C: NoteContent>(_ content: C) -> C { content }
}

/// Two declarations in order.
public struct NoteContentPair<First: NoteContent, Second: NoteContent>: NoteContent where First.ID == Second.ID {
    public typealias ID = First.ID
    let first: First
    let second: Second

    @MainActor public func _declare(into declaration: inout NoteDeclaration<ID>) {
        first._declare(into: &declaration)
        second._declare(into: &declaration)
    }
}

/// A declaration present only when a condition held.
public struct NoteOptionalContent<Wrapped: NoteContent>: NoteContent {
    public typealias ID = Wrapped.ID
    let content: Wrapped?

    @MainActor public func _declare(into declaration: inout NoteDeclaration<ID>) {
        content?._declare(into: &declaration)
    }
}

/// One of two declarations, chosen by `if/else`.
public struct NoteConditionalContent<First: NoteContent, Second: NoteContent>: NoteContent where First.ID == Second.ID {
    public typealias ID = First.ID
    enum Storage {
        case first(First)
        case second(Second)
    }
    let storage: Storage

    @MainActor public func _declare(into declaration: inout NoteDeclaration<ID>) {
        switch storage {
        case .first(let content): content._declare(into: &declaration)
        case .second(let content): content._declare(into: &declaration)
        }
    }
}
