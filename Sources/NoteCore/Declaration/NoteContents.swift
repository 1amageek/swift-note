import SwiftUI

/// A collection of contents placed at the frames of its elements (Stage 3a A-1): the
/// note reads each element's `id` and the frame at `frame`, and builds `content` only
/// for contents near the visible region.
///
/// ```swift
/// NoteContents(cards, frame: \.frame) { card in CardView(card) }
///     .editable { $0.isText }
/// ```
public struct NoteContents<Data: RandomAccessCollection, Content: View>: NoteContent
where Data.Element: Identifiable, Data.Element.ID: Sendable {

    public typealias ID = Data.Element.ID

    let data: Data
    let frame: KeyPath<Data.Element, CGRect>
    let content: (Data.Element) -> Content
    var isEditable: (Data.Element) -> Bool = { _ in false }
    var editsOnTap: (Data.Element) -> Bool = { _ in false }
    var resizeRule: (Data.Element) -> NoteResizeRule = { _ in NoteResizeRule() }
    var isConnectable: (Data.Element) -> Bool = { _ in false }
    var connectionStart: NoteConnectionArea = .ports
    var connectionTarget: NoteConnectionArea = .content
    var isKeptLive: (Data.Element) -> Bool = { _ in false }
    var takesLiveInput: (Data.Element) -> Bool = { _ in false }
    var takesPencil: (Data.Element) -> Bool = { _ in false }
    var rotation: KeyPath<Data.Element, Angle>?
    var parent: KeyPath<Data.Element, ID?>?
    var isLocked: ((Data.Element) -> Bool)?
    var animatesSize: (Data.Element) -> Bool = { _ in false }
    var isContainer: ((Data.Element) -> Bool)?
    var isBehindConnectors: ((Data.Element) -> Bool)?
    var isLoading: ((Data.Element) -> Bool)?
    var heldAs: ((Data.Element) -> String?)?
    var fillsSlots: (Data.Element) -> Bool = { _ in false }

    public init(
        _ data: Data,
        frame: KeyPath<Data.Element, CGRect>,
        @ViewBuilder content: @escaping (Data.Element) -> Content
    ) {
        self.data = data
        self.frame = frame
        self.content = content
    }

    @MainActor public func _declare(into declaration: inout NoteDeclaration<ID>) {
        declaration.sources.append(CollectionSource(self))
    }

    /// Decides per content whether a double click edits it. None is editable by default.
    public func editable(_ isEditable: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.isEditable = isEditable
        return copy
    }

    /// Decides per editable content whether a tap edits it too (Stage 3o TT-1): a tap after
    /// which it is the only selected content makes it the edited content, with
    /// `noteEditingStartTapCount == 1`. A table edited this way shows its rows and columns to
    /// select, and edits a cell's text on a double tap. None does by default.
    public func editsOnTap(_ condition: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.editsOnTap = condition
        return copy
    }

    /// Decides per content whether and how far it can be resized. Contents are
    /// resizable with a 16-point minimum by default.
    public func resizeRule(_ rule: @escaping (Data.Element) -> NoteResizeRule) -> NoteContents {
        var copy = self
        copy.resizeRule = rule
        return copy
    }

    /// Decides per content whether it starts and ends connections. None does by default.
    /// A drag from a start area to a target area of another content reports
    /// `NoteEdit.connect` when the note's connection rule accepts it.
    ///
    /// - Parameters:
    ///   - start: where a drag starts a connection (Stage 3e CN-2): the ports of the only
    ///     selected content and the handles contents declare (the default), the border of
    ///     any of the collection's contents, or anywhere on them.
    ///   - target: where a drag over one of the collection's contents ends on it: anywhere
    ///     on it (the default), only at its ports, or only along its border.
    public func connectable(
        start: NoteConnectionArea = .ports,
        target: NoteConnectionArea = .content,
        _ isConnectable: @escaping (Data.Element) -> Bool
    ) -> NoteContents {
        var copy = self
        copy.isConnectable = isConnectable
        copy.connectionStart = start
        copy.connectionTarget = target
        return copy
    }

    /// Tells the note which contents' data is still resolving (Stage 3f D-4); the content
    /// view shows its own loading state. The note stores no live poster of a loading
    /// content (its live view stays after an interaction until loading ends), and
    /// snapshots list it as incomplete.
    public func loading(_ isLoading: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.isLoading = isLoading
        return copy
    }

    /// Keeps a content's `LiveNode` live (its real view shown above the Canvas) while
    /// the condition holds, for example while a video plays. A content kept live does
    /// not take input unless it is edited; when the condition ends, a fresh poster is
    /// taken before the Canvas draws it again (L-3).
    public func live(_ condition: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.isKeptLive = condition
        return copy
    }

    /// Keeps a content's `LiveNode` live and lets its real view take input while the
    /// condition holds, without editing it: the user operates the view itself, for example a
    /// video player's own controls. Presses on it reach the view, not the note (they select,
    /// move and tap nothing); its drag region (`noteDragRegion()`) moves it (SPEC, Stage 2j).
    public func liveInput(_ condition: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.takesLiveInput = condition
        return copy
    }

    /// Rotates each content about its frame's center (Stage 3b RT-1); the frame is the
    /// unrotated frame. Drawing, hit testing, selection, resize, ports and containment
    /// follow the rotation. The note never changes it: the app rotates contents in its
    /// data, with its own controls (RT-9).
    public func rotation(_ angle: KeyPath<Data.Element, Angle>) -> NoteContents {
        var copy = self
        copy.rotation = angle
        return copy
    }

    /// Each content's container (Stage 3b G-1): a content moves with its container, is
    /// deleted with it, and is hit before it. Links to missing contents or in a cycle are
    /// ignored and reported.
    public func parent(_ parent: KeyPath<Data.Element, ID?>) -> NoteContents {
        var copy = self
        copy.parent = parent
        return copy
    }

    /// Contents that accept contents dropped into them (Stage 3b G-3).
    public func container(_ isContainer: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.isContainer = isContainer
        return copy
    }

    /// The name a content's parent holds it under (Stage 3k S-2): the content is placed in
    /// the parent's slot that holds that name. Read for every element when the app's data
    /// changes, so it should only read the element.
    public func heldAs(_ name: @escaping (Data.Element) -> String?) -> NoteContents {
        var copy = self
        copy.heldAs = name
        return copy
    }

    /// Contents the user may drop into another content's slot (Stage 3k S-4). None is by
    /// default.
    public func fillsSlots(_ condition: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.fillsSlots = condition
        return copy
    }

    /// Contents drawn behind the connectors (Stage 2b Z-1), for example containers and
    /// areas that connectors cross; a press on a connector over one hits the connector.
    /// None is by default: connectors are behind every content. Read for every element when
    /// the app's data changes, so it should only read the element.
    public func behindConnectors(_ isBehind: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.isBehindConnectors = isBehind
        return copy
    }

    /// Whether a motion to new frames (`noteFrameAnimation`) also moves the element's size.
    /// By default a content has its new size at once, so it is laid out once; a size that
    /// moves is laid out for every step.
    public func animatesSize(_ animatesSize: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.animatesSize = animatesSize
        return copy
    }

    /// Locked contents (Stage 3b L-1, L-2) can be selected but not moved, resized,
    /// deleted, edited, or moved into or out of a container; a locked container locks its
    /// members.
    public func locked(_ isLocked: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.isLocked = isLocked
        return copy
    }

    /// Contents that take Apple Pencil input themselves (for example a widget with its own
    /// controls): input extensions leave Pencil touches that begin on them to the content.
    public func takesPencil(_ condition: @escaping (Data.Element) -> Bool) -> NoteContents {
        var copy = self
        copy.takesPencil = condition
        return copy
    }
}

/// A collection of connectors between contents (Stage 2h): each element names its two ends
/// in `connection`; `style` decides its look. A connector whose end is not a present
/// content is not drawn and is reported as `NoteIssue.danglingConnector`.
public struct NoteConnectors<Data: RandomAccessCollection>: NoteContent
where Data.Element: Identifiable, Data.Element.ID: Sendable {

    public typealias ID = Data.Element.ID

    let data: Data
    let connection: KeyPath<Data.Element, NoteConnection<ID>>
    let style: (Data.Element) -> NoteConnectorStyle

    public init(
        _ data: Data,
        connection: KeyPath<Data.Element, NoteConnection<ID>>,
        style: @escaping (Data.Element) -> NoteConnectorStyle = { _ in NoteConnectorStyle() }
    ) {
        self.data = data
        self.connection = connection
        self.style = style
    }

    @MainActor public func _declare(into declaration: inout NoteDeclaration<ID>) {
        for element in data {
            declaration.connectors.append(ConnectorRecord(id: element.id, connection: element[keyPath: connection], style: style(element)))
        }
    }
}
