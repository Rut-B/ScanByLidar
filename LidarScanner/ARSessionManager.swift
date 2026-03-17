import Foundation
import ARKit
import RealityKit
import Combine

/// Represents a single 3D point with color information
struct PointCloudPoint {
    let x: Float
    let y: Float
    let z: Float
    let r: UInt8
    let g: UInt8
    let b: UInt8
}

class ARSessionManager: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isScanning = false
    @Published var isPersonDetected = false
    @Published var personPointCount = 0

    private var arView: ARView?
    private var personPoints: [PointCloudPoint] = []
    private let pointsLock = NSLock()
    private var frameCounter = 0
    private let processEveryNthFrame = 3 // Process every 3rd frame for performance

    func setupSession(for arView: ARView) {
        self.arView = arView
        arView.session.delegate = self

        let configuration = ARWorldTrackingConfiguration()

        // Enable LiDAR scene depth
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            configuration.frameSemantics.insert(.sceneDepth)
        }

        // Enable person segmentation
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            configuration.frameSemantics.insert(.personSegmentationWithDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentation) {
            configuration.frameSemantics.insert(.personSegmentation)
        }

        configuration.environmentTexturing = .automatic

        arView.session.run(configuration)
    }

    func startScanning() {
        pointsLock.lock()
        personPoints.removeAll()
        pointsLock.unlock()

        isScanning = true
        personPointCount = 0
        frameCounter = 0
    }

    func stopScanning() {
        isScanning = false
    }

    func resetScan() {
        stopScanning()
        pointsLock.lock()
        personPoints.removeAll()
        pointsLock.unlock()
        personPointCount = 0
        isPersonDetected = false
    }

    func getPersonPoints() -> [PointCloudPoint] {
        pointsLock.lock()
        let copy = personPoints
        pointsLock.unlock()
        return copy
    }

    // MARK: - ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard isScanning else {
            // Still check for person detection even when not scanning
            updatePersonDetection(frame: frame)
            return
        }

        frameCounter += 1
        guard frameCounter % processEveryNthFrame == 0 else { return }

        updatePersonDetection(frame: frame)

        guard isPersonDetected else { return }

        // Process the frame to extract person points
        processFrame(frame)
    }

    private func updatePersonDetection(frame: ARFrame) {
        guard let segmentationBuffer = frame.segmentationBuffer else {
            DispatchQueue.main.async {
                self.isPersonDetected = false
            }
            return
        }

        CVPixelBufferLockBaseAddress(segmentationBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(segmentationBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(segmentationBuffer)
        let height = CVPixelBufferGetHeight(segmentationBuffer)
        guard let baseAddress = CVPixelBufferGetBaseAddress(segmentationBuffer) else {
            DispatchQueue.main.async { self.isPersonDetected = false }
            return
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(segmentationBuffer)
        let buffer = baseAddress.assumingMemoryBound(to: UInt8.self)

        // Check if any person pixels exist
        var hasPersonPixels = false
        let strideX = max(1, width / 20)
        let strideY = max(1, height / 20)
        for y in stride(from: 0, to: height, by: strideY) {
            for x in stride(from: 0, to: width, by: strideX) {
                let index = y * bytesPerRow + x
                if buffer[index] > 128 {
                    hasPersonPixels = true
                    break
                }
            }
            if hasPersonPixels { break }
        }

        DispatchQueue.main.async {
            self.isPersonDetected = hasPersonPixels
        }
    }

    private func processFrame(_ frame: ARFrame) {
        guard let depthData = frame.sceneDepth,
              let segmentationBuffer = frame.segmentationBuffer else {
            return
        }

        let depthMap = depthData.depthMap
        let confidenceMap = depthData.confidenceMap

        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        CVPixelBufferLockBaseAddress(segmentationBuffer, .readOnly)
        if let cm = confidenceMap {
            CVPixelBufferLockBaseAddress(cm, .readOnly)
        }
        defer {
            CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(segmentationBuffer, .readOnly)
            if let cm = confidenceMap {
                CVPixelBufferUnlockBaseAddress(cm, .readOnly)
            }
        }

        let depthWidth = CVPixelBufferGetWidth(depthMap)
        let depthHeight = CVPixelBufferGetHeight(depthMap)
        let segWidth = CVPixelBufferGetWidth(segmentationBuffer)
        let segHeight = CVPixelBufferGetHeight(segmentationBuffer)

        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap),
              let segBase = CVPixelBufferGetBaseAddress(segmentationBuffer) else {
            return
        }

        let depthBytesPerRow = CVPixelBufferGetBytesPerRow(depthMap)
        let segBytesPerRow = CVPixelBufferGetBytesPerRow(segmentationBuffer)

        let depthPointer = depthBase.assumingMemoryBound(to: Float32.self)
        let segPointer = segBase.assumingMemoryBound(to: UInt8.self)

        // Get camera intrinsics
        let intrinsics = frame.camera.intrinsics
        let fx = intrinsics[0][0]
        let fy = intrinsics[1][1]
        let cx = intrinsics[2][0]
        let cy = intrinsics[2][1]

        // Camera transform
        let cameraTransform = frame.camera.transform

        // Captured image for color data
        let capturedImage = frame.capturedImage
        CVPixelBufferLockBaseAddress(capturedImage, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(capturedImage, .readOnly) }

        let imageWidth = CVPixelBufferGetWidth(capturedImage)
        let imageHeight = CVPixelBufferGetHeight(capturedImage)

        // Get Y plane for luminance (we'll use grayscale for color since YCbCr conversion is complex)
        let yPlane = CVPixelBufferGetBaseAddressOfPlane(capturedImage, 0)
        let yBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(capturedImage, 0)
        let cbcrPlane = CVPixelBufferGetBaseAddressOfPlane(capturedImage, 1)
        let cbcrBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(capturedImage, 1)

        // Confidence map processing
        var confidencePointer: UnsafeMutablePointer<UInt8>?
        var confidenceBytesPerRow = 0
        if let cm = confidenceMap {
            confidencePointer = CVPixelBufferGetBaseAddress(cm)?.assumingMemoryBound(to: UInt8.self)
            confidenceBytesPerRow = CVPixelBufferGetBytesPerRow(cm)
        }

        // Sample points from depth map where segmentation shows a person
        var newPoints: [PointCloudPoint] = []
        let sampleStep = 2 // Sample every 2nd pixel for density

        for y in stride(from: 0, to: depthHeight, by: sampleStep) {
            for x in stride(from: 0, to: depthWidth, by: sampleStep) {
                // Check confidence (skip low confidence points)
                if let cp = confidencePointer {
                    let confIndex = y * confidenceBytesPerRow + x
                    if cp[confIndex] < 1 { // ARConfidenceLevel: 0=low, 1=medium, 2=high
                        continue
                    }
                }

                // Check person segmentation mask
                let segX = x * segWidth / depthWidth
                let segY = y * segHeight / depthHeight
                let segIndex = segY * segBytesPerRow + segX
                guard segPointer[segIndex] > 128 else { continue }

                // Get depth
                let depthIndex = y * (depthBytesPerRow / MemoryLayout<Float32>.stride) + x
                let depth = depthPointer[depthIndex]

                // Filter invalid depths
                guard depth > 0.1 && depth < 5.0 else { continue }

                // Convert to 3D point in camera space
                let xCamera = (Float(x) - cx) * depth / fx
                let yCamera = (Float(y) - cy) * depth / fy
                let zCamera = -depth

                // Transform to world space
                let localPoint = SIMD4<Float>(xCamera, yCamera, zCamera, 1.0)
                let worldPoint = cameraTransform * localPoint

                // Get color from captured image
                let imgX = x * imageWidth / depthWidth
                let imgY = y * imageHeight / depthHeight

                var r: UInt8 = 180
                var g: UInt8 = 180
                var b: UInt8 = 180

                if let yPtr = yPlane?.assumingMemoryBound(to: UInt8.self),
                   let cbcrPtr = cbcrPlane?.assumingMemoryBound(to: UInt8.self) {
                    let yValue = Float(yPtr[imgY * yBytesPerRow + imgX])
                    let cbcrIndex = (imgY / 2) * cbcrBytesPerRow + (imgX / 2) * 2
                    let cb = Float(cbcrPtr[cbcrIndex]) - 128.0
                    let cr = Float(cbcrPtr[cbcrIndex + 1]) - 128.0

                    // YCbCr to RGB conversion
                    let rFloat = yValue + 1.402 * cr
                    let gFloat = yValue - 0.344136 * cb - 0.714136 * cr
                    let bFloat = yValue + 1.772 * cb

                    r = UInt8(clamping: Int(max(0, min(255, rFloat))))
                    g = UInt8(clamping: Int(max(0, min(255, gFloat))))
                    b = UInt8(clamping: Int(max(0, min(255, bFloat))))
                }

                let point = PointCloudPoint(
                    x: worldPoint.x,
                    y: worldPoint.y,
                    z: worldPoint.z,
                    r: r, g: g, b: b
                )
                newPoints.append(point)
            }
        }

        // Add new points to the collection
        pointsLock.lock()
        personPoints.append(contentsOf: newPoints)

        // Limit total points to prevent memory issues (keep last 500K points)
        let maxPoints = 500_000
        if personPoints.count > maxPoints {
            personPoints = Array(personPoints.suffix(maxPoints))
        }
        pointsLock.unlock()

        DispatchQueue.main.async {
            self.personPointCount = self.personPoints.count
        }
    }
}
