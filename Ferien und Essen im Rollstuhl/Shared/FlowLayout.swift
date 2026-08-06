import SwiftUI

/// Ordnet die Kinder von links nach rechts an und bricht bei Platzmangel
/// automatisch in die nächste Zeile um – so werden Filter-Chips nie abgeschnitten.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxBreite = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var zeilenHoehe: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxBreite, x > 0 {
                x = 0
                y += zeilenHoehe + spacing
                zeilenHoehe = 0
            }
            x += s.width + spacing
            zeilenHoehe = max(zeilenHoehe, s.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + zeilenHoehe)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX
        var y = bounds.minY
        var zeilenHoehe: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += zeilenHoehe + spacing
                zeilenHoehe = 0
            }
            v.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(s))
            x += s.width + spacing
            zeilenHoehe = max(zeilenHoehe, s.height)
        }
    }
}
