/// Who lives on the desktop. Each one acts out the same moods with the same props, and wears its face on a
/// screen in the same spot, so only the body around it changes.
enum PetCharacter: String, CaseIterable, Identifiable {
    /// A cream pocket radio with one antenna and a grille.
    case ohm
    /// A wood-cased television with rabbit ears.
    case volt
    /// A round blue alarm clock with two bells.
    case amp

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ohm: return "Ohm"
        case .volt: return "Volt"
        case .amp: return "Amp"
        }
    }

    /// For Settings.
    var blurb: String {
        switch self {
        case .ohm: return "a pocket radio"
        case .volt: return "a rabbit-eared television"
        case .amp: return "an alarm clock"
        }
    }
}
