/// Who draws a live content and how its overlay row behaves: the table of the Stage 2j
/// contract, the same function as `Verification/Live/Live.tla` (`Owner`, `Mounted`,
/// `Visible`, `Hittable`).
struct LivePresentation: Sendable, Hashable {

    enum Owner: Sendable, Hashable {
        case canvas
        case overlay
    }

    let owner: Owner
    let isMounted: Bool
    var isVisible: Bool { owner == .overlay }
    let takesInput: Bool

    static func resolve(
        registered: Bool,
        hasPoster: Bool,
        policy: NoteLiveMountPolicy,
        editing: Bool,
        keep: Bool,
        input: Bool = false,
        latched: Bool,
        panning: Bool,
        sharp: Bool = true
    ) -> LivePresentation {
        let owner: Owner
        if !registered {
            owner = .canvas
        } else if !hasPoster {
            owner = .overlay
        } else if panning && !editing {
            owner = .canvas
        } else if editing || keep || input || latched || !sharp {
            // A poster that is not sharp for the zoom is captured again while the row
            // shows the live view, once the viewport is still (L-7).
            owner = .overlay
        } else {
            owner = .canvas
        }
        let visible = owner == .overlay
        return LivePresentation(
            owner: owner,
            isMounted: registered && (visible || policy == .persistent),
            // The live condition alone gives no input; the app's input condition does (L-2).
            takesInput: visible && (editing || input)
        )
    }
}
