import ARKit
import CoreVideo
import Foundation
import simd
import Vision

final class MotionTracker: NSObject, ARSessionDelegate {
    private let session = ARSession()
    private let queue = DispatchQueue(label: "com.alvrios.arkit", qos: .userInteractive)
    private let poseLock = NSLock()
    private var referenceTransform: simd_float4x4?
    private var frameInterval = 0.0
    private var lastFrameTimestamp = 0.0
    private var invertPitch = true
    private var invertYaw = false
    private var invertRoll = true
    private var headHeight: Float = 1.65
    private var handTrackingEnabled = true
    private var lastHandDetectionTimestamp = 0.0
    private var leftHandPositions: [Float]?
    private var rightHandPositions: [Float]?
    private var handDetectionErrorReported = false
    private let handPoseRequest = VNDetectHumanHandPoseRequest()
    var onPose: ((simd_quatf, SIMD3<Float>, [Float]?, [Float]?, UInt64) -> Void)?
    var onError: ((String) -> Void)?

    override init() {
        super.init()
        session.delegate = self
        session.delegateQueue = queue
    }

    @discardableResult
    func start(
        hz: Double,
        headHeight: Float,
        handTrackingEnabled: Bool,
        invertPitch: Bool,
        invertYaw: Bool,
        invertRoll: Bool
    ) -> Bool {
        stop()
        guard ARWorldTrackingConfiguration.isSupported else {
            onError?("Это устройство не поддерживает позиционный трекинг ARKit")
            return false
        }

        poseLock.lock()
        referenceTransform = nil
        frameInterval = 1.0 / max(30.0, hz)
        lastFrameTimestamp = 0
        lastHandDetectionTimestamp = 0
        leftHandPositions = nil
        rightHandPositions = nil
        handDetectionErrorReported = false
        self.invertPitch = invertPitch
        self.invertYaw = invertYaw
        self.invertRoll = invertRoll
        self.headHeight = min(max(headHeight, 0.5), 2.5)
        self.handTrackingEnabled = handTrackingEnabled
        poseLock.unlock()

        session.run(
            makeConfiguration(handTrackingEnabled: handTrackingEnabled),
            options: [.resetTracking, .removeExistingAnchors]
        )
        return true
    }

    private func makeConfiguration(handTrackingEnabled: Bool) -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = []
        configuration.environmentTexturing = .none
        if handTrackingEnabled && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            configuration.frameSemantics.insert(.sceneDepth)
        }
        return configuration
    }

    func stop() {
        session.pause()
        poseLock.lock()
        referenceTransform = nil
        poseLock.unlock()
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard case .normal = frame.camera.trackingState else { return }

        let currentTransform = frame.camera.transform
        poseLock.lock()
        guard frame.timestamp - lastFrameTimestamp >= frameInterval else {
            poseLock.unlock()
            return
        }
        lastFrameTimestamp = frame.timestamp
        let reference = referenceTransform ?? currentTransform
        referenceTransform = reference
        let invertPitch = self.invertPitch
        let invertYaw = self.invertYaw
        let invertRoll = self.invertRoll
        let headHeight = self.headHeight
        let handTrackingEnabled = self.handTrackingEnabled
        let shouldDetectHands = handTrackingEnabled
            && frame.timestamp - lastHandDetectionTimestamp >= (1.0 / 30.0)
        if shouldDetectHands {
            lastHandDetectionTimestamp = frame.timestamp
        } else if !handTrackingEnabled {
            leftHandPositions = nil
            rightHandPositions = nil
        }
        poseLock.unlock()

        let relativeTransform = simd_inverse(reference) * currentTransform
        let rotationMatrix = simd_float3x3(
            columns: (
                SIMD3<Float>(
                    relativeTransform.columns.0.x,
                    relativeTransform.columns.0.y,
                    relativeTransform.columns.0.z
                ),
                SIMD3<Float>(
                    relativeTransform.columns.1.x,
                    relativeTransform.columns.1.y,
                    relativeTransform.columns.1.z
                ),
                SIMD3<Float>(
                    relativeTransform.columns.2.x,
                    relativeTransform.columns.2.y,
                    relativeTransform.columns.2.z
                )
            )
        )
        let relativeRotation = simd_quatf(rotationMatrix)

        let orientation = simd_quatf(
            ix: invertPitch ? -relativeRotation.vector.x : relativeRotation.vector.x,
            iy: invertYaw ? -relativeRotation.vector.y : relativeRotation.vector.y,
            iz: invertRoll ? -relativeRotation.vector.z : relativeRotation.vector.z,
            r: relativeRotation.vector.w
        )

        let cameraPosition = SIMD3<Float>(
            relativeTransform.columns.3.x,
            relativeTransform.columns.3.y,
            relativeTransform.columns.3.z
        )
        var headsetPosition = cameraPosition
        headsetPosition.y += headHeight

        if shouldDetectHands {
            do {
                let detectedHands = try detectHands(
                    in: frame,
                    relativeTransform: relativeTransform,
                    headHeight: headHeight
                )
                poseLock.lock()
                leftHandPositions = detectedHands.left
                rightHandPositions = detectedHands.right
                poseLock.unlock()
            } catch {
                poseLock.lock()
                let shouldReport = !handDetectionErrorReported
                handDetectionErrorReported = true
                leftHandPositions = nil
                rightHandPositions = nil
                poseLock.unlock()
                if shouldReport {
                    onError?("Ошибка распознавания рук: \(error.localizedDescription)")
                }
            }
        }

        poseLock.lock()
        let leftHandPositions = self.leftHandPositions
        let rightHandPositions = self.rightHandPositions
        poseLock.unlock()

        let timestampNs = UInt64(max(0, frame.timestamp) * 1_000_000_000)
        onPose?(orientation, headsetPosition, leftHandPositions, rightHandPositions, timestampNs)
    }

    private func detectHands(
        in frame: ARFrame,
        relativeTransform: simd_float4x4,
        headHeight: Float
    ) throws -> (left: [Float]?, right: [Float]?) {
        handPoseRequest.maximumHandCount = 2
        let handler = VNImageRequestHandler(
            cvPixelBuffer: frame.capturedImage,
            orientation: .up,
            options: [:]
        )
        try handler.perform([handPoseRequest])

        guard let observations = handPoseRequest.results, !observations.isEmpty else {
            return (nil, nil)
        }

        let imageWidth = CVPixelBufferGetWidth(frame.capturedImage)
        let imageHeight = CVPixelBufferGetHeight(frame.capturedImage)
        let intrinsics = frame.camera.intrinsics
        let fx = intrinsics.columns.0.x
        let fy = intrinsics.columns.1.y
        let cx = intrinsics.columns.2.x
        let cy = intrinsics.columns.2.y

        let depthMap = frame.sceneDepth?.depthMap
        if let depthMap {
            CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        }
        defer {
            if let depthMap {
                CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
            }
        }
        let depthBaseAddress: UnsafePointer<Float32>?
        if let depthMap, let baseAddress = CVPixelBufferGetBaseAddress(depthMap) {
            depthBaseAddress = UnsafePointer(baseAddress.assumingMemoryBound(to: Float32.self))
        } else {
            depthBaseAddress = nil
        }
        let depthWidth = depthMap.map { CVPixelBufferGetWidth($0) } ?? 0
        let depthHeight = depthMap.map { CVPixelBufferGetHeight($0) } ?? 0
        let depthRowStride = depthMap.map {
            CVPixelBufferGetBytesPerRow($0) / MemoryLayout<Float32>.stride
        } ?? 0

        var left: [Float]?
        var right: [Float]?
        for observation in observations {
            guard let hand = makeHandSkeleton(
                from: observation,
                relativeTransform: relativeTransform,
                headHeight: headHeight,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                fx: fx,
                fy: fy,
                cx: cx,
                cy: cy,
                depthBaseAddress: depthBaseAddress,
                depthWidth: depthWidth,
                depthHeight: depthHeight,
                depthRowStride: depthRowStride
            ) else {
                continue
            }
            switch observation.chirality {
            case .left:
                left = hand
            case .right:
                right = hand
            @unknown default:
                continue
            }
        }
        return (left, right)
    }

    private func makeHandSkeleton(
        from observation: VNHumanHandPoseObservation,
        relativeTransform: simd_float4x4,
        headHeight: Float,
        imageWidth: Int,
        imageHeight: Int,
        fx: Float,
        fy: Float,
        cx: Float,
        cy: Float,
        depthBaseAddress: UnsafePointer<Float32>?,
        depthWidth: Int,
        depthHeight: Int,
        depthRowStride: Int
    ) -> [Float]? {
        let names: [VNHumanHandPoseObservation.JointName] = [
            .wrist,
            .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
            .indexMCP, .indexPIP, .indexDIP, .indexTip,
            .middleMCP, .middlePIP, .middleDIP, .middleTip,
            .ringMCP, .ringPIP, .ringDIP, .ringTip,
            .littleMCP, .littlePIP, .littleDIP, .littleTip
        ]
        guard let recognized = try? observation.recognizedPoints(.all) else { return nil }
        var points: [CGPoint] = []
        points.reserveCapacity(names.count)
        for name in names {
            guard let point = recognized[name], point.confidence >= 0.2 else { return nil }
            points.append(point.location)
        }

        let projectedHandWidth = hypot(
            Float(points[5].x - points[17].x) * Float(imageWidth),
            Float(points[5].y - points[17].y) * Float(imageHeight)
        )
        guard projectedHandWidth > 1 else { return nil }
        let estimatedDepth = min(max(fx * 0.075 / projectedHandWidth, 0.2), 1.5)

        func localPosition(_ point: CGPoint) -> SIMD3<Float> {
            let u = Float(point.x) * Float(imageWidth)
            let v = (1 - Float(point.y)) * Float(imageHeight)
            var depth = estimatedDepth
            if let depthBaseAddress, depthWidth > 0, depthHeight > 0, depthRowStride > 0 {
                let x = min(max(Int(Float(point.x) * Float(depthWidth)), 0), depthWidth - 1)
                let y = min(max(Int((1 - Float(point.y)) * Float(depthHeight)), 0), depthHeight - 1)
                let measuredDepth = depthBaseAddress[y * depthRowStride + x]
                if measuredDepth.isFinite && (0.15...4.0).contains(measuredDepth) {
                    depth = measuredDepth
                }
            }
            return SIMD3<Float>(
                (u - cx) * depth / fx,
                (cy - v) * depth / fy,
                -depth
            )
        }

        let palm = CGPoint(
            x: (points[0].x + points[5].x + points[9].x + points[13].x + points[17].x) / 5,
            y: (points[0].y + points[5].y + points[9].y + points[13].y + points[17].y) / 5
        )
        func midpoint(_ first: CGPoint, _ second: CGPoint) -> CGPoint {
            CGPoint(x: (first.x + second.x) / 2, y: (first.y + second.y) / 2)
        }
        let skeletonPoints: [CGPoint] = [
            palm, points[0],
            points[1], points[2], points[3], points[4],
            points[5], points[6], midpoint(points[6], points[7]), points[7], points[8],
            points[9], points[10], midpoint(points[10], points[11]), points[11], points[12],
            points[13], points[14], midpoint(points[14], points[15]), points[15], points[16],
            points[17], points[18], midpoint(points[18], points[19]), points[19], points[20]
        ]

        return skeletonPoints.flatMap { point -> [Float] in
            let cameraPoint = localPosition(point)
            let referencePoint = relativeTransform * SIMD4<Float>(
                cameraPoint.x,
                cameraPoint.y,
                cameraPoint.z,
                1
            )
            return [referencePoint.x, referencePoint.y + headHeight, referencePoint.z]
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        onError?("Ошибка ARKit: \(error.localizedDescription)")
    }

    func sessionWasInterrupted(_ session: ARSession) {
        onError?("ARKit приостановлен; освободите заднюю камеру")
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        poseLock.lock()
        referenceTransform = nil
        poseLock.unlock()
        poseLock.lock()
        let handTrackingEnabled = self.handTrackingEnabled
        poseLock.unlock()
        session.run(
            makeConfiguration(handTrackingEnabled: handTrackingEnabled),
            options: [.resetTracking, .removeExistingAnchors]
        )
    }
}
