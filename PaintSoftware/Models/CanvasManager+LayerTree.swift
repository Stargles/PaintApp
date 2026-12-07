import SwiftUI
import UIKit

// MARK: - Layer tree
//
// The nested layer/folder stack: flattening it into presentation rows, resolving containment, and
// the reorder operations (restack, group, merge, duplicate) that move layers and folders between
// containers. The nesting-aware restack arithmetic here is load-bearing and was hard-won in session
// 41 — it moved across unchanged. Extracted from CanvasManager.swift as an extension — all state
// still lives on the class itself (see that file's header), so every view binding is unchanged.

extension CanvasManager {

    /// The layer stack as presented, top-to-bottom, in the layer panel and the animation timeline:
    /// a folder header above its contents, `depth` counting how many folders a row sits inside.
    /// Collapsed folders hide their contents.
    ///
    /// Ordering comes from `layers` (bottom-to-top render order) plus one invariant that every
    /// mutation below maintains: **a folder's layers occupy a contiguous span of `layers`**. That
    /// makes a folder's position in the stack simply the span its contents occupy, so folders need
    /// no ordering field of their own. A folder holding no layers yet has no span, so it renders at
    /// the top of whatever contains it, ordered among its empty siblings by `folders` (later
    /// entries render higher, so a just-added folder lands on top).
    var layerStackRows: [LayerStackRow] {
        rows(inContainer: nil, depth: 0)
    }

    private func rows(inContainer container: UUID?, depth: Int) -> [LayerStackRow] {
        var result: [LayerStackRow] = []
        for entry in containerEntries(inContainer: container) {
            switch entry {
            case .folder(let folder):
                result.append(.folder(id: folder.id, depth: depth, kind: .init(folder)))
                // Collapsing hides rows and nothing else — it is a panel affordance, which is why
                // the render tree (`RenderTree.swift`) descends unconditionally where this doesn't.
                if folder.isExpanded {
                    result.append(contentsOf: rows(inContainer: folder.id, depth: depth + 1))
                }
            case .layer(let index):
                result.append(.layer(id: layers[index].id, index: index, depth: depth))
            }
        }
        return result
    }

    /// One thing sitting directly inside a container — a loose layer, or a folder with everything
    /// under it.
    enum ContainerEntry {
        case layer(index: Int)
        case folder(LayerFolder)
    }

    /// Everything directly inside `container`, ranked top-to-bottom. **The one place the ordering
    /// rule lives**, so the presented rows and the derived render tree cannot come to disagree about
    /// what sits above what — they read the same answer and differ only in what they do with it.
    func containerEntries(inContainer container: UUID?) -> [ContainerEntry] {
        // Each entry is tagged with the topmost `layers` index it occupies, so folders and loose
        // layers can be ranked against each other on one scale.
        var ranked: [(top: Int, tieBreak: Int, entry: ContainerEntry)] = []

        for index in layers.indices where resolvedContainer(ofLayer: index) == container {
            ranked.append((top: index, tieBreak: 0, entry: .layer(index: index)))
        }
        for (order, folder) in folders.enumerated() where resolvedContainer(ofFolder: folder.id) == container {
            // An empty folder has no span, so it sorts above everything else in its container.
            let top = descendantLayerIndices(ofFolder: folder.id).max() ?? Int.max
            ranked.append((top: top, tieBreak: order, entry: .folder(folder)))
        }
        ranked.sort { ($0.top, $0.tieBreak) > ($1.top, $1.tieBreak) }
        return ranked.map(\.entry)
    }

    /// A layer's folder, or nil if it has none — or if the folder it names no longer exists, in
    /// which case the layer shows up at the top level rather than vanishing from the stack.
    func resolvedContainer(ofLayer index: Int) -> UUID? {
        guard let parent = layers[index].parentFolderID, folders.contains(where: { $0.id == parent }) else { return nil }
        return parent
    }

    /// Same for a nested folder's own parent, additionally breaking any parent cycle by treating a
    /// folder that contains itself (directly or transitively) as top-level.
    private func resolvedContainer(ofFolder folderID: UUID) -> UUID? {
        guard let parent = folders.first(where: { $0.id == folderID })?.parentFolderID,
              parent != folderID, folders.contains(where: { $0.id == parent }),
              !isFolder(parent, descendantOf: folderID) else { return nil }
        return parent
    }

    /// Every folder inside `folderID`, at any depth, including `folderID` itself. Cycle-safe.
    func folderSubtree(_ folderID: UUID) -> Set<UUID> {
        var seen: Set<UUID> = [folderID]
        var frontier = [folderID]
        while let current = frontier.popLast() {
            for folder in folders where folder.parentFolderID == current && seen.insert(folder.id).inserted {
                frontier.append(folder.id)
            }
        }
        return seen
    }

    func isFolder(_ folderID: UUID, descendantOf ancestorID: UUID) -> Bool {
        folderID != ancestorID && folderSubtree(ancestorID).contains(folderID)
    }

    // MARK: - Compositor nodes (§4.3)

    /// A node's inputs, **input 0 first** — bottom-to-top, the direction the stack composites in, so
    /// `inputs(ofNode:)[1]` is the one composited over `[0]`. Read from `containerEntries` so it
    /// cannot disagree with the order the panel presents or the derivation walks.
    ///
    /// `ContainerEntry` rather than `[LayerFolder]`, because **an input can be a bare layer**: §4.3's
    /// redesign made a node's operands its ordinary children, and a signature that could only return
    /// folders would silently drop a layer dropped straight in — reporting a one-input node as empty
    /// and a two-input one as having a different backdrop than it has.
    func inputs(ofNode nodeID: UUID) -> [ContainerEntry] {
        Array(containerEntries(inContainer: nodeID).reversed())
    }

    /// How many things sit directly inside `container` — the count arity is enforced against.
    func directChildCount(inContainer container: UUID) -> Int {
        var count = 0
        for index in layers.indices where resolvedContainer(ofLayer: index) == container { count += 1 }
        for folder in folders where resolvedContainer(ofFolder: folder.id) == container { count += 1 }
        return count
    }

    /// Admission is about the final projection, so replacement/reordering remains legal in a full
    /// node, including an effect which retained its existing pair. No drawing payload is inspected.
    func canChangeChildren(inContainer container: UUID?, removing ids: [UUID] = [], adding: Int = 1) -> Bool {
        guard adding >= 0 else { return false }
        guard let container, let folder = folders.first(where: { $0.id == container }),
              let maximum = folder.maxInputCount else { return true }
        let current = directChildCount(inContainer: container)
        let removed = Set(ids).filter { isDirectChild($0, of: container) }.count
        guard removed <= current else { return false }
        let (final, overflow) = (current - removed).addingReportingOverflow(adding)
        return !overflow && (final <= current || final <= maximum)
    }

    @discardableResult
    func admitChildChange(inContainer container: UUID?, removing ids: [UUID] = [], adding: Int = 1) -> Bool {
        guard canChangeChildren(inContainer: container, removing: ids, adding: adding) else {
            if let maximum = folders.first(where: { $0.id == container })?.maxInputCount {
                raise(.nodeInputLimit(maximum))
            }
            return false
        }
        return true
    }

    /// The writer promotes to the RAW parent. A deleted/dangling parent projects to root; a cycle
    /// predecessor stays recovered at root after the shortcut and is not a new input of its parent.
    func admitChildPromotion(of folderID: UUID) -> Bool {
        guard let folder = folders.first(where: { $0.id == folderID }) else { return false }
        guard let parent = folder.parentFolderID, parent != folderID,
              folders.contains(where: { $0.id == parent }) else { return true }
        return admitChildChange(inContainer: parent, removing: [folderID],
                                adding: directChildCount(inContainer: folderID))
    }

    /// The panel and both restacks ask the same final-count policy. A carried direct child
    /// replaces itself, so reordering in a full or retained over-count node remains legal.
    func canDrop(inContainer container: UUID?, moving movedID: UUID? = nil) -> Bool {
        canChangeChildren(inContainer: container, removing: movedID.map { [$0] } ?? [])
    }

    /// Whether `movedID` — a layer id or a folder id — already sits directly inside `container`.
    private func isDirectChild(_ movedID: UUID, of container: UUID) -> Bool {
        if folders.contains(where: { $0.id == movedID }) {
            return resolvedContainer(ofFolder: movedID) == container
        }
        guard let index = layers.firstIndex(where: { $0.id == movedID }) else { return false }
        return resolvedContainer(ofLayer: index) == container
    }

    /// `layers` indices held by a folder at any depth, ascending. Contiguous by the invariant above.
    func descendantLayerIndices(ofFolder folderID: UUID) -> [Int] {
        let subtree = folderSubtree(folderID)
        return layers.indices.filter { index in
            guard let parent = layers[index].parentFolderID else { return false }
            return subtree.contains(parent)
        }
    }

    /// The span of `layers` a folder covers, or nil when it holds no layers yet.
    func descendantSpan(ofFolder folderID: UUID) -> ClosedRange<Int>? {
        let indices = descendantLayerIndices(ofFolder: folderID)
        guard let low = indices.min(), let high = indices.max() else { return nil }
        return low...high
    }

    /// Layers directly inside `folderID` (not in one of its subfolders), bottom-to-top.
    func layerIndices(inFolder folderID: UUID) -> [Int] {
        layers.indices.filter { layers[$0].parentFolderID == folderID }
    }

    // MARK: - What a group does to the layers under it (§4.1)
    //
    // These two exist because phase 4 split a question that used to have one answer. Until then
    // `toggleFolderVisibility` wrote its flag through to every descendant, so `layers[i].isVisible`
    // *was* whether the layer reached the canvas; now the folder's flag gates its subtree instead,
    // and "is this layer switched on" and "does this layer reach the canvas" are different questions.
    //
    // `Compositor` never asks either of them — it walks the tree, where the gate is structural and
    // group opacity applies once to a finished buffer, which is the correct picture. These are for
    // the callers with no tree to walk: the live canvas, which hands Core Animation one flat sibling
    // per layer, and the guards that decide whether a drawing touch lands on something the artist
    // can actually see.

    /// Every folder above a layer, innermost first.
    ///
    /// Cycle-safe by stopping at the first folder it revisits, which is the same call
    /// `resolvedContainer(ofFolder:)` makes — a chain that loops resolves to top-level rather than
    /// hanging. A `parentFolderID` naming a folder that no longer exists ends the walk, matching how
    /// such a layer already shows up at the top of the stack rather than vanishing from it.
    ///
    /// **Not interchangeable with the tree's own containment in a cyclic document**, which is why
    /// `makeRenderRequest`'s elision still asks only `layers[i].isVisible`. `containerEntries` breaks
    /// a folder cycle by lifting *both* folders to top level, so it gates a layer inside one on fewer
    /// ancestors than this walk reports — and an elision stricter than the compositing rule drops a
    /// layer that should have drawn. The panel already refuses to build such a cycle
    /// (`LayerStackListView` blocks dropping a folder into its own contents); this is about which of
    /// two answers is safe to act on if one ever appears.
    func ancestorFolders(ofLayer index: Int) -> [LayerFolder] {
        guard layers.indices.contains(index) else { return [] }
        var chain: [LayerFolder] = []
        var seen: Set<UUID> = []
        var next = layers[index].parentFolderID
        while let id = next, seen.insert(id).inserted, let folder = folders.first(where: { $0.id == id }) {
            chain.append(folder)
            next = folder.parentFolderID
        }
        return chain
    }

    /// Whether a layer reaches the canvas: its own switch, gated by every group above it.
    func isLayerEffectivelyVisible(_ index: Int) -> Bool {
        guard layers.indices.contains(index), layers[index].isVisible else { return false }
        return ancestorFolders(ofLayer: index).allSatisfy(\.isVisible)
    }

    /// **A stored vector cel the viewer can see**, and the frame it was read at.
    struct VisibleVectorCel {
        let layerIndex: Int
        let celIndex: Int
        let vector: VectorCanvas
        /// The playhead, or the source frame a Repeat layer shows this layer at (`RenderWalk.frames`).
        let frame: Int
    }

    /// **The vector layers' stored cels the viewer can see, topmost first** — the one walk behind "what
    /// is under this" for everything that edits or selects ink rather than reads pixels: the
    /// universal eraser's targets and the Tap selection's hit test. Built on
    /// `RenderNode.visibleLeavesTopmostFirst`, the walk the eyedropper reads pixels through, so all
    /// three agree on what is visible (a layer's own switch and every group's above it) and what is on
    /// top (the compositor's order, folders included). Each caller keeps its own filter on top of it.
    ///
    /// An in-between is left out: its drawing is derived from its references, so there is no stored
    /// geometry to cut or to hit.
    ///
    /// - Parameter frames: the frame each layer is read at when it is not the playhead's — the walk's
    ///   Repeat source frames. Both erasing and Tap selection ask for the stored drawing the viewer
    ///   sees, so they pass the render walk's frames along with its visible tree.
    func visibleStoredVectorCels(in tree: [RenderNode], shownAt frames: [Int: Int] = [:]) -> [VisibleVectorCel] {
        tree.visibleLeavesTopmostFirst.compactMap { node in
            guard case .leaf(let index) = node.content, layers[index].kind == .vector else { return nil }
            let frame = frames[index] ?? currentFrame
            guard let celIndex = activeCelIndex(inLayer: index, atFrame: frame),
                  layers[index].cels[celIndex].interpolation == nil,
                  let vector = layers[index].cels[celIndex].vector else { return nil }
            return VisibleVectorCel(layerIndex: index, celIndex: celIndex, vector: vector, frame: frame)
        }
    }

    /// A layer's opacity with every enclosing group's folded in.
    ///
    /// **An approximation, and the one place phase 4 knowingly ships one.** Group opacity means "fade
    /// the group's finished composite", which differs from "fade each child" wherever children
    /// overlap — the compositor does the former and `CoreGraphicsCompositor.draw` says why. Core
    /// Animation, handed a flat row of siblings, can only do the latter. The alternative was a slider
    /// the live canvas ignores entirely until §5.2's sandwich arrives in phase 5, which is a worse
    /// lie than a close one. The thumbnail, which goes through the compositor, is already exact.
    /// **Resolved at the playhead, both halves** — TODO (21)'s keyframable opacity, and this is the
    /// live canvas's *only* view of it: `CanvasView` hands the layer's host view
    /// `CGFloat(effectiveOpacity(ofLayer:))`, so a curve that stopped here would animate the
    /// thumbnail and the export and leave the canvas the artist is drawing on at the stored value.
    /// The frame is `currentFrame` because that is what a live canvas *is* — the tree derivation
    /// (`renderNodes(inContainer:atFrame:)`) takes its frame as an argument and this cannot, which
    /// is the same split `layerEffect` and `layerEffect(atFrame:)` already carry.
    ///
    /// **And as the finger holds it**: an Opacity slider, or a graph-band drag of the Opacity curve, under
    /// the finger on this layer or a folder round it is read in place of the document's (TODO (179)), which
    /// is how a drag on a canvas Core Animation draws moves the host's alpha on the tick with no pass at all.
    func effectiveOpacity(ofLayer index: Int) -> Double {
        guard layers.indices.contains(index) else { return 1 }
        let frame = currentFrame
        let held = liveEdit
        let own = held?.channelValue(.opacity, of: .layer(id: layers[index].id), atFrame: frame)
            ?? layers[index].opacity(atFrame: frame)
        return ancestorFolders(ofLayer: index).reduce(own) { opacity, folder in
            opacity * (held?.channelValue(.opacity, of: .folder(id: folder.id), atFrame: frame)
                       ?? folder.opacity(atFrame: frame))
        }
    }

    // MARK: - Reorder

    /// What a dragged row came to rest on top of. Drops resolve into one of these rather than into
    /// a raw array index, because the visible row order (top-to-bottom, folder headers interleaved,
    /// collapsed contents hidden) doesn't map 1:1 onto `layers`.
    enum StackAnchor: Equatable {
        /// Directly above this layer.
        case layer(UUID)
        /// Above everything in this folder.
        case folder(UUID)
        /// Nothing below it — the bottom of the stack.
        case bottom
    }

    /// Runs `body`, then re-points `currentLayerIndex` at whichever index the active layer moved to,
    /// so reordering never silently changes which layer is being drawn on.
    private func withPreservedActiveLayer(_ body: () -> Void) {
        let activeID = layers.indices.contains(currentLayerIndex) ? layers[currentLayerIndex].id : nil
        body()
        if let activeID, let moved = layers.firstIndex(where: { $0.id == activeID }), moved != currentLayerIndex {
            currentLayerIndex = moved
        }
    }

    /// Where a new child of an empty folder belongs: the top of the nearest ancestor that does have
    /// a span, since that's where the empty folder itself renders.
    private func emptyFolderInsertionIndex(_ folderID: UUID) -> Int {
        var current = folders.first(where: { $0.id == folderID })?.parentFolderID
        var guardCount = 0
        while let parent = current, guardCount < folders.count + 1 {
            if let span = descendantSpan(ofFolder: parent) { return span.upperBound + 1 }
            current = folders.first(where: { $0.id == parent })?.parentFolderID
            guardCount += 1
        }
        return layers.count
    }

    /// Where in `folders` an empty folder resting on `anchor` belongs. An empty folder renders above
    /// everything else in its container (`containerEntries`), ordered among the empty folders there by
    /// `folders` — later entries render higher — so the only places it can rest are among them:
    /// directly above another empty folder, or, resting on anything lower (a layer, a folder that holds
    /// layers, the bottom of the stack), beneath every empty folder in the container.
    ///
    /// The caller has already taken the moved folder out of `folders` and re-pointed its container.
    private func emptyFolderSlot(above anchor: StackAnchor, inContainer container: UUID?) -> Int {
        let siblings = folders.indices.filter {
            resolvedContainer(ofFolder: folders[$0].id) == container && descendantSpan(ofFolder: folders[$0].id) == nil
        }
        if case .folder(let anchorID) = anchor, let above = siblings.first(where: { folders[$0].id == anchorID }) {
            return above + 1
        }
        return siblings.min() ?? folders.count
    }

    private func insertionIndex(above anchor: StackAnchor) -> Int {
        switch anchor {
        case .bottom:
            return 0
        case .layer(let anchorID):
            // `layers` is bottom-to-top, so "directly above the anchor" is one past its index.
            return layers.firstIndex(where: { $0.id == anchorID }).map { $0 + 1 } ?? layers.count
        case .folder(let folderID):
            return descendantSpan(ofFolder: folderID).map { $0.upperBound + 1 } ?? emptyFolderInsertionIndex(folderID)
        }
    }

    /// An independent raster selection copy sits above its source's root entry and every root
    /// Repeat above that entry. It therefore keeps document time without splitting a folder span.
    /// The same placement names the complete root entries escaped by that copy, so its source
    /// projection and its destination cannot choose different boundaries. Source time/pose still
    /// come from RenderWalk; this owner does no remap or rendering.
    func independentRasterCopyPlacement(above sourceIndex: Int) -> (index: Int, escapedRootIDs: Set<UUID>) {
        let root = containerEntries(inContainer: nil)
        var index = layers.count
        for entry in root {
            switch entry {
            case .layer(let layerIndex) where layerIndex == sourceIndex:
                index = insertionIndex(above: .layer(layers[layerIndex].id))
            case .folder(let folder) where descendantLayerIndices(ofFolder: folder.id).contains(sourceIndex):
                index = insertionIndex(above: .folder(folder.id))
            default: continue
            }
            break
        }
        for case .layer(let layerIndex) in root
            where layerIndex >= index && layers[layerIndex].transform?.repeats == true {
            index = max(index, insertionIndex(above: .layer(layers[layerIndex].id)))
        }
        let escapedRootIDs = Set(root.compactMap { entry -> UUID? in
            switch entry {
            case .layer(let layerIndex):
                return layerIndex < index ? layers[layerIndex].id : nil
            case .folder(let folder):
                guard let span = descendantSpan(ofFolder: folder.id), span.upperBound < index else { return nil }
                return folder.id
            }
        })
        return (index, escapedRootIDs)
    }

    /// Pulls an insertion point into the range `container` allows, so a drop can never interleave
    /// one folder's layers with something that isn't in it (the contiguity invariant).
    private func clampInsertion(_ index: Int, into container: UUID?) -> Int {
        guard let container else {
            // Top level: nothing may land strictly inside a top-level folder's block. Nested
            // folders' spans are subsets of theirs, so checking the top level is enough.
            for folder in folders where resolvedContainer(ofFolder: folder.id) == nil {
                guard let span = descendantSpan(ofFolder: folder.id),
                      index > span.lowerBound, index <= span.upperBound else { continue }
                return (index - span.lowerBound) <= (span.upperBound + 1 - index) ? span.lowerBound : span.upperBound + 1
            }
            return min(max(index, 0), layers.count)
        }
        guard let span = descendantSpan(ofFolder: container) else { return emptyFolderInsertionIndex(container) }
        return pushedOutOfNodes(min(max(index, span.lowerBound), span.upperBound + 1), container: container)
    }

    /// Pulls an insertion point out of any node it would land strictly inside without being dropped
    /// into that node — §4.3's "a node's span is the union of its inputs' spans", which is contiguity
    /// one level further in than the clamp above enforces.
    ///
    /// The clamp only knows about the folder being dropped *into*, and that is exactly the gap:
    /// dropping into the folder that merely *holds* a node is a legal drop, and left alone it is free
    /// to come to rest between the node's two operands and separate them. A top-level drop needs no
    /// such pass — a top-level node is caught by the top-level clause above, and a nested one is
    /// inside some top-level folder that clause already pushes clear of.
    private func pushedOutOfNodes(_ index: Int, container: UUID) -> Int {
        // Widest violated span first: clearing the outermost node also clears every node nested
        // inside it, because the boundary it lands on is outside those too.
        let violated = folders
            .filter { $0.isCompositorNode && !folderSubtree($0.id).contains(container) }
            .compactMap { node -> ClosedRange<Int>? in
                guard let span = descendantSpan(ofFolder: node.id),
                      index > span.lowerBound, index <= span.upperBound else { return nil }
                return span
            }
            .max { $0.count < $1.count }
        guard let span = violated else { return index }
        return (index - span.lowerBound) <= (span.upperBound + 1 - index) ? span.lowerBound : span.upperBound + 1
    }

    /// Walks `container` outward through `levels` enclosing folders — the horizontal half of a
    /// between-drop's parent resolution: dragging left backs the row out of one enclosing folder per
    /// `LayerStackCell.indentPerLevel` of travel, and this is the walk that says which folder it lands
    /// in once it has (`LayerStackListView.Coordinator.plannedDrop` is the caller, converting the
    /// drag's x-position into `levels`). The owner's ask, verbatim: "moving it left, the orange line
    /// disappears and it does not get put into the folder. For nested folders, moving it more left
    /// moves it out of more folders."
    ///
    /// Stops early at the top level (`container` goes nil) rather than looping past it — walking
    /// further left than the tree is deep just means "top level", not an error. A pure function of
    /// `folders` kept here, in the file already compiled into the UI test target's logic-test group
    /// (see `CanvasManagerTestSupport.swift`), rather than inlined in the view's gesture handler where
    /// it would need `LayerStackListView`'s UIKit machinery pulled in just to pin it with a test.
    func containerAfterExiting(_ container: UUID?, levels: Int) -> UUID? {
        var current = container
        for _ in 0..<levels {
            guard let id = current else { break }
            current = folders.first { $0.id == id }?.parentFolderID
        }
        return current
    }

    /// Re-stacks `layerID` so it sits directly above `anchor`, inside `parentFolderID`.
    func restackLayer(_ layerID: UUID, above anchor: StackAnchor, parentFolderID: UUID?) {
        guard let from = layers.firstIndex(where: { $0.id == layerID }),
              canDrop(inContainer: parentFolderID, moving: layerID) else { return }
        withStructureUndo(label: .reorderLayer) {
            withPreservedActiveLayer {
                var moved = layers.remove(at: from)
                moved.parentFolderID = parentFolderID
                let target = clampInsertion(insertionIndex(above: anchor), into: parentFolderID)
                layers.insert(moved, at: min(max(target, 0), layers.count))
            }
        }
    }

    /// Moves a whole folder — its subfolders and every layer inside them, relative order intact —
    /// so the group comes to rest directly above `anchor`, inside `parentFolderID`.
    func restackFolder(_ folderID: UUID, above anchor: StackAnchor, parentFolderID: UUID?) {
        guard let folderIndex = folders.firstIndex(where: { $0.id == folderID }),
              canDrop(inContainer: parentFolderID, moving: folderID) else { return }
        // A folder can't be dropped into itself or into anything it contains.
        let subtree = folderSubtree(folderID)
        if let parentFolderID, subtree.contains(parentFolderID) { return }
        switch anchor {
        case .folder(let anchorID) where subtree.contains(anchorID):
            return
        case .layer(let anchorID) where descendantLayerIndices(ofFolder: folderID).contains(where: { layers[$0].id == anchorID }):
            return
        default:
            break
        }

        withStructureUndo(label: .reorderFolder) {
            withPreservedActiveLayer {
                let indices = descendantLayerIndices(ofFolder: folderID)
                let block = indices.map { layers[$0] }
                for index in indices.reversed() { layers.remove(at: index) }
                folders[folderIndex].parentFolderID = parentFolderID

                guard !block.isEmpty else {
                    // No footprint in `layers`, so order among empty siblings comes from `folders`.
                    let moved = folders.remove(at: folderIndex)
                    folders.insert(moved, at: emptyFolderSlot(above: anchor, inContainer: parentFolderID))
                    return
                }
                let target = clampInsertion(insertionIndex(above: anchor), into: parentFolderID)
                layers.insert(contentsOf: block, at: min(max(target, 0), layers.count))
            }
        }
    }

    /// Dropping one layer squarely onto another wraps the pair in a new folder, keeping whichever
    /// was higher in the stack on top. Returns the new folder's id.
    @discardableResult
    func groupLayers(_ draggedID: UUID, with targetID: UUID, name: String? = nil) -> UUID? {
        guard draggedID != targetID, layers.contains(where: { $0.id == draggedID }),
              let targetIndex = layers.firstIndex(where: { $0.id == targetID }) else { return nil }
        guard admitChildChange(inContainer: layers[targetIndex].parentFolderID,
                               removing: [draggedID, targetID]) else { return nil }

        var createdID: UUID?
        guard withStructureTransaction(label: .groupLayers, {
            guard let draggedIndex = layers.firstIndex(where: { $0.id == draggedID }),
                  let targetIndex = layers.firstIndex(where: { $0.id == targetID }),
                  admitChildChange(inContainer: layers[targetIndex].parentFolderID,
                                   removing: [draggedID, targetID]) else { return false }
            let folder = LayerFolder(id: UUID(), name: name ?? defaultFolderName(effect: nil, op: nil),
                                     parentFolderID: layers[targetIndex].parentFolderID)
            let draggedWasAbove = draggedIndex > targetIndex
            folders.append(folder)
            withPreservedActiveLayer {
                let moved = layers.remove(at: draggedIndex)
                let anchor = targetIndex - (draggedIndex < targetIndex ? 1 : 0)
                layers.insert(moved, at: draggedWasAbove ? anchor + 1 : anchor)
                for index in layers.indices where layers[index].id == draggedID || layers[index].id == targetID {
                    layers[index].parentFolderID = folder.id
                }
            }
            createdID = folder.id
            return true
        }) else { return nil }
        return createdID
    }

    /// What merging these two layers would lose, if anything — the question the confirmation asks
    /// before calling `mergeLayers`. Nil means the merge is lossless and may run without asking.
    ///
    /// A pure predicate rather than folded into `mergeLayers` itself, so the gesture can ask it
    /// *before* running an irreversible flatten and route a lossy pair through a confirmation instead
    /// of applying it silently — `mergeLayers` has no notion of "ask first" and should not grow one
    /// just for its UI callers.
    ///
    /// **It answers for two drawing layers only.** A layer that holds no pixels — an effect, a flat
    /// colour, a transformation layer — is not merged but baked (`requestBake`), and `requestMerge`
    /// sends it there before this is asked. What is left to warn about is what `mergeLayers` still
    /// cannot express, which `MergeLossKind` names.
    ///
    /// **Ordered rather than unordered**: the two ids are resolved to positions, because a grade
    /// carried through a vector layer's own ink is baked in the *upper* position and discarded in the
    /// *lower* one (`mergeContribution`'s `isBackdrop`), and a predicate that could not tell those
    /// apart would warn about a merge that works.
    ///
    /// A confirmation rather than a refusal: merging is undoable through the same
    /// `withStructureUndo` every merge uses, so a prompt is something the artist can act on where a
    /// pinch that silently does nothing is not.
    func mergeLossKind(_ firstID: UUID, _ secondID: UUID) -> MergeLossKind? {
        guard firstID != secondID,
              let firstIndex = layers.firstIndex(where: { $0.id == firstID }),
              let secondIndex = layers.firstIndex(where: { $0.id == secondID }) else { return nil }
        let bottom = layers[min(firstIndex, secondIndex)], top = layers[max(firstIndex, secondIndex)]
        // The reading `mergeContribution` answers `.nothing` for. Visibility is deliberately not one
        // of them: a hidden layer contributing nothing is what hiding it means, and every merge has
        // always behaved that way.
        if bottom.layerEffect != nil { return .gradeInLowerPosition }
        // The upper layer's clip, in either of its two spellings. `mergeContribution` drops both and
        // says so; until this line nothing said so to the artist.
        if top.alphaMask != nil || top.blendMode == .clipToBelow { return .clipDropped }
        return nil
    }

    /// **The one way a UI gesture asks for a merge** — the pinch and the Merge Down row both come
    /// here, so one pair of layers cannot answer differently depending on which was used.
    ///
    /// **A layer that holds no pixels is baked, not merged**, which is TODO (131): the upper one is
    /// Bake's to carry into every drawing beneath it (`requestBake`), and a drawing laid onto one
    /// from above has nothing to merge into, so that is refused out loud. Otherwise it confirms first
    /// if `mergeLossKind` names a loss, and merges outright if not.
    ///
    /// `mergeLayers` itself deliberately stays unaware of confirmation, exactly as `mergeLossKind`'s
    /// own doc argues: it is the irreversible operation, and "ask first" is a property of the gesture.
    func requestMerge(_ firstID: UUID, _ secondID: UUID) {
        guard let firstIndex = layers.firstIndex(where: { $0.id == firstID }),
              let secondIndex = layers.firstIndex(where: { $0.id == secondID }),
              firstIndex != secondIndex else { return }
        let bottom = layers[min(firstIndex, secondIndex)], top = layers[max(firstIndex, secondIndex)]
        if top.kind.bakesIntoLayersBelow {
            requestBake(layerID: top.id)
        } else if bottom.kind.bakesIntoLayersBelow {
            raise(.mergeNeedsADrawingBelow)
        } else if let loss = mergeLossKind(firstID, secondID) {
            pendingMergeConfirmation = .init(firstID: firstID, secondID: secondID, lossKind: loss)
        } else {
            mergeLayers(firstID, secondID)
        }
    }

    /// Flattens two drawing layers into one — the pinch-together gesture in the layer panel, and "Merge
    /// Down". The lower of the two survives, keeping its name and folder; the upper is removed and
    /// **its whole contribution is baked down** — its pixels and its blend mode, or the grade it
    /// carries through its own ink — with both layers' opacities applied. One undo step covering the
    /// whole operation (nested `withStructureUndo` calls, including the ones inside `splitCel` and
    /// `deleteLayer`, all coalesce into this outer scope).
    ///
    /// **Two raster or vector layers only.** A layer that holds no pixels acts on the layers beneath
    /// it rather than being drawn, so it has nothing to flatten: it is baked into them
    /// (`bakeLayer`), and `requestMerge` routes it there.
    ///
    /// **There are two arms, and which one runs is `vectorMergeIsExact`'s answer** — TODO item (43),
    /// the owner's *"when you merge two layers it doesnt work for vector layers, the merged layer turns
    /// out as a raster layer."* Where two vector cels concatenate to the same picture their composite
    /// makes, the survivor stays `.vector` and keeps every stroke; everywhere else the pixel bake below
    /// runs, and a `CanvasNotice.mergedAsPixels` says so rather than leaving the artist to find out by
    /// reaching for the eraser.
    ///
    /// The pixel arm rasterizes both layers first (every cel, not just the merged one — see
    /// `rasterizeLayer`) so a layer never comes out of it still labeled `.vector` with stale geometry.
    ///
    /// **It merges the drawing, not the current frame.** `alignCelBoundaries` cuts both timelines to
    /// the boundaries the pair has between them and `mergeAlignedCels` walks the result. It
    /// **refuses** unless both layers have a cel under the playhead: that is what the gesture means,
    /// and a merge of two layers that are nowhere near each other in time is not one.
    ///
    /// **The blend is baked** through `CoreGraphicsCompositor.mergedDown`, the one place a blend meets
    /// pixels, so a merge and the canvas cannot disagree about what a Screen layer makes.
    ///
    /// **One thing is dropped, and `mergeLossKind` warns about it before the artist gets here.** A
    /// clip on the *upper* layer — an `AlphaMask`, which names other layers by id and needs a whole
    /// `RenderRequest` to resolve, or `.clipToBelow`, which `compositedMode` turns into `.normal` — is
    /// not applied and not preserved, so that layer's ink is baked in unclipped. A grade carried by
    /// the *lower* layer reaches the result as nothing (`MergeContribution.nothing`): its backdrop is
    /// everything this merge deliberately excludes. The survivor's own mask is not in that list: it
    /// rides through untouched and keeps applying to everything the merge put under it.
    @discardableResult
    func mergeLayers(_ firstID: UUID, _ secondID: UUID) -> Bool {
        guard let canvasSize, firstID != secondID,
              let firstIndex = layers.firstIndex(where: { $0.id == firstID }),
              let secondIndex = layers.firstIndex(where: { $0.id == secondID }) else { return false }

        let bottomIndex = min(firstIndex, secondIndex)
        let topIndex = max(firstIndex, secondIndex)
        guard layers[bottomIndex].kind.holdsPixels, layers[topIndex].kind.holdsPixels,
              activeCelIndex(inLayer: bottomIndex, atFrame: currentFrame) != nil,
              activeCelIndex(inLayer: topIndex, atFrame: currentFrame) != nil else { return false }

        let survivorID = layers[bottomIndex].id
        let bothVector = layers[bottomIndex].kind == .vector && layers[topIndex].kind == .vector
        var stayedVector = false
        guard let pending = prepareCanvasEdit() else { return false }
        let boundaries = Set((layers[bottomIndex].cels + layers[topIndex].cels).flatMap { [$0.startFrame, $0.endFrame] }).sorted()
        guard let bottomSplits = prepareCelSplits(inLayerAt: bottomIndex, at: boundaries, stagedCels: pending.cels),
              let topSplits = prepareCelSplits(inLayerAt: topIndex, at: boundaries, stagedCels: pending.cels) else {
            raise(.videoTimingRefused)
            return false
        }
        guard pending.commit(), celSplitPlanIsCurrent(bottomSplits), celSplitPlanIsCurrent(topSplits) else {
            raise(.drawingSourceUnavailable)
            return false
        }
        guard withStructureTransaction(label: .mergeLayers, {
            // **The float settle, said here rather than inherited from `rasterizeLayer`.** That method
            // does it for the pixel arm's reason — a suppressed id whose canvas is about to be
            // replaced is ink flattened away with no way back — and the vector arm never calls it, so
            // without this line a merge would bake away a lifted lasso selection in silence. Both
            // layers, because either one of them may be the float's own.
            commitVectorFloatIfLifted(fromLayer: layers[bottomIndex].id)
            commitVectorFloatIfLifted(fromLayer: layers[topIndex].id)
            // Cut both timelines to the boundaries the *pair* has, so that from here on every frame
            // either has one cel from each layer or one from exactly one of them.
            applyCelSplits(bottomSplits)
            applyCelSplits(topSplits)
            // Asked after the settle and after the alignment: settling writes the float's ink back
            // into the display lists this reads, and the alignment decides which cels it pairs up.
            stayedVector = vectorMergeIsExact(bottomIndex: bottomIndex, topIndex: topIndex)

            if !stayedVector {
                guard rasterizeLayer(layerIndex: bottomIndex) else { return false }
                // **Not the top layer while it grades** (TODO (92)): `rasterizeLayer` makes it
                // `.raster`, a kind that carries no grade, so the bake would then read the ink as
                // pixels and composite the stencil's colour — the one thing the ruling says never
                // happens. `mergeContribution` reads a grading vector cel through the seam itself,
                // and the layer is deleted below whatever kind it is left in.
                if layers[topIndex].layerEffect == nil, !rasterizeLayer(layerIndex: topIndex) { return false }
            }
            guard mergeAlignedCels(bottomIndex: bottomIndex, topIndex: topIndex,
                                   asVector: stayedVector, canvasSize: canvasSize) else { return false }
            layers[bottomIndex].opacity = 1
            layers[bottomIndex].isVisible = true
            // **The opacity curve goes with the number it drove**, TODO (21). `mergeContribution`
            // resolved it at this frame and baked it into the pixels, so a surviving curve would
            // fade the merged result a second time — and the line above already declares that the
            // survivor's own opacity is spent.
            layers[bottomIndex].channelTracks.removeValue(forKey: TargetChannel.opacity.id)
            layers[bottomIndex].channelBaselines.removeValue(forKey: TargetChannel.opacity.id)

            if !stayedVector {
                // **A grade the lower layer carried through its ink goes with its kind.**
                // `rasterizeLayer` makes the survivor `.raster`, which carries none, and
                // `Layer.effect`'s presence is a discriminant: one left behind reads as `.raster`
                // here and as a grading layer to the next thing that makes the layer a vector one
                // again. The animation trio goes with it for `duplicateLayer`'s reason read
                // backwards — `effectTracks`, `keyframeMarks` and `pendingBaselines` are one
                // feature, and marks with no channel left to key are exactly KEYFRAMES.md §2.28's
                // divergence: an indicator in the timeline with nothing behind it.
                layers[bottomIndex].effect = nil
                layers[bottomIndex].effectTracks = [:]
                layers[bottomIndex].keyframeMarks = []
                layers[bottomIndex].pendingBaselines = [:]
            }

            deleteLayer(at: topIndex)
            repointActiveLayer(at: survivorID)
            return true
        }) else { return false }
        // **Only when both sides were vector.** A merge that involves a raster layer produces pixels
        // because one side already is pixels, and a banner on every ordinary merge is noise.
        if bothVector && !stayedVector { raise(.mergedAsPixels) }
        return true
    }

    /// Puts the selection back on the survivor and refreshes its thumbnail — the tail both arms share.
    private func repointActiveLayer(at survivorID: UUID) {
        guard let survivor = layers.firstIndex(where: { $0.id == survivorID }) else { return }
        currentLayerIndex = survivor
        if let cel = activeCelIndex(inLayer: survivor, atFrame: currentFrame) {
            scheduleThumbnailRegen(layerIndex: survivor, celIndex: cel)
        }
    }

    /// **Merges the two layers frame by frame** — every cel pair the alignment produced, plus the cels
    /// the upper layer holds where the lower one has nothing at all.
    ///
    /// Until TODO (43) stage 2 this loop was one iteration: the cel pair at `currentFrame`, flattened,
    /// and then `deleteLayer` took the upper layer's every *other* cel with it. On an animated document
    /// merged at frame 0 that is the upper layer's whole performance from frame 1 on, gone, with
    /// nothing said and no test in the suite driving a merge on more than one cel.
    ///
    /// **A cel the upper layer holds alone arrives whole**, through `copyTiers` — which is also what
    /// settles the one thing an adoption cannot carry: an in-between's recipe names other cels of the
    /// layer being deleted, so `copyTiers` flattens it into a still exactly as duplicate and paste do
    /// (the 2026-09-03 ruling). Its pose channels and held baselines do come across, because they name
    /// the elements travelling with them.
    private func mergeAlignedCels(bottomIndex: Int, topIndex: Int, asVector: Bool, canvasSize: CGSize) -> Bool {
        var adopted: [Cel] = []
        for topCel in layers[topIndex].cels {
            guard let topCelIndex = layers[topIndex].cels.firstIndex(where: { $0.id == topCel.id }) else { continue }
            if let bottomCelIndex = layers[bottomIndex].cels.firstIndex(where: { $0.startFrame == topCel.startFrame }) {
                if asVector {
                    concatenateVectorCels(bottomIndex: bottomIndex, bottomCel: bottomCelIndex,
                                          topIndex: topIndex, topCel: topCelIndex)
                } else {
                    guard bakeCelPair(bottomIndex: bottomIndex, bottomCel: bottomCelIndex,
                                      topIndex: topIndex, topCel: topCelIndex, canvasSize: canvasSize) else { return false }
                }
                scheduleThumbnailRegen(layerIndex: bottomIndex, celIndex: bottomCelIndex)
            } else if layers[topIndex].isVisible {
                // A hidden layer contributes nothing, which is what hiding it means — the same rule
                // `mergeContribution` applies to a pair, applied to a cel with no partner.
                guard let tiers = copyTiers(of: topCel) else { return false }
                adopted.append(Cel(id: UUID(), startFrame: topCel.startFrame, frameCount: topCel.frameCount,
                                   raster: tiers.raster,
                                   bakedImage: tiers.bakedImage, vector: tiers.vector,
                                   transformTracks: tiers.transformTracks,
                                   pendingPoseBaselines: tiers.pendingPoseBaselines))
            }
        }
        guard !adopted.isEmpty else { return true }
        let adoptedIDs = Set(adopted.map(\.id))
        layers[bottomIndex].cels.append(contentsOf: adopted)
        layers[bottomIndex].cels.sort { $0.startFrame < $1.startFrame }
        // An adopted cel carries no thumbnail — `copyTiers` is about content — so the timeline would
        // show a blank block until something else happened to touch it.
        for index in layers[bottomIndex].cels.indices where adoptedIDs.contains(layers[bottomIndex].cels[index].id) {
            scheduleThumbnailRegen(layerIndex: bottomIndex, celIndex: index)
        }
        return true
    }

    /// One cel pair flattened to pixels, once per frame.
    ///
    /// **The frame it resolves at is the playhead's own for the cel the playhead is on, and the cel's
    /// start frame everywhere else.** Only a vector layer that grades through its ink reads it at all
    /// (`layerEffect(atFrame:)`), and a grade that changes *within* a cel's span is not something one
    /// baked cel could hold whichever frame were picked.
    private func bakeCelPair(bottomIndex: Int, bottomCel: Int, topIndex: Int, topCel: Int,
                             canvasSize: CGSize) -> Bool {
        let span = layers[bottomIndex].cels[bottomCel]
        let frame = (currentFrame >= span.startFrame && currentFrame < span.endFrame)
            ? currentFrame : span.startFrame
        guard let bottom = mergeContribution(ofLayer: bottomIndex, celIndex: bottomCel, atFrame: frame,
                                             canvasSize: canvasSize, isBackdrop: true),
              let top = mergeContribution(ofLayer: topIndex, celIndex: topCel, atFrame: frame,
                                          canvasSize: canvasSize, isBackdrop: false) else { return false }
        let flattened = CoreGraphicsCompositor.mergedDown(bottom: bottom, top: top, canvasSize: canvasSize)
        guard let raster = preparedRasterTexture(image: flattened,
                                                  likeExisting: layers[bottomIndex].cels[bottomCel].raster) else { return false }
        layers[bottomIndex].cels[bottomCel].raster = raster
        layers[bottomIndex].cels[bottomCel].bakedImage = nil
        return true
    }

    /// **Whether concatenating these two layers' display lists draws what compositing their two renders
    /// draws — at every frame** — the predicate that decides which arm of `mergeLayers` runs, and the
    /// whole of the design for TODO item (43).
    ///
    /// The claim it has to be right about is exact: `walk(A ++ B)` equals `render(B) over render(A)`,
    /// byte for byte, for the pair in front of it. Everything below is a case where that is provably
    /// so; every other shape falls back to the pixel bake, which is why this reads as a wall of guards
    /// rather than as a policy. `A` is the lower layer and survives; `B` is the upper and is consumed.
    ///
    /// **It is one answer for the whole layer and not one per cel, because `kind` is a property of the
    /// layer.** One frame that cannot stay strokes takes every frame with it. Call it only after
    /// `alignCelBoundaries`, which is what makes "the pair at this start frame" well defined.
    ///
    /// **What each guard is actually about**, since none of them is arbitrary:
    ///
    /// * *Both `.vector`.* One side already being pixels settles it.
    /// * *Both opaque.* `(A over B)·p ≠ (A·p) over (B·p)` wherever the two overlap, so a layer opacity
    ///   below 1 is not something a concatenated list can carry.
    /// * *B composites `.normal`.* B's mode blends B's **rendered image** against A's; a display list
    ///   has no way to say "these elements, as a group, multiply". `.clipToBelow` fails the same test
    ///   by being neither `.normal` nor expressible. A's own mode is untouched and rides on the
    ///   survivor, exactly as it does through the pixel arm.
    /// * *B carries no `AlphaMask`.* Same reason, and the same one `mergeLossKind` warns about. A's
    ///   mask stays on the survivor and keeps applying, so it is not asked about here.
    /// * *Neither cel derives its picture.* `derivedCelContent` answers non-nil for the three ways a
    ///   cel can show something other than what it stores — an interpolated in-between, a pose channel,
    ///   a video's current frame — and a display list is what the cel *stores*. One call covers all
    ///   three, which is the point of asking it rather than testing `interpolation` by hand.
    /// * *Neither cel holds pixels.* A vector cel still has the raster, fill and baked tiers, and
    ///   `rasterizeUncached` draws them **under** the vector ink. Two cels with pixel tiers do not
    ///   concatenate into one.
    /// * *No `.erase` stroke in B.* `renderLocalContent`'s rule 3: a punch composites `destinationOut`
    ///   against everything beneath it **in its own list**. Concatenated, B's erasers start eating A's
    ///   ink — which is not a kind mismatch, it is a hole through the artist's drawing. An `.erase` in
    ///   *A* is fine and is deliberately allowed: it punches only what precedes it, and concatenation
    ///   moves nothing before it.
    /// * *The seam preserves the walk.* `VectorCanvas.splitPreservesTheWalk` — rule 2's paint-run
    ///   isolation is the one thing an element reads from its neighbours, and joining A's trailing run
    ///   to B's leading one can change **A's own** pixels.
    ///
    /// **A hidden layer contributes nothing and this arm honours that**, which is why visibility
    /// appears in the element lists rather than in the guards: it is the rule `mergeContribution` has
    /// always applied on the pixel side, and `mergeLossKind` states outright is not a loss to warn
    /// about. A hidden B leaves its ink behind; a hidden A does too, and the survivor comes back
    /// visible either way.
    func vectorMergeIsExact(bottomIndex: Int, topIndex: Int) -> Bool {
        guard layers.indices.contains(bottomIndex), layers.indices.contains(topIndex) else { return false }
        let below = layers[bottomIndex], above = layers[topIndex]
        guard below.kind == .vector, above.kind == .vector,
              // A grading vector layer's ink is a stencil, not ink to concatenate (TODO (92)); the
              // pixel arm bakes the grade through it.
              below.layerEffect == nil, above.layerEffect == nil,
              below.opacity == 1, above.opacity == 1,
              // **And neither is *animating* its opacity**, TODO (21). The two tests above read the
              // stored base, which a curve overrides at every frame — so a layer stored at 1 and
              // faded to 0.2 by a curve would pass them and concatenate into a list that draws at
              // full strength. It is the same class of refusal as the derived-cel one below: what
              // the artist sees is not what the layer stores.
              below.channelTracks[TargetChannel.opacity.id] == nil,
              above.channelTracks[TargetChannel.opacity.id] == nil,
              above.blendMode == .normal, above.alphaMask == nil else { return false }

        for aboveCel in above.cels {
            // A cel the upper layer holds alone is adopted rather than concatenated, so there is no
            // seam to check — `copyTiers` carries it, and it lands on a layer that is still vector.
            guard let belowCel = below.cels.first(where: { $0.startFrame == aboveCel.startFrame }) else { continue }
            guard celPairConcatenatesExactly(belowCel, aboveCel,
                                             belowVisible: below.isVisible,
                                             aboveVisible: above.isVisible) else { return false }
        }
        return true
    }

    /// One aligned cel pair's half of `vectorMergeIsExact`.
    private func celPairConcatenatesExactly(_ belowCel: Cel, _ aboveCel: Cel,
                                            belowVisible: Bool, aboveVisible: Bool) -> Bool {
        guard let belowCanvas = belowCel.vector, let aboveCanvas = aboveCel.vector,
              holdsOnlyVectorInk(belowCel), holdsOnlyVectorInk(aboveCel),
              derivedCelContent(for: belowCel, atFrame: belowCel.startFrame) == nil,
              derivedCelContent(for: aboveCel, atFrame: aboveCel.startFrame) == nil else { return false }

        let head = belowVisible ? belowCanvas.elements : []
        let tail = aboveVisible ? aboveCanvas.elements : []
        guard !tail.contains(where: { $0.stroke?.composite == .erase }) else { return false }
        // A cut at the very start or the very end is not a cut: one side is the whole list.
        guard !head.isEmpty, !tail.isEmpty else { return true }
        return VectorCanvas.splitPreservesTheWalk(head + tail, after: head.count)
    }

    /// **A cel whose picture is its display list and nothing else.** The two pixel tiers
    /// `rasterizeUncached` draws around the vector ink, asked for emptiness — `Cel.isCertainlyBlank`'s
    /// test with the vector clause taken out, and conservative in the same direction: `raster.version`
    /// having moved means the tier may hold pixels this cannot see without scanning them.
    func holdsOnlyVectorInk(_ cel: Cel) -> Bool {
        cel.bakedImage == nil && cel.raster.strokeCount == 0 && cel.raster.version == 0
    }

    /// Writes `A ++ B` into the survivor's cel. Only ever called behind `vectorMergeIsExact`.
    ///
    /// **A brand-new `VectorCanvas`, never an in-place `elements =`, and it is the difference between
    /// a working undo and a silent no-op.** `VectorCanvas` is a `final class` and `captureStructure`
    /// snapshots `layers` by value, so the before and after snapshots would hold *the same object* and
    /// undo would restore the merged list over itself. `duplicateLayer` reaches for `makeCopy()` for
    /// the same reason. A fresh object also gives `LayerContentVersion` and `PixelOps.RasterizeKey` a
    /// new `ObjectIdentifier`, so nothing above serves the pre-merge picture out of a memo.
    private func concatenateVectorCels(bottomIndex: Int, bottomCel: Int, topIndex: Int, topCel: Int) {
        guard let belowCanvas = layers[bottomIndex].cels[bottomCel].vector,
              let aboveCanvas = layers[topIndex].cels[topCel].vector else { return }
        let head = layers[bottomIndex].isVisible ? belowCanvas.elements : []
        let tail = layers[topIndex].isVisible ? aboveCanvas.elements : []
        layers[bottomIndex].cels[bottomCel].vector =
            VectorCanvas(size: belowCanvas.size, elements: head + tail.map { $0.adoptedByAnotherCel() })
        // The survivor's own opacity and visibility, settled the way the pixel arm settles them: both
        // were 1 or the predicate would have refused, and a merge always hands back something visible.
        layers[bottomIndex].opacity = 1
        layers[bottomIndex].isVisible = true
    }

    /// **What one drawing layer of a merging pair contributes, resolved exactly as `leafSnapshots`
    /// resolves a leaf** — the same accessors, asked in the same order, at the same frame.
    ///
    /// A layer is its cel's pixels in its own blend mode and opacity, or — for a vector layer that
    /// grades through its own ink (TODO (92)) — the grade, with the cel's alpha as the coverage
    /// (`layerEffect(atFrame:)` is the accessor that decides which).
    ///
    /// **`isBackdrop` is the one asymmetry, and it is the owner's ruling rather than a limitation of
    /// this function.** A grade in the lower position has nothing inside the merge to grade: what it
    /// acts on is everything beneath the pair, which the ruling excludes. So it resolves to `.nothing`
    /// there and to `.grade` above.
    private func mergeContribution(ofLayer index: Int, celIndex: Int, atFrame frame: Int,
                                   canvasSize: CGSize, isBackdrop: Bool) -> MergeContribution? {
        let layer = layers[index]
        // A hidden layer contributes nothing — said once here rather than as the `isVisible ?
        // opacity : 0` ternary this used to spell at each of two call sites.
        guard layer.isVisible else { return .nothing }
        if let effect = layer.layerEffect(atFrame: frame) {
            guard !isBackdrop else { return .nothing }
            // **A vector layer's grade is baked through its own ink** (TODO (92)) — the cel's alpha
            // as the coverage, exactly the amount the walk mixes the grade back by, so the merge and
            // the canvas agree about where the grade reached. Through the seam, since this layer was
            // *not* rasterized first (`mergeLayers` says why) and an in-between's ink is derived.
            guard let image = PixelOps.rasterize(cel: layer.cels[celIndex], canvasSize: canvasSize,
                                                derived: derivedCelContent(for: layer.cels[celIndex],
                                                                           atFrame: frame)),
                  let cgImage = image.cgImage,
                  let coverage = MaskResolver.coverage(fromAlphaOf: cgImage) else { return nil }
            return .grade(effect, opacity: layer.opacity(atFrame: frame), coverage: coverage)
        }
        // `compositedMode` throughout, so `.clipToBelow` arrives as the `.normal` it always resolves
        // to. **Its mask half is not baked**, which is the same gap `mergedDown` names for a declared
        // `AlphaMask`: clipping is the mask machinery with an implicit source
        // (`BlendMode.clipToBelow`), and resolving one needs a `RenderRequest` a merge does not build.
        //
        // No `ContentProvider` here on purpose: both layers went through `rasterizeLayer` in
        // `mergeLayers`, which flattens every derived cel *through* the seam and then clears both the
        // geometry and the recipe. By this point neither cel can derive anything.
        // **Resolved at the frame being merged**, exactly as `layerEffect(atFrame:)` above is:
        // a merge flattens what the canvas shows at one frame, and what it shows is the opacity the
        // curve resolves to there. Reading the stored base here would bake a layer at 100% that the
        // artist is looking at faded.
        guard let image = PixelOps.rasterize(cel: layer.cels[celIndex], canvasSize: canvasSize) else { return nil }
        return .pixels(image,
                       mode: layer.blendMode.compositedMode, opacity: layer.opacity(atFrame: frame))
    }

    /// Copies a layer — content, cels, folder, and settings — in place above the original.
    ///
    /// **The cels go through `copyTiers(of:)`, not a hand-rolled `Cel(...)`** — the 2026-09-11 fix for
    /// the fourth site `duplicateCel`, `splitCel` and `pasteCel` fell through before 2026-09-02:
    /// naming `raster`, `bakedImage` and `vector` but not `transformTracks` or
    /// `pendingPoseBaselines` defaults both away, so a duplicated cel's Move animation and held pose
    /// vanished silently. `copyTiers` also flattens a `.generate` cel into a still,
    /// which this site never did either — a duplicated in-between came back **blank**, since a
    /// `.generate` cel stores nothing in the tiers a bare `Cel(...)` reads. No `interpolation:`
    /// argument, on either arm, for `duplicateCel`'s own reason: a copy never derives.
    @discardableResult
    func duplicateLayer(at index: Int) -> Bool {
        guard layers.indices.contains(index),
              admitChildChange(inContainer: layers[index].parentFolderID) else { return false }
        let source = layers[index]
        var cels: [Cel] = []
        for cel in source.cels {
            guard let tiers = copyTiers(of: cel) else { return false }
            let copy = Cel(id: UUID(), startFrame: cel.startFrame, frameCount: cel.frameCount,
                           raster: tiers.raster,
                           bakedImage: tiers.bakedImage, vector: tiers.vector,
                           transformTracks: tiers.transformTracks,
                           pendingPoseBaselines: tiers.pendingPoseBaselines)
            // **Assigned after construction rather than carried in the initialiser**, because since
            // §18.6 a tile is a reference cell and this is a *new cel with a new id*. Every `Cel(...)`
            // mints its own `ThumbnailTile` (see `Cel.tile`), so this line copies the picture into the
            // duplicate's own cell; passing the field across would have shared the original's, and
            // the next edit to either drawing would have repainted both blocks.
            copy.thumbnail = cel.thumbnail
            cels.append(copy)
        }
        // `fill` and `effect` are carried because each *is* its kind's content — §4.5's value layer
        // and §4.4's effect layer keep theirs outside the cel, so the cel copy above does not reach
        // either. A copy missing one keeps its `kind` and renders nothing, which is a layer the artist
        // cannot tell from a broken one: an adjustment layer that silently stopped adjusting, or a
        // value layer gone transparent.
        //
        // `effect` was missing from phase 9a until §4.5 added `fill` beside it and the asymmetry
        // showed. Two fields, one argument list, and only the newer one had a test —
        // `testDuplicatingAnEffectLayerCarriesItsGrade` is the older half's, and it fails without
        // this line.
        // `hasCustomName` is carried for `fillReferenceOverride`'s reason rather than `fill`'s: it is a
        // record of a decision the artist made, and a copy that dropped it would quietly become
        // auto-nameable — so a duplicate of a layer they had named would lose that name the next time
        // its mode changed, while the original kept it. What the copy is *called* is derived either
        // way ("… copy"); what is being carried is who gets to decide.
        // `effectTracks`, `keyframeMarks` and `pendingBaselines` are one feature and a copy takes all
        // three or none — the same argument `effect` and `fill` make one line up, reached by a third
        // door. A copy with the curves and no marks is a layer whose animation exists and whose
        // keyframes are invisible: the timeline shows none, and the next keyframe press has no
        // neighbour to seed the held value onto.
        let copy = Layer(id: UUID(), name: source.name + " copy", hasCustomName: source.hasCustomName,
                         opacity: source.opacity,
                         isVisible: source.isVisible, fillReferenceOverride: source.fillReferenceOverride,
                         kind: source.kind, effect: source.effect,
                         effectTracks: source.effectTracks,
                         // `channelTracks` and `channelBaselines` travel for `effectTracks`' reason
                         // read one channel kind over: a copy takes the whole feature or none, and a
                         // duplicate whose opacity curve was dropped would fade differently from the
                         // layer it was copied from with nothing saying why.
                         channelTracks: source.channelTracks,
                         channelBaselines: source.channelBaselines,
                         keyframeMarks: source.keyframeMarks,
                         pendingBaselines: source.pendingBaselines,
                         // `transform` is the third payload of the effect/transform/fill recipe
                         // `Layer.transform`'s own doc describes, and it fell through the same door
                         // `effect` and `fill` beside it were carried through: missing here, a
                         // duplicated transformation layer decoded as a value layer with no pose —
                         // `layerEffect`, `layerTransform` and `valueFill` all read presence, and
                         // `nil` reads as "flat colour".
                         transform: source.transform,
                         // TRANSFORM_LAYER.md §5's two scalar rows, through the same door: a
                         // duplicated Rotate layer with no speed is a wheel that has stopped, and a
                         // duplicated item with no typed share falls back to the position's.
                         rotateSpeed: source.rotateSpeed,
                         parallaxShare: source.parallaxShare,
                         shakeX: source.shakeX, shakeY: source.shakeY, shakeRotation: source.shakeRotation,
                         // A 3D layer's scene, through the same door: without it the copy is a 3D layer
                         // that cannot draw and a manifest that does not decode.
                         scene3D: source.scene3D,
                         fill: source.fill,
                         blendMode: source.blendMode, alphaMask: source.alphaMask,
                         parentFolderID: source.parentFolderID, cels: cels)
        return withStructureTransaction(label: .duplicateLayer) {
            guard admitChildChange(inContainer: copy.parentFolderID) else { return false }
            layers.insert(copy, at: index + 1)
            currentLayerIndex = index + 1
            return currentLayerIndex == index + 1
        }
    }
}
