# swift-note engineering guide

## Declarative API

- Follow [SPEC.md](SPEC.md) and the owning module's contract. Initializers of note declarations take content and its structural bindings, such as the collection, frame or connection, label and view builder.
- Put appearance and optional behavior on the declaration that owns them as chainable, value-returning modifiers. Keep per-collection attributes on the collection and note-wide behavior on the note. Use concrete types through the result builder.
- Offer a fixed value and an element resolver for attributes that vary per element. Preserve independent settings when composing modifiers. The last assignment to a given attribute wins.
- Keep construction lazy. Resolve attributes at the owning declaration boundary. Drawing, geometry, indexing and hit testing consume the same resolved values. Keep style value types available for geometry and existing callers.
- Use the modifier form in new examples and previews. Cover default, fixed, data-dependent and repeated settings, independent copies and compatibility with existing declarations in focused tests. Verify rendering or input when changing their paths.
