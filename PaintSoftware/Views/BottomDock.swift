import SwiftUI

/// **The geometry the four bottom-docked options panels share** — Lasso/Select, Move, Add Text and
/// the compositor effect settings. TODO item (49), the owner 2026-09-05:
///
/// > *"the options panel that pops up on the bottom of the screen in lasso, move, add text, effect
/// > settings for compositor effects (that type of options panel UI) is too tall and obstructs your
/// > view. Make all of them wider and flatter. Additionally, make it move with the timeline
/// > expansion."*
///
/// Until now there was no shared anything: the four each spelled their own width (360, 560, 560 and
/// whatever the content came to) and their own card chrome, and `DrawingView.bottomDock` — the one
/// seam that did exist — floated the column a **hard-coded 100 points** above the bottom of the
/// canvas area against a timeline whose default height is 250. So the dock sat 150 points *inside*
/// the timeline before the artist had touched anything, which is the second half of the ask.
///
/// **This type is in the test target and the four panels are not**, which is the whole reason the
/// numbers live here rather than in the views: `BottomDockLogicTests` can hold the width rule and
/// the timeline anchor to their claims, and nothing in a SwiftUI body is reachable from a test.
enum BottomDock {

    /// What a panel takes when there is room for it. Wide enough that a slider row fits its label,
    /// its travel and its readout on **one line** — which is what buys the flatness, and buys it
    /// without shortening any slider: `EffectSettingsBar` gave a slider 532 points of travel over
    /// two lines at 560 wide, and gives it the same 532 over one line here.
    static let preferredWidth: CGFloat = 760

    /// Below this a panel stops shrinking and accepts being narrower than the canvas area — every
    /// control in these four still lays out here, and a panel that kept shrinking would start
    /// clipping them instead. It is the width `SelectPanel` shipped at.
    static let minimumWidth: CGFloat = 360

    /// Canvas left either side of the card at `preferredWidth`, so a docked panel never reads as a
    /// full-bleed sheet.
    static let sideMargin: CGFloat = 16

    /// Air between the dock's bottom edge and the top of the timeline. Small on purpose: the point
    /// is that the two touch rather than overlap.
    static let timelineGap: CGFloat = 8

    /// The ceiling on a panel's own scrolling region — `EffectSettingsBar`'s old `maxRowsHeight`, lifted
    /// here so the text panel takes the same one. It is a **ceiling, not a height**: a panel with
    /// two sliders is as short as two sliders (`ContentHeightCap`).
    ///
    /// 260 rather than the 300 it was. Two things set it and they pull opposite ways: Levels, the
    /// tallest all-slider effect, is five one-line rows and wants ~195, and the text panel is a
    /// fixed list of eleven controls that scrolls at any height and wants as much as it can get
    /// without becoming the thing the owner complained about. MEASURED on the simulator: at 220 the
    /// text panel cut its fourth row in half at the card's rounded edge, which reads as broken
    /// rather than as scrollable.
    static let maxScrollHeight: CGFloat = 260

    /// A docked row's own insets, and the two fixed columns a **one-line slider row** puts either
    /// side of its slider: the label (with its animated-channel marker) on the left, the live
    /// readout on the right.
    ///
    /// Fixed rather than intrinsic so every slider in a panel starts and ends on the same two
    /// verticals — thirteen effects' worth of labels differ in length, and a ragged left edge on a
    /// column of sliders reads as a column of unrelated controls.
    static let rowHorizontalPadding: CGFloat = 14
    static let rowSpacing: CGFloat = 10
    static let sliderLabelWidth: CGFloat = 128
    static let sliderReadoutWidth: CGFloat = 52

    /// **What a slider actually has to travel in**, once the fold has taken its two columns.
    ///
    /// This is the number the flatness rests on, and it is why `preferredWidth` is what it is: the
    /// two-line row at 560 wide gave a slider **532 points** (560 less 14 either side), and the
    /// one-line row has to give it no less, or "flatter" would have been bought by making every
    /// control worse. `BottomDockLogicTests` holds it to that.
    static var inlineSliderTravel: CGFloat {
        preferredWidth - 2 * rowHorizontalPadding - sliderLabelWidth - sliderReadoutWidth - 2 * rowSpacing
    }

    /// How wide the card is in a canvas area `available` points across.
    ///
    /// Three regimes and the middle one is the point: on the owner's iPad it is `preferredWidth`,
    /// on a narrow split view it gives the margins back before it gives up any width, and it never
    /// goes below `minimumWidth` however little room there is.
    static func width(in available: CGFloat) -> CGFloat {
        max(minimumWidth, min(preferredWidth, available - 2 * sideMargin))
    }

    /// **Where the card's leading edge sits in the `room` it is given** — centred while it fits, and at
    /// `sideMargin` once it does not.
    ///
    /// The second half is the point. The room is the canvas area less what the open layer rail and its
    /// options panel take (`DrawingView.dockClearance`), and on a portrait 9th-generation iPad that is 146
    /// points against a card that will not go below `minimumWidth`. Centred on a room it does not fit, the
    /// card hung 107 points off *both* sides: its left half stood outside the window, a gradient stop's
    /// swatch at x = -32 with no way to reach it. A card that cannot narrow further starts at the margin
    /// and runs on over the rail's leading edge instead, and stands above it where the two meet
    /// (`standsAbove`).
    static func leadingInset(cardWidth: CGFloat, in room: CGFloat) -> CGFloat {
        max(sideMargin, (room - cardWidth) / 2)
    }

    /// The coordinate space the card and what it may stand above report their frames in: the canvas area.
    static let areaSpace = "bottomDock.area"

    /// **Whether the card meets the layer rail or its options panel, and so must stand above it** — the one
    /// rule that orders the dock against the rail, for every card and none by name. A card that cannot narrow
    /// into the room beside the rail (the Move bar at its full width; an effect's bar on a window too narrow
    /// for it and the options) runs on over it, and beneath the rail a control of its takes no touch: the Move
    /// bar's Done, a slider's top of range.
    ///
    /// **Rectangles that meet, not columns that share an x-range**, because the options panel is as tall as
    /// its rows and the bar is at the foot of the window: on a 9th-generation iPad upright they share their
    /// columns and are 300 points apart, and a bar lifted over the whole strip anyway stands over the
    /// timeline's menus, which hang upward from its bar over the canvas and which the dock is otherwise under —
    /// the onion-skin panel's Resolution picker was under the effect bar's card (`52dc221`: the Select card did
    /// that to the graph editor's channel list).
    static func standsAbove(_ frames: BottomDockOverlapKey.Frames) -> Bool {
        frames.rails.contains { $0.intersects(frames.card) }
    }

    /// How far above the bottom of the canvas area the dock's own bottom edge sits, given how much
    /// of that area the timeline currently occupies.
    ///
    /// **`occupiedHeight` is the timeline's *rendered* height, not its `timelineHeight` state** —
    /// `AnimationTimeline` reports it through `TimelineOccupiedHeightKey`, so there is no second copy
    /// of the timeline's own arithmetic to drift.
    static func bottomInset(clearing occupiedHeight: CGFloat) -> CGFloat {
        max(0, occupiedHeight) + timelineGap
    }

    /// **How much of the canvas area's bottom is under chrome** — the timeline, and the docked card
    /// riding on it when there is one (`BottomDockCardHeightKey`). The canvas extends beneath both,
    /// so this is the strip of it the artist cannot see: what the canvas draws for the artist to
    /// read keeps clear of it (`RotationReadoutView`).
    ///
    /// **The full width of the area, though the card is narrower**: one rectangle is one rule, and the
    /// strip beside a 760-point card is not worth a second.
    /// **The card in the Select panel's place** (FIGURE_3D.md §5.6, §5.8): the 3D bar whenever a 3D session is live
    /// (the Move tool's on a 3D layer, whatever panel is open), else the Select panel while it is open; neither while a
    /// piece floats (the Move bar's).
    enum SelectPlace: Equatable { case selectPanel, scene3DBar }

    static func selectPlace(selectPanelOpen: Bool, pieceFloating: Bool, scene3DSelected: Bool) -> SelectPlace? {
        guard !pieceFloating else { return nil }
        if scene3DSelected { return .scene3DBar }
        return selectPanelOpen ? .selectPanel : nil
    }

    static func coveredBottom(timeline occupiedHeight: CGFloat, card cardHeight: CGFloat,
                              keyboard keyboardCovered: CGFloat = 0) -> CGFloat {
        cardHeight > 0 ? dockInset(clearing: occupiedHeight, keyboardCovers: keyboardCovered) + cardHeight
                       : max(0, occupiedHeight)
    }

    /// **How far the dock stands above the bottom of the area: over the timeline, and over the software keyboard
    /// while one covers that much of the area's bottom** (the Text card, whose Size slider the keyboard otherwise
    /// sits on in landscape, where it is half the screen: the owner's iPad, 1080 x 810, keyboard top at row ~0.5).
    /// `keyboardCovered` is what the keyboard's reported frame covers (`UIView.keyboardOverlap`), never a number
    /// written here; zero when it is away, which is the timeline's inset alone.
    static func dockInset(clearing occupiedHeight: CGFloat, keyboardCovers keyboardCovered: CGFloat = 0) -> CGFloat {
        max(bottomInset(clearing: occupiedHeight), keyboardCovered > 0 ? keyboardCovered + timelineGap : 0)
    }
}

/// The rendered height of the timeline, reported up to `DrawingView` so the bottom dock can ride on
/// top of it. See `BottomDock.bottomInset`.
struct TimelineOccupiedHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// **Whether one of the timeline's anchored menus is up**, reported by `AnimationTimeline` to `DrawingView`, which
/// then stands the timeline's column above the dock and the rail. The menus hang upward from the panel over the
/// canvas and are the one thing the dock must never cover, however far it has been lifted (`BottomDock.standsAbove`):
/// in landscape an effect bar's card meets the rail, so the dock is lifted over it, and with the order the lift
/// alone gives the onion-skin panel's Resolution picker was under the card.
struct TimelineMenuOpenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// Where the docked card is, and where the layer rail and the options panel hanging off it are, in the canvas
/// area (`BottomDock.areaSpace`) — reported by `bottomDockCard` and `underBottomDockCards` to `DrawingView`,
/// which stands the dock above the rail while `BottomDock.standsAbove` holds. A preference because the
/// frames are the rendered result of three layers' own layout and the order is a sibling's.
struct BottomDockOverlapKey: PreferenceKey {
    struct Frames: Equatable {
        var card = CGRect.null
        var rails: [CGRect] = []
    }
    static let defaultValue = Frames()
    static func reduce(value: inout Frames, nextValue: () -> Frames) {
        let next = nextValue()
        value.card = value.card.union(next.card)
        value.rails += next.rails
    }
}

/// The rendered height of the docked card, summed over the cards on screen — reported by
/// `bottomDockCard` to `DrawingView`, which hands `BottomDock.coveredBottom` to the canvas.
struct BottomDockCardHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value += nextValue()
    }
}

extension View {
    /// The card chrome a docked options panel wears. **One definition for every docked panel**, which is what
    /// the owner's *"make all of them"* asks for — before this, three of them painted a near-identical
    /// but not identical chain (0.9 / 0.9 / 0.95 opacity, radius 14 / 14 / 16, and the Move bar had
    /// neither the hairline nor the shadow).
    ///
    /// **And the card takes every touch that lands on it, wherever on it that is.** SwiftUI hit-tests
    /// a view only where something interactive is, and a card's own background is not: a tap on a
    /// label, or on the padding between controls, used to fall through to the canvas under the card —
    /// MEASURED on the Move, effect, transform-settings and gradient panels, where it drew a brush
    /// dot, baked the floating piece, closed the layer rail or closed the session the card belongs to.
    /// (Select's and Text's own content already took such a touch.)
    /// An empty tap gesture over the card's own shape claims those touches. **Simultaneous, not the
    /// plain `onTapGesture`**: that one is an ancestor gesture every control's own has to win against,
    /// and the colour wheel's disc — a zero-distance drag that reads its own taps — lost its double-tap
    /// reset to it (`ColorWheelsUITests`). The simultaneous one claims the touch and leaves every
    /// gesture inside to run as it did. It is here because this is the one modifier every docked panel
    /// wears, so no panel can forget it.
    ///
    /// `bottomDock.card` is the card's own frame for a test to read, which no panel exposes any other
    /// way.
    func bottomDockCard(width: CGFloat) -> some View {
        self
            .frame(width: width)
            .background(Color.black.opacity(0.92))
            .cornerRadius(14)
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .simultaneousGesture(TapGesture())
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
            .background(cardFrameProbe)
            .background(GeometryReader { proxy in
                Color.clear
                    .preference(key: BottomDockCardHeightKey.self, value: proxy.size.height)
                    .preference(key: BottomDockOverlapKey.self,
                                value: .init(card: proxy.frame(in: .named(BottomDock.areaSpace))))
            })
    }

    /// **Marks this view as one a docked card stands above wherever they meet** — the layer rail and the
    /// options panels hanging off it (`BottomDock.standsAbove`). Measured, so there is no second copy of
    /// where the rail is to drift from the layout that put it there.
    func underBottomDockCards() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: BottomDockOverlapKey.self,
                                   value: .init(rails: [proxy.frame(in: .named(BottomDock.areaSpace))]))
        })
    }

    /// The card's own frame, for a test to read — `bottomDock.floor`'s device. A container identifier
    /// would report the union of its children's frames and stamp itself onto them, so this is a
    /// separate, empty, untouchable element the card's own size.
    private var cardFrameProbe: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("bottomDock.card")
    }
}
