import XCTest

/// **Cold-start reachability for the Move tool's two modes on a 3D layer (FIGURE_3D.md §5.8, owner Dec 7).** From a
/// new document at the owner's landscape size: Layers → + → 3D Layer, Add → Figure, the Move tool — the 3D bar shows
/// **Move & Rotate** selected and the gizmo is drawn on the figure's hips; drag its red arrow: the figure slides along
/// X (the gizmo's centre is drawn where the arrow took it); **Mirror** takes it to the other side of the shot's middle;
/// one Undo brings it back, another puts it where it stood. **Pose**: the gizmo goes and the joint dots come; tap the
/// right shoulder's dot: three rings are drawn round it. The handles are read where they are drawn (`canvas.host`'s
/// `s3giz:` and `s3dots:` fields, window points).
///
/// What the artist does next, at every step: Move on a 3D layer shows the figure with arrows, rings and a centre at
/// its hips. Drag an arrow to slide it along that axis, a ring to turn it about that axis, the centre to move it
/// across the screen; drag anywhere else to look around it. Mirror flips it across the middle of the shot. Pose
/// swaps the gizmo for the joint dots: drag a dot to move a limb, tap one to get rings round it and drag a ring to
/// bend, lean or twist that joint. Each drag or Mirror is one Undo.
final class Scene3DGizmoUITests: PaintUITestCase {

    func testTheGizmoMovesTheFigureMirrorAndPoseShowsAJointsRings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetGallery"]
        XCTAssertTrue(launchIntoEditor(app, orientationBeforeCreatingCanvas: .landscapeLeft),
                      "Gallery → New Canvas → Create must land in the editor")
        let canvas = app.otherElements["canvas.host"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "PREMISE: the canvas is up")
        app.buttons["timeline.collapseButton"].tap()
        addA3DLayerWithAFigure(app)

        app.buttons["toolbar.moveButton"].tap()   // the 3D session is the Move tool's (§5.8)
        let moveRotate = app.buttons["scene3D.mode.moveRotate"]
        XCTAssertTrue(moveRotate.waitForExistence(timeout: 15), "the 3D bar offers Move & Rotate")
        XCTAssertTrue(moveRotate.isSelected, "Move & Rotate is the default")
        XCTAssertTrue(app.buttons["scene3D.mirrorButton"].exists, "Mirror is on the bar")
        let gizmo = try XCTUnwrap(handles(app, until: { $0["moveX"] != nil && $0["centre"] != nil }),
                                  "the gizmo is drawn: \(readField(app, "s3giz:"))")
        XCTAssertEqual(Set(gizmo.keys), ["moveX", "moveY", "turnX", "turnY", "turnZ", "centre"],
                       "the front view hides the depth arrow that points at the eye")
        XCTAssertEqual(readField(app, "s3dots:"), "none", "no joint dots in Move & Rotate")
        attachScreenshot(app, "gizmo on the figure, 1080x810")

        // Drag the red arrow 120 pt further out along itself.
        let centre = gizmo["centre"]!, arrow = gizmo["moveX"]!
        let along = CGVector(dx: arrow.x - centre.x, dy: arrow.y - centre.y)
        let reach = hypot(along.dx, along.dy)
        XCTAssertGreaterThan(reach, 20, "PREMISE: the arrow is not pointing at the eye")
        let push = CGVector(dx: along.dx / reach * 120, dy: along.dy / reach * 120)
        at(app, arrow).press(forDuration: 0.05, thenDragTo: at(app, arrow).withOffset(push),
                             withVelocity: .slow, thenHoldForDuration: 0.2)
        let slid = try XCTUnwrap(handles(app, until: { moved in
            moved["centre"].map { hypot($0.x - centre.x, $0.y - centre.y) > 60 } ?? false
        }), "the figure slid: \(readField(app, "s3giz:"))")
        let travel = CGVector(dx: slid["centre"]!.x - centre.x, dy: slid["centre"]!.y - centre.y)
        XCTAssertGreaterThan((travel.dx * push.dx + travel.dy * push.dy) / (120 * hypot(travel.dx, travel.dy)), 0.9,
                             "…along the arrow it was dragged by")
        attachScreenshot(app, "after the arrow's drag")

        // Mirror: across the shot's middle, so the figure's hips go to the other side of where they started.
        app.buttons["scene3D.mirrorButton"].tap()
        let mirrored = try XCTUnwrap(handles(app, until: { now in
            now["centre"].map { hypot($0.x - slid["centre"]!.x, $0.y - slid["centre"]!.y) > 60 } ?? false
        }), "Mirror moved the figure: \(readField(app, "s3giz:"))")
        XCTAssertLessThan((mirrored["centre"]!.x - centre.x) * (slid["centre"]!.x - centre.x), 0,
                          "Mirror took it to the other side of the middle")

        // One Undo each: back from the mirror, then back from the drag.
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertNotNil(handles(app, until: { $0["centre"].map { hypot($0.x - slid["centre"]!.x, $0.y - slid["centre"]!.y) < 3 } ?? false }),
                        "one Undo undoes the Mirror: \(readField(app, "s3giz:"))")
        app.buttons["sideToolbar.undoButton"].tap()
        XCTAssertNotNil(handles(app, until: { $0["centre"].map { hypot($0.x - centre.x, $0.y - centre.y) < 3 } ?? false }),
                        "another undoes the drag: \(readField(app, "s3giz:"))")

        // Pose: the dots instead of the gizmo; a tapped dot gets its rings.
        enter3DPoseMode(app)
        XCTAssertTrue(app.buttons["scene3D.mode.pose"].isSelected, "Pose is selected")
        XCTAssertTrue(waitFor { self.readField(app, "s3giz:") == "none" && self.readField(app, "s3dots:") != "none" },
                      "Pose shows the dots, not the gizmo: \(readField(app, "s3giz:")) / \(readField(app, "s3dots:"))")
        let shoulder = try XCTUnwrap(dots(app)["upperArmR"], "the right shoulder's dot: \(readField(app, "s3dots:"))")
        at(app, shoulder).tap()
        let rings = try XCTUnwrap(handles(app, until: { $0["bend"] != nil }),
                                  "a tapped joint gets rings: \(readField(app, "s3giz:"))")
        XCTAssertEqual(Set(rings.keys), ["bend", "side", "twist"], "the shoulder's three angles")
        XCTAssertTrue(app.staticTexts["scene3D.jointName"].waitForExistence(timeout: 5), "the joint is named")
        attachScreenshot(app, "a shoulder's rings in Pose, 1080x810")
    }

    // MARK: - Reading the handles where they are drawn

    /// `s3giz:`'s handles, in window points.
    private func handles(_ app: XCUIApplication) -> [String: CGPoint] { points(readField(app, "s3giz:")) }

    private func dots(_ app: XCUIApplication) -> [String: CGPoint] { points(readField(app, "s3dots:")) }

    private func points(_ field: String) -> [String: CGPoint] {
        var out: [String: CGPoint] = [:]
        for item in field.split(separator: ";") {
            let parts = item.split(separator: "@")
            guard parts.count == 2 else { continue }
            let xy = parts[1].split(separator: ":").compactMap { Double($0) }
            if xy.count == 2 { out[String(parts[0])] = CGPoint(x: xy[0], y: xy[1]) }
        }
        return out
    }

    /// The handles once `condition` holds of them, or nil at the timeout.
    private func handles(_ app: XCUIApplication, timeout: TimeInterval = 15,
                         until condition: ([String: CGPoint]) -> Bool) -> [String: CGPoint]? {
        var found: [String: CGPoint]?
        _ = waitFor(timeout: timeout) {
            let now = self.handles(app)
            if condition(now) { found = now }
            return found != nil
        }
        return found
    }

    private func waitFor(timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    private func at(_ app: XCUIApplication, _ point: CGPoint) -> XCUICoordinate {
        let canvas = app.otherElements["canvas.host"], origin = canvas.frame.origin
        return canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x - origin.x,
                                                                                  dy: point.y - origin.y))
    }
}
