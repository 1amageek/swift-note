import SwiftUI

/// A collection of connectors between contents. Each element supplies its endpoints,
/// joints and optional label. Missing endpoints produce `NoteIssue.danglingConnector`.
///
/// ```swift
/// NoteConnectors(links, connection: \.connection, label: \.title)
///     .stroke(.gray, lineWidth: 2)
///     .targetMark(.openArrow)
/// ```
public struct NoteConnectors<Data: RandomAccessCollection>: NoteContent
where Data.Element: Identifiable, Data.Element.ID: Sendable {

    /// The shared identifier type of contents and connectors.
    public typealias ID = Data.Element.ID

    /// The links in drawing order.
    private let data: Data
    /// The path to each link's endpoints and joints.
    private let connection: KeyPath<Data.Element, NoteConnection<ID>>
    /// The appearance before applying collection modifiers.
    private let baseStyle: (Data.Element) -> NoteConnectorStyle

    /// Creates connectors with default appearance or a shared geometry style per link.
    public init(
        _ data: Data,
        connection: KeyPath<Data.Element, NoteConnection<ID>>,
        style: @escaping (Data.Element) -> NoteConnectorStyle = { _ in NoteConnectorStyle() }
    ) {
        self.data = data
        self.connection = connection
        self.baseStyle = style
    }

    /// Creates connectors whose labels may be absent.
    public init(
        _ data: Data,
        connection: KeyPath<Data.Element, NoteConnection<ID>>,
        label: KeyPath<Data.Element, String?>
    ) {
        self.init(data, connection: connection) { NoteConnectorStyle(label: $0[keyPath: label]) }
    }

    /// Creates connectors with a label on each link.
    public init(
        _ data: Data,
        connection: KeyPath<Data.Element, NoteConnection<ID>>,
        label: KeyPath<Data.Element, String>
    ) {
        self.init(data, connection: connection) { NoteConnectorStyle(label: $0[keyPath: label]) }
    }

    // One slot per attribute keeps only the last resolver, even for long chains.
    /// Override for the path between endpoints.
    private var routeValue: ((Data.Element) -> NoteConnectorStyle.Route)?
    /// Override for the corner radius in world units.
    private var cornerRadiusValue: ((Data.Element) -> CGFloat)?
    /// Override for the reach of curved control points.
    private var curvatureValue: ((Data.Element) -> NoteConnectorStyle.Curvature)?
    /// Override for the line color.
    private var strokeValue: ((Data.Element) -> Color)?
    /// Override for the line width.
    private var lineWidthValue: ((Data.Element) -> CGFloat)?
    /// Override for the dash lengths, empty for a solid line.
    private var dashValue: ((Data.Element) -> [CGFloat])?
    /// Override for the dash speed toward the target, negative toward the source.
    private var dashSpeedValue: ((Data.Element) -> CGFloat)?
    /// Override for the mark at the source.
    private var sourceMarkValue: ((Data.Element) -> NoteConnectorStyle.EndMark)?
    /// Override for the mark at the target.
    private var targetMarkValue: ((Data.Element) -> NoteConnectorStyle.EndMark)?
    /// Override for the units of line width, dashes, dash speed and open arrows.
    private var lineScaleValue: ((Data.Element) -> NoteConnectorStyle.Scale)?
    /// Override for the label font.
    private var labelFontValue: ((Data.Element) -> Font)?
    /// Override for the text color, with nil inheriting the line color.
    private var labelColorValue: ((Data.Element) -> Color?)?
    /// Override for the label background, with nil removing the box.
    private var labelBackgroundValue: ((Data.Element) -> Color?)?
    /// Override for the segment carrying the label.
    private var labelPlacementValue: ((Data.Element) -> NoteConnectorStyle.LabelPlacement)?
    /// Override for the units of the label size.
    private var labelScaleValue: ((Data.Element) -> NoteConnectorStyle.Scale)?

    /// Resolves one record per element in declaration order.
    ///
    /// - Complexity: O(n) in the number of connectors.
    @MainActor public func _declare(into declaration: inout NoteDeclaration<ID>) {
        for element in data {
            let record = ConnectorRecord(
                id: element.id, connection: element[keyPath: connection], style: resolvedStyle(for: element)
            )
            declaration.connectors.append(record)
        }
    }

    /// Returns the style used to draw the supplied element, including all overrides.
    ///
    /// Use this style with ``NoteConnectorGeometry``. Each call evaluates the base
    /// style and the last resolver for each overridden attribute. Keep their inputs
    /// stable between measuring and drawing. The element need not be in the collection.
    ///
    /// - Complexity: O(1) plus the cost of the resolvers.
    @MainActor public func resolvedStyle(for element: Data.Element) -> NoteConnectorStyle {
        var style = baseStyle(element)
        if let routeValue { style.route = routeValue(element) }
        if let cornerRadiusValue { style.cornerRadius = NoteConnectorStyle.normalizedRadius(cornerRadiusValue(element)) }
        if let curvatureValue { style.curvature = curvatureValue(element) }
        if let strokeValue { style.color = strokeValue(element) }
        if let lineWidthValue { style.lineWidth = lineWidthValue(element) }
        if let dashValue { style.dash = dashValue(element) }
        if let dashSpeedValue { style.dashSpeed = NoteConnectorStyle.normalizedSpeed(dashSpeedValue(element)) }
        if let sourceMarkValue { style.sourceMark = sourceMarkValue(element) }
        if let targetMarkValue { style.targetMark = targetMarkValue(element) }
        if let lineScaleValue { style.lineScalesWithZoom = lineScaleValue(element) == .world }
        if let labelFontValue { style.labelFont = labelFontValue(element) }
        if let labelColorValue { style.labelColor = labelColorValue(element) }
        if let labelBackgroundValue { style.labelBackground = labelBackgroundValue(element) }
        if let labelPlacementValue { style.labelPlacement = labelPlacementValue(element) }
        if let labelScaleValue { style.labelScalesWithZoom = labelScaleValue(element) == .world }
        return style
    }

    /// Sets the path between endpoints.
    public func route(_ value: NoteConnectorStyle.Route) -> Self {
        route { _ in value }
    }

    /// Resolves the path between endpoints per connector.
    public func route(
        @NoteConnectorValueBuilder<NoteConnectorStyle.Route> by resolve: @escaping (Data.Element) -> NoteConnectorStyle.Route
    ) -> Self {
        var copy = self
        copy.routeValue = resolve
        return copy
    }

    /// Sets the corner radius in world units.
    public func cornerRadius(_ value: CGFloat) -> Self {
        cornerRadius { _ in value }
    }

    /// Resolves the corner radius in world units per connector.
    public func cornerRadius(
        @NoteConnectorValueBuilder<CGFloat> by resolve: @escaping (Data.Element) -> CGFloat
    ) -> Self {
        var copy = self
        copy.cornerRadiusValue = resolve
        return copy
    }

    /// Sets control reach to the greater of the minimum and the scaled segment length.
    public func curvature(minimum: CGFloat, factor: CGFloat) -> Self {
        curvature(.init(minimum: minimum, factor: factor))
    }

    /// Sets the reach of curved control points.
    public func curvature(_ value: NoteConnectorStyle.Curvature) -> Self {
        curvature { _ in value }
    }

    /// Resolves the reach of curved control points per connector.
    public func curvature(
        @NoteConnectorValueBuilder<NoteConnectorStyle.Curvature> by resolve: @escaping (Data.Element) -> NoteConnectorStyle.Curvature
    ) -> Self {
        var copy = self
        copy.curvatureValue = resolve
        return copy
    }

    /// Sets both line color and width.
    public func stroke(_ color: Color, lineWidth: CGFloat) -> Self {
        stroke(color).lineWidth(lineWidth)
    }

    /// Sets the line color.
    public func stroke(_ value: Color) -> Self {
        stroke { _ in value }
    }

    /// Resolves the line color per connector.
    public func stroke(
        @NoteConnectorValueBuilder<Color> by resolve: @escaping (Data.Element) -> Color
    ) -> Self {
        var copy = self
        copy.strokeValue = resolve
        return copy
    }

    /// Sets the line width.
    public func lineWidth(_ value: CGFloat) -> Self {
        lineWidth { _ in value }
    }

    /// Resolves the line width per connector.
    public func lineWidth(
        @NoteConnectorValueBuilder<CGFloat> by resolve: @escaping (Data.Element) -> CGFloat
    ) -> Self {
        var copy = self
        copy.lineWidthValue = resolve
        return copy
    }

    /// Sets both dash lengths and speed.
    public func dash(_ lengths: [CGFloat], speed: CGFloat) -> Self {
        dash(lengths).dashSpeed(speed)
    }

    /// Sets the dash lengths, empty for a solid line.
    public func dash(_ value: [CGFloat]) -> Self {
        dash { _ in value }
    }

    /// Resolves the dash lengths, empty for a solid line per connector.
    public func dash(
        @NoteConnectorValueBuilder<[CGFloat]> by resolve: @escaping (Data.Element) -> [CGFloat]
    ) -> Self {
        var copy = self
        copy.dashValue = resolve
        return copy
    }

    /// Sets the dash speed toward the target, negative toward the source.
    public func dashSpeed(_ value: CGFloat) -> Self {
        dashSpeed { _ in value }
    }

    /// Resolves the dash speed toward the target, negative toward the source per connector.
    public func dashSpeed(
        @NoteConnectorValueBuilder<CGFloat> by resolve: @escaping (Data.Element) -> CGFloat
    ) -> Self {
        var copy = self
        copy.dashSpeedValue = resolve
        return copy
    }

    /// Sets the mark at the source.
    public func sourceMark(_ value: NoteConnectorStyle.EndMark) -> Self {
        sourceMark { _ in value }
    }

    /// Resolves the mark at the source per connector.
    public func sourceMark(
        @NoteConnectorValueBuilder<NoteConnectorStyle.EndMark> by resolve: @escaping (Data.Element) -> NoteConnectorStyle.EndMark
    ) -> Self {
        var copy = self
        copy.sourceMarkValue = resolve
        return copy
    }

    /// Sets the mark at the target.
    public func targetMark(_ value: NoteConnectorStyle.EndMark) -> Self {
        targetMark { _ in value }
    }

    /// Resolves the mark at the target per connector.
    public func targetMark(
        @NoteConnectorValueBuilder<NoteConnectorStyle.EndMark> by resolve: @escaping (Data.Element) -> NoteConnectorStyle.EndMark
    ) -> Self {
        var copy = self
        copy.targetMarkValue = resolve
        return copy
    }

    /// Sets the units of line width, dashes, dash speed and open arrows.
    public func lineScale(_ value: NoteConnectorStyle.Scale) -> Self {
        lineScale { _ in value }
    }

    /// Resolves the units of line width, dashes, dash speed and open arrows per connector.
    public func lineScale(
        @NoteConnectorValueBuilder<NoteConnectorStyle.Scale> by resolve: @escaping (Data.Element) -> NoteConnectorStyle.Scale
    ) -> Self {
        var copy = self
        copy.lineScaleValue = resolve
        return copy
    }

    /// Sets the label font.
    public func labelFont(_ value: Font) -> Self {
        labelFont { _ in value }
    }

    /// Resolves the label font per connector.
    public func labelFont(
        @NoteConnectorValueBuilder<Font> by resolve: @escaping (Data.Element) -> Font
    ) -> Self {
        var copy = self
        copy.labelFontValue = resolve
        return copy
    }

    /// Sets the text color, with nil inheriting the line color.
    public func labelColor(_ value: Color?) -> Self {
        labelColor { _ in value }
    }

    /// Resolves the text color, with nil inheriting the line color per connector.
    public func labelColor(
        @NoteConnectorValueBuilder<Color?> by resolve: @escaping (Data.Element) -> Color?
    ) -> Self {
        var copy = self
        copy.labelColorValue = resolve
        return copy
    }

    /// Sets the label background, with nil removing the box.
    public func labelBackground(_ value: Color?) -> Self {
        labelBackground { _ in value }
    }

    /// Resolves the label background, with nil removing the box per connector.
    public func labelBackground(
        @NoteConnectorValueBuilder<Color?> by resolve: @escaping (Data.Element) -> Color?
    ) -> Self {
        var copy = self
        copy.labelBackgroundValue = resolve
        return copy
    }

    /// Sets the segment carrying the label.
    public func labelPlacement(_ value: NoteConnectorStyle.LabelPlacement) -> Self {
        labelPlacement { _ in value }
    }

    /// Resolves the segment carrying the label per connector.
    public func labelPlacement(
        @NoteConnectorValueBuilder<NoteConnectorStyle.LabelPlacement> by resolve: @escaping (Data.Element) -> NoteConnectorStyle.LabelPlacement
    ) -> Self {
        var copy = self
        copy.labelPlacementValue = resolve
        return copy
    }

    /// Sets the units of the label size.
    public func labelScale(_ value: NoteConnectorStyle.Scale) -> Self {
        labelScale { _ in value }
    }

    /// Resolves the units of the label size per connector.
    public func labelScale(
        @NoteConnectorValueBuilder<NoteConnectorStyle.Scale> by resolve: @escaping (Data.Element) -> NoteConnectorStyle.Scale
    ) -> Self {
        var copy = self
        copy.labelScaleValue = resolve
        return copy
    }
}
