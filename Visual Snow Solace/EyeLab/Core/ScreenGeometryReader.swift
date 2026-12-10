// ScreenGeometryReader.swift
// Visual Snow Solace
//
// Reads the live window / screen state from UIKit and turns it into a
// ScreenGeometry. Called every frame: the device may be a foldable whose
// screen size changes at any time, so nothing here is cached.

import Foundation
import UIKit

enum ScreenGeometryReader {

    /// The foreground window scene, if any.
    static var currentScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    static var currentWindow: UIWindow? {
        guard let scene = currentScene else { return nil }
        return scene.keyWindow ?? scene.windows.first
    }

    /// Safe-area insets of the current window, in window points.
    static var safeAreaInsets: UIEdgeInsets {
        currentWindow?.safeAreaInsets ?? .zero
    }

    /// Builds the geometry for the current window with only scale
    /// calibrations known (no mounting rotation, no user camera position).
    /// - Parameter calibrations: user scale calibrations, points per
    ///   millimetre keyed by `ScreenGeometry.screenKey`.
    static func current(calibrations: [String: Double]) -> ScreenGeometry? {
        current(setup: ScreenSetupValues(pointsPerMMByScreen: calibrations))
    }

    /// Builds the geometry for the current window, applying everything the
    /// user stored for this screen in Screen setup.
    static func current(setup: ScreenSetupValues) -> ScreenGeometry? {
        guard let scene = currentScene else { return nil }
        let bounds = (scene.keyWindow ?? scene.windows.first)?.bounds ?? scene.screen.bounds
        let width = Double(bounds.width)
        let height = Double(bounds.height)
        guard width > 0, height > 0 else { return nil }

        let orientation = ScreenOrientation(scene.effectiveGeometry.interfaceOrientation)
        let portraitWidth = orientation.isLandscape ? height : width
        let portraitHeight = orientation.isLandscape ? width : height
        let key = ScreenGeometry.screenKey(width: width, height: height)

        let scale = PhysicalScale.resolve(modelIdentifier: modelIdentifier,
                                          nativeScale: Double(scene.screen.nativeScale),
                                          calibratedPointsPerMM: setup.pointsPerMMByScreen[key])
        let portraitCamera = DeviceDisplayTable.portraitCameraPosition(portraitWidth: portraitWidth,
                                                                       portraitHeight: portraitHeight,
                                                                       userPosition: setup.cameraPositionByScreen[key])
        let camera = DeviceDisplayTable.rotate(portraitCamera.position, to: orientation,
                                               portraitWidth: portraitWidth, portraitHeight: portraitHeight)

        return ScreenGeometry(widthPt: width, heightPt: height,
                              pointsPerMeter: scale.pointsPerMeter, scaleSource: scale.source,
                              cameraPositionPt: camera, orientation: orientation,
                              cameraMountingRotationDeg: setup.mountingRotationByScreen[key].map(CameraMounting.normalized),
                              cameraPositionSource: portraitCamera.source)
    }

    /// Hardware model identifier such as "iPhone16,1" (simulator-aware).
    nonisolated static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static var systemVersion: String { UIDevice.current.systemVersion }
}

extension ScreenOrientation {
    nonisolated init(_ orientation: UIInterfaceOrientation) {
        switch orientation {
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        default: self = .portrait
        }
    }

    nonisolated var uiInterfaceOrientation: UIInterfaceOrientation {
        switch self {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        }
    }
}
