import SwiftUI
import ARKit
import RealityKit

struct ARScannerView: UIViewRepresentable {
    @ObservedObject var sessionManager: ARSessionManager

    func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero)
        arView.environment.sceneUnderstanding.options.insert(.occlusion)
        arView.renderOptions.insert(.disableMotionBlur)

        sessionManager.setupSession(for: arView)
        return arView
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
