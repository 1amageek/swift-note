import SwiftUI

/// One declared collection of contents as the note reads it: its elements' geometry
/// when the index is rebuilt, and per-content views and behavior on demand (A-2, A-4).
/// Subclassed once per collection type, so elements are read through specialized code;
/// the note holds collections of different types side by side.
@MainActor
class ContentSource<ID: Hashable & Sendable> {
    /// Appends each element's ID and frame, in order, to the index being rebuilt.
    func append(into builder: inout ContentIndexBuilder<ID>, source: Int) {}
    func view(at offset: Int) -> AnyView { AnyView(EmptyView()) }
    /// The chunk symbol of `entries`, contents of this collection (A-2: typed views,
    /// erased once per chunk).
    func chunk(_ entries: [ChunkEntry<ID>], size: CGSize, context: ChunkContext<ID>) -> AnyView { AnyView(EmptyView()) }
    func isEditable(at offset: Int) -> Bool { false }
    /// Whether a tap edits the content (Stage 3o TT-1).
    func editsOnTap(at offset: Int) -> Bool { false }
    func resizeRule(at offset: Int) -> NoteResizeRule { NoteResizeRule() }
    func isConnectable(at offset: Int) -> Bool { false }
    /// The collection's connection areas (Stage 3e CN-2).
    var connectionAreas: (start: NoteConnectionArea, target: NoteConnectionArea) { (.ports, .content) }
    func isKeptLive(at offset: Int) -> Bool { false }
    func takesLiveInput(at offset: Int) -> Bool { false }
    /// Whether a motion also moves the element's size (Stage 3l M-3).
    func animatesSize(at offset: Int) -> Bool { false }
    /// Adds the IDs of loading contents (Stage 3f D-4); nothing when none are declared.
    func collectLoading(into ids: inout Set<ID>) {}
    func takesPencil(at offset: Int) -> Bool { false }
    /// Whether the content may be dropped into a slot (Stage 3k S-4).
    func fillsSlots(at offset: Int) -> Bool { false }
}

@MainActor
final class CollectionSource<Data: RandomAccessCollection, Content: View>: ContentSource<Data.Element.ID>
where Data.Element: Identifiable, Data.Element.ID: Sendable {

    let declaration: NoteContents<Data, Content>

    init(_ declaration: NoteContents<Data, Content>) {
        self.declaration = declaration
    }

    private func element(_ offset: Int) -> Data.Element {
        let data = declaration.data
        return data[data.index(data.startIndex, offsetBy: offset)]
    }

    override func append(into builder: inout ContentIndexBuilder<Data.Element.ID>, source: Int) {
        let frame = declaration.frame
        let rotation = declaration.rotation, parent = declaration.parent
        let isLocked = declaration.isLocked, isContainer = declaration.isContainer
        let isBehind = declaration.isBehindConnectors, heldAs = declaration.heldAs
        // Most collections declare none of these: their elements pay only for the frame.
        let declaresProperties = rotation != nil || parent != nil || isLocked != nil || isContainer != nil || isBehind != nil || heldAs != nil
        for (offset, element) in declaration.data.enumerated() {
            guard builder.append(element.id, frame: element[keyPath: frame], source: source, offset: offset),
                  declaresProperties else { continue }
            builder.appendProperties(
                rotation: rotation.map { CGFloat(element[keyPath: $0].radians) },
                parent: parent.map { element[keyPath: $0] },
                isLocked: isLocked?(element),
                isContainer: isContainer?(element),
                isBehindConnectors: isBehind?(element)
            )
            if let name = heldAs?(element) { builder.heldNames[builder.ids.count - 1] = name }
        }
    }

    override func view(at offset: Int) -> AnyView { AnyView(declaration.content(element(offset))) }
    override func chunk(_ entries: [ChunkEntry<Data.Element.ID>], size: CGSize, context: ChunkContext<Data.Element.ID>) -> AnyView {
        AnyView(ChunkView(entries: entries, size: size, declaration: declaration, context: context).equatable())
    }
    override func isEditable(at offset: Int) -> Bool { declaration.isEditable(element(offset)) }
    override func editsOnTap(at offset: Int) -> Bool { declaration.editsOnTap(element(offset)) }
    override func resizeRule(at offset: Int) -> NoteResizeRule { declaration.resizeRule(element(offset)) }
    override func isConnectable(at offset: Int) -> Bool { declaration.isConnectable(element(offset)) }
    override var connectionAreas: (start: NoteConnectionArea, target: NoteConnectionArea) {
        (declaration.connectionStart, declaration.connectionTarget)
    }
    override func isKeptLive(at offset: Int) -> Bool { declaration.isKeptLive(element(offset)) }
    override func takesLiveInput(at offset: Int) -> Bool { declaration.takesLiveInput(element(offset)) }
    override func animatesSize(at offset: Int) -> Bool { declaration.animatesSize(element(offset)) }
    override func collectLoading(into ids: inout Set<Data.Element.ID>) {
        guard let isLoading = declaration.isLoading else { return }
        for element in declaration.data where isLoading(element) { ids.insert(element.id) }
    }
    override func takesPencil(at offset: Int) -> Bool { declaration.takesPencil(element(offset)) }
    override func fillsSlots(at offset: Int) -> Bool { declaration.fillsSlots(element(offset)) }
}
