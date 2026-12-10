// GazeProjector.swift
// Visual Snow Solace
//
// Projects ARKit eye gaze rays onto the plane of the device screen and
// converts the hit point from metres to window points.
//
// Pipeline (all pure math, no UIKit / SwiftUI):
//
// 1. ARKit gives the face and eye poses in world space. Multiplying by
//    ARCamera.viewMatrix(for: interfaceOrientation) expresses them in
//    "camera axes" that are aligned with the on-screen UI.
// 2. For the front camera those axes are x = toward the user's LEFT,
//    y = up, z = INTO the device (the camera looks along −z, i.e. at the
//    user). A 180° rotation about y (diag(−1, 1, −1)) turns them into
//    "screen axes": x = user's right, y = up, z = toward the user.
//    `flipHorizontal` exists in case a device reports mirrored x; the
//    9-point affine correction also absorbs that kind of error.
//    Before that, EyeSampleBuilder corrects the view matrix for the
//    screen's camera mounting rotation (see CameraMounting), for displays
//    whose camera is physically rotated relative to the display's "up".
// 3. The camera's optical centre is not the screen centre. Its position in
//    window points comes from ScreenGeometry (user-placed in Screen setup,
//    else a table keyed on screen size, else a top-centre fallback), and is
//    converted to metres with the physical scale (points per metre).
// 4. Each gaze ray is intersected with the screen plane z = 0 and the hit
//    point converted back to window points.
//
// Nothing here caches device dimensions: callers build a fresh
// ScreenGeometry from the current window every frame, which matters on
// foldables whose screen size changes.

import Foundation
import simd

// MARK: - Orientation

/// Mirrors UIInterfaceOrientation without importing UIKit.
nonisolated enum ScreenOrientation: String, Codable, Sendable, CaseIterable, Hashable {
    case portrait
    case portraitUpsideDown
    /// UIKit .landscapeLeft: device top is on the RIGHT.
    case landscapeLeft
    /// UIKit .landscapeRight: device top is on the LEFT.
    case landscapeRight

    var isLandscape: Bool { self == .landscapeLeft || self == .landscapeRight }
}

// MARK: - Physical scale

nonisolated enum PhysicalScaleSource: String, Codable, Sendable {
    /// User matched an on-screen rectangle to an ID-1 card.
    case userCalibrated
    /// Pixel density from the built-in model table.
    case modelTable
    /// Unknown model, nothing calibrated: generic iPhone density.
    case estimated
}

nonisolated enum PhysicalScale {
    /// ISO/IEC 7810 ID-1 card (credit / bank / ID card).
    static let cardWidthMM = 85.60
    static let cardHeightMM = 53.98

    /// Typical density of current iPhones; used only when nothing better is known.
    static let fallbackPPI = 460.0

    /// Points per metre for a screen of `ppi` physical pixels per inch and
    /// `nativeScale` physical pixels per point.
    static func pointsPerMeter(ppi: Double, nativeScale: Double) -> Double {
        guard nativeScale > 0 else { return ppi / 3 / 0.0254 }
        return ppi / nativeScale / 0.0254
    }

    /// Picks the best available physical scale. A user calibration for the
    /// current screen wins, then the model table, then a generic estimate.
    static func resolve(modelIdentifier: String, nativeScale: Double,
                        calibratedPointsPerMM: Double?) -> (pointsPerMeter: Double, source: PhysicalScaleSource) {
        if let ppmm = calibratedPointsPerMM, ppmm > 0 {
            return (ppmm * 1000, .userCalibrated)
        }
        if let ppi = DeviceDisplayTable.ppiByModel[modelIdentifier] {
            return (pointsPerMeter(ppi: ppi, nativeScale: nativeScale), .modelTable)
        }
        return (pointsPerMeter(ppi: fallbackPPI, nativeScale: nativeScale), .estimated)
    }
}

// MARK: - Device tables

nonisolated enum DeviceDisplayTable {

    /// Physical display density (pixels per inch) by model identifier.
    /// Only single-display iPhones with face tracking are listed; anything
    /// else (iPads, foldables, future models) falls back to the credit-card
    /// calibration or the generic estimate.
    static let ppiByModel: [String: Double] = [
        "iPhone10,3": 458, "iPhone10,6": 458,                    // X
        "iPhone11,2": 458, "iPhone11,4": 458, "iPhone11,6": 458, // XS, XS Max
        "iPhone11,8": 326,                                       // XR
        "iPhone12,1": 326, "iPhone12,3": 458, "iPhone12,5": 458, // 11, 11 Pro, 11 Pro Max
        "iPhone12,8": 326, "iPhone14,6": 326,                    // SE 2, SE 3
        "iPhone13,1": 476, "iPhone13,2": 460, "iPhone13,3": 460, "iPhone13,4": 458, // 12 family
        "iPhone14,4": 476, "iPhone14,5": 460, "iPhone14,2": 460, "iPhone14,3": 458, // 13 family
        "iPhone14,7": 460, "iPhone14,8": 458, "iPhone15,2": 460, "iPhone15,3": 460, // 14 family
        "iPhone15,4": 460, "iPhone15,5": 460, "iPhone16,1": 460, "iPhone16,2": 460, // 15 family
        "iPhone17,3": 460, "iPhone17,4": 460, "iPhone17,1": 460, "iPhone17,2": 460, // 16 family
        "iPhone17,5": 460,                                       // 16e
        "iPhone18,1": 460, "iPhone18,2": 460, "iPhone18,3": 460, // 17 Pro, 17 Pro Max, 17
    ]

    /// Approximate front-camera position for known portrait screen sizes,
    /// as (horizontal offset from the screen's centre line, distance below
    /// the top edge) in points. Negative `fromTop` means above the display.
    /// These are approximations to a few millimetres; the 9-point affine
    /// correction absorbs the residual offset.
    static let cameraOffsetByScreenKey: [String: (dxFromCenter: Double, fromTop: Double)] = [
        // Notch devices: camera sits right of the earpiece inside the notch.
        "375x812": (38, 14), "414x896": (40, 14), "390x844": (38, 14), "428x926": (40, 14),
        // Dynamic Island devices: camera at the right end of the island.
        "393x852": (44, 29), "430x932": (44, 29), "402x874": (44, 29), "440x956": (44, 29),
        // Home-button devices (SE): camera in the bezel above the display.
        "375x667": (0, -50),
    ]

    /// Fallback when the screen size is unknown (e.g. a foldable's inner
    /// display): top centre of the screen.
    static let fallbackOffset: (dxFromCenter: Double, fromTop: Double) = (0, 0)

    /// Camera position in portrait window points.
    static func portraitCameraPosition(portraitWidth w: Double, portraitHeight h: Double) -> Point2 {
        portraitCameraPosition(portraitWidth: w, portraitHeight: h, userPosition: nil).position
    }

    /// Camera position in portrait window points and where it came from.
    /// A position the user placed in Screen setup wins over the table,
    /// then the table, then the top-centre fallback.
    static func portraitCameraPosition(portraitWidth w: Double, portraitHeight h: Double,
                                       userPosition: Point2?) -> (position: Point2, source: CameraPositionSource) {
        if let user = userPosition, user.x.isFinite, user.y.isFinite {
            return (user, .user)
        }
        let key = ScreenGeometry.screenKey(width: w, height: h)
        if let offset = cameraOffsetByScreenKey[key] {
            return (Point2(x: w / 2 + offset.dxFromCenter, y: offset.fromTop), .table)
        }
        return (Point2(x: w / 2 + fallbackOffset.dxFromCenter, y: fallbackOffset.fromTop), .fallback)
    }

    /// Converts a point given in portrait window coordinates into the window
    /// coordinates of `orientation` (UIKit semantics, see ScreenOrientation).
    static func rotate(_ p: Point2, to orientation: ScreenOrientation,
                       portraitWidth w: Double, portraitHeight h: Double) -> Point2 {
        switch orientation {
        case .portrait:
            return p
        case .portraitUpsideDown:
            return Point2(x: w - p.x, y: h - p.y)
        case .landscapeRight:
            // Device top on the left: portrait top edge becomes the left edge.
            return Point2(x: p.y, y: w - p.x)
        case .landscapeLeft:
            // Device top on the right.
            return Point2(x: h - p.y, y: p.x)
        }
    }

    /// Inverse of `rotate`: window coordinates of `orientation` → portrait.
    static func unrotate(_ p: Point2, from orientation: ScreenOrientation,
                         portraitWidth w: Double, portraitHeight h: Double) -> Point2 {
        switch orientation {
        case .portrait:
            return p
        case .portraitUpsideDown:
            return Point2(x: w - p.x, y: h - p.y)
        case .landscapeRight:
            // x = py, y = w − px  →  px = w − y, py = x
            return Point2(x: w - p.y, y: p.x)
        case .landscapeLeft:
            // x = h − py, y = px  →  px = y, py = h − x
            return Point2(x: p.y, y: h - p.x)
        }
    }
}

// MARK: - Screen geometry

/// Everything the projector needs about the current screen. Built fresh for
/// every frame from the live window, never cached.
nonisolated struct ScreenGeometry: Codable, Equatable, Sendable {
    /// Current window size in points (in the current orientation).
    var widthPt: Double
    var heightPt: Double
    var pointsPerMeter: Double
    var scaleSource: PhysicalScaleSource
    /// Front camera optical centre in window points (may lie outside the window).
    var cameraPositionPt: Point2
    var orientation: ScreenOrientation
    /// Camera mounting rotation applied to this screen (0/90/180/270°), or
    /// nil when none is stored for it yet (then 0° is applied). Optional so
    /// runs saved before it existed still decode.
    var cameraMountingRotationDeg: Int? = nil
    /// Where `cameraPositionPt` came from (nil in older runs).
    var cameraPositionSource: CameraPositionSource? = nil

    /// The mounting rotation actually applied to camera space.
    var appliedMountingRotationDeg: Int { CameraMounting.normalized(cameraMountingRotationDeg ?? 0) }

    var center: Point2 { Point2(x: widthPt / 2, y: heightPt / 2) }

    /// Orientation-independent key such as "393x852" (short × long side,
    /// rounded points). A foldable reports a different key per display.
    var screenKey: String { Self.screenKey(width: widthPt, height: heightPt) }

    static func screenKey(width: Double, height: Double) -> String {
        let a = Int(min(width, height).rounded())
        let b = Int(max(width, height).rounded())
        return "\(a)x\(b)"
    }

    /// Heuristic: a near-square display is most likely a foldable's inner
    /// screen. Standard phones (and folded foldables) are ~2:1.
    var foldStateGuess: String {
        let longSide = max(widthPt, heightPt)
        let shortSide = max(min(widthPt, heightPt), 1)
        return longSide / shortSide < 1.5 ? "likelyUnfolded" : "standardOrFolded"
    }

    /// Window point → screen frame (metres, origin at screen centre, y up, z = 0).
    func screenMeters(from p: Point2) -> SIMD3<Double> {
        SIMD3((p.x - center.x) / pointsPerMeter,
              -(p.y - center.y) / pointsPerMeter,
              0)
    }

    /// Screen-plane metres → window point.
    func windowPoint(fromScreenMeters m: SIMD2<Double>) -> Point2 {
        Point2(x: center.x + m.x * pointsPerMeter,
               y: center.y - m.y * pointsPerMeter)
    }

    var cameraPositionMeters: SIMD3<Double> { screenMeters(from: cameraPositionPt) }
}

// MARK: - Projector

nonisolated struct GazeProjector {
    var geometry: ScreenGeometry
    var flipHorizontal: Bool = false

    /// Rotation from UI-aligned ARKit camera axes to screen axes.
    var cameraToScreenAxes: simd_double3x3 {
        simd_double3x3(diagonal: SIMD3(flipHorizontal ? 1 : -1, 1, -1))
    }

    /// Position in camera space → screen frame.
    func screenPoint(fromCamera p: SIMD3<Double>) -> SIMD3<Double> {
        cameraToScreenAxes * p + geometry.cameraPositionMeters
    }

    /// Direction in camera space → screen frame.
    func screenDirection(fromCamera d: SIMD3<Double>) -> SIMD3<Double> {
        cameraToScreenAxes * d
    }

    /// Intersects a ray with the screen plane z = 0. Returns nil when the
    /// ray is parallel to the plane or points away from it.
    static func intersectScreenPlane(origin: SIMD3<Double>, direction: SIMD3<Double>) -> SIMD2<Double>? {
        guard abs(direction.z) > 1e-9 else { return nil }
        let t = -origin.z / direction.z
        guard t > 0 else { return nil }
        return SIMD2(origin.x + t * direction.x, origin.y + t * direction.y)
    }

    /// Projects one gaze ray given in camera space to window points.
    func gazePoint(originInCamera: SIMD3<Double>, directionInCamera: SIMD3<Double>) -> Point2? {
        let o = screenPoint(fromCamera: originInCamera)
        let d = screenDirection(fromCamera: directionInCamera)
        guard let hit = Self.intersectScreenPlane(origin: o, direction: d) else { return nil }
        let p = geometry.windowPoint(fromScreenMeters: hit)
        guard p.x.isFinite, p.y.isFinite else { return nil }
        return p
    }
}

// MARK: - Affine correction

/// Per-session 2-D affine map learned from the 9-point test:
///   x' = a·x + b·y + c
///   y' = d·x + e·y + f
/// It absorbs constant offsets (camera position), scale errors (screen
/// density) and small rotations / mirroring that the geometric model misses.
nonisolated struct AffineCorrection: Codable, Hashable, Sendable {
    var a: Double, b: Double, c: Double
    var d: Double, e: Double, f: Double

    static let identity = AffineCorrection(a: 1, b: 0, c: 0, d: 0, e: 1, f: 0)

    func apply(_ p: Point2) -> Point2 {
        Point2(x: a * p.x + b * p.y + c,
               y: d * p.x + e * p.y + f)
    }

    /// Least-squares fit mapping `measured` → `target`. Needs at least three
    /// non-collinear points; returns nil for degenerate input.
    static func fit(measured: [Point2], target: [Point2]) -> AffineCorrection? {
        let n = min(measured.count, target.count)
        guard n >= 3 else { return nil }

        // Normalise inputs for numerical stability.
        let mx = measured.prefix(n).reduce(0) { $0 + $1.x } / Double(n)
        let my = measured.prefix(n).reduce(0) { $0 + $1.y } / Double(n)
        let spread = measured.prefix(n).reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) + ($1.y - my) * ($1.y - my) }
        let s = max(sqrt(spread / Double(n)), 1e-9)

        var ata = simd_double3x3()
        var atx = SIMD3<Double>(repeating: 0)
        var aty = SIMD3<Double>(repeating: 0)
        for i in 0..<n {
            let row = SIMD3((measured[i].x - mx) / s, (measured[i].y - my) / s, 1)
            ata = ata + simd_double3x3(columns: (row * row.x, row * row.y, row * row.z))
            atx = atx + row * target[i].x
            aty = aty + row * target[i].y
        }
        let det = ata.determinant
        guard abs(det) > 1e-9 * Double(n * n * n) else { return nil }
        let inv = ata.inverse
        let px = inv * atx
        let py = inv * aty

        // De-normalise: t = p0·(x−mx)/s + p1·(y−my)/s + p2
        return AffineCorrection(
            a: px.x / s, b: px.y / s, c: px.z - px.x * mx / s - px.y * my / s,
            d: py.x / s, e: py.y / s, f: py.z - py.x * mx / s - py.y * my / s)
    }
}
