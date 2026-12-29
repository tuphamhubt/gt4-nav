import SwiftUI

extension TurnKind {
    var symbol: String {
        switch self {
        case .depart, .straight: return "arrow.up"
        case .slightLeft, .keepLeft: return "arrow.up.left"
        case .left: return "arrow.turn.up.left"
        case .sharpLeft: return "arrow.turn.left.down"
        case .slightRight, .keepRight: return "arrow.up.right"
        case .right: return "arrow.turn.up.right"
        case .sharpRight: return "arrow.turn.right.down"
        case .uTurn: return "arrow.uturn.down"
        case .roundabout: return "arrow.counterclockwise"
        case .ferry: return "ferry"
        case .arrive: return "mappin.and.ellipse"
        }
    }
}

struct TurnArrow: View {
    var kind: TurnKind
    var size: CGFloat

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size, weight: .bold))
            .frame(width: size * 1.35, height: size * 1.25)
            .accessibilityLabel(kind.phrase)
    }
}
