/// Type checks each connector attribute independently of the surrounding modifier chain.
///
/// A resolver produces a single value of the attribute's type. The builder keeps
/// shorthand members, literals and optional comparisons local to that resolver.
@resultBuilder
public enum NoteConnectorValueBuilder<Value> {
    /// Gives the expression the expected attribute type.
    public static func buildExpression(_ value: Value) -> Value { value }

    /// Returns the single value of the resolver.
    public static func buildBlock(_ value: Value) -> Value { value }

    /// Returns the value selected by the first branch.
    public static func buildEither(first value: Value) -> Value { value }

    /// Returns the value selected by the second branch.
    public static func buildEither(second value: Value) -> Value { value }
}
