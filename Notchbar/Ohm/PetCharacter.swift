/// Who lives on the desktop. Each one acts out the same moods with the same props. The
/// gadgets wear their faces on a screen in the same spot, so only the body around it changes; the creatures
/// are drawn in OhmCreatures.swift.
enum PetCharacter: String, CaseIterable, Identifiable {
    /// A cream pocket radio with one antenna and a grille.
    case ohm
    /// A wood-cased television with rabbit ears.
    case volt
    /// Static, an orange tabby cat. (`static` is a Swift keyword.)
    case fuzz = "static"
    /// A jellyfish that glows from inside.
    case lumen

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ohm: return "Ohm"
        case .volt: return "Volt"
        case .fuzz: return "Static"
        case .lumen: return "Lumen"
        }
    }

    /// For Settings.
    var blurb: String {
        switch self {
        case .ohm: return "a pocket radio"
        case .volt: return "a rabbit-eared television"
        case .fuzz: return "an orange tabby cat"
        case .lumen: return "a glowing jellyfish"
        }
    }
}
