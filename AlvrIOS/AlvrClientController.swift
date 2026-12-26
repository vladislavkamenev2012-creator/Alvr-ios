
import Foundation
import SwiftUI
import MetalKit
import Combine

final class AlvrClientController: ObservableObject {
    @Published var isRunning = false
    @Published var statusText = "Остановлено"
    @Published var bridgeVersion: String = {
        if let cStr = alvr_ios_version_string() {
            return String(cString: cStr)
        }
        return "unavailable"
    }()

    private let motion = MotionTracker()
    private let decoder = VideoDecoder()
    private var renderer: StereoRenderer?
    private var activeSettings = AlvrSettings()
    private var callbackContext: UnsafeMutableRawPointer?
    private var eventTimer: Timer?

    func attach(mtkView: MTKView) {
        renderer = StereoRenderer(mtkView: mtkView)
        renderer?.shaderParams = SIMD3<Float>(activeSettings.k1, activeSettings.k2, activeSettings.eyeOffset)
        decoder.onFrame = { [weak self] pb in
            self?.renderer?.updateFrame(pb)
        }
        decoder.onError = { [weak self] message in
            DispatchQueue.main.async {
                self?.statusText = message
            }
        }
        motion.onPose = { quat, position, leftHand, rightHand, ts in
            withOptionalFloatBuffer(leftHand) { leftPointer in
                withOptionalFloatBuffer(rightHand) { rightPointer in
                    alvr_ios_send_head_pose(
                        quat.vector.x,
                        quat.vector.y,
                        quat.vector.z,
                        quat.vector.w,
                        position.x,
                        position.y,
                        position.z,
                        leftPointer,
                        rightPointer,
                        ts
                    )
                }
            }
        }
        motion.onError = { [weak self] message in
            DispatchQueue.main.async {
                self?.statusText = message
            }
        }
    }

    func applySettings(_ settings: AlvrSettings) {
        activeSettings = settings
        renderer?.shaderParams = SIMD3<Float>(settings.k1, settings.k2, settings.eyeOffset)
        if isRunning {
            _ = startMotionTracking(settings)
        }
    }

    func start() {
        guard !isRunning else { return }
        let useUSBTunnel = activeSettings.connectionMode == .usbCable
        guard useUSBTunnel || activeSettings.isValidIP else {
            statusText = "Укажите корректный IPv4-адрес ПК в настройках"
            return
        }

        let ctx = Unmanaged.passRetained(self).toOpaque()
        callbackContext = ctx

        let callbacks = AlvrCallbacks(
            ctx: ctx,
            on_frame: { ctx, data, len, ptsNs in
                guard let ctx, let data, len > 0 else { return false }
                let ctrl = Unmanaged<AlvrClientController>.fromOpaque(ctx).takeUnretainedValue()
                let bytes = Data(bytes: data, count: Int(len))
                return ctrl.decoder.feedAnnexB(bytes, ptsMs: ptsNs / 1_000_000)
            }
        )

        let code: Int32
        if useUSBTunnel {
            code = alvr_ios_start(nil, true, callbacks)
        } else {
            code = activeSettings.pcIP.withCString { ip in
                alvr_ios_start(ip, false, callbacks)
            }
        }

        if code == 0 {
            isRunning = true
            statusText = useUSBTunnel ? "Ожидание ALVR по USB…" : "Поиск ALVR-сервера…"
            if !startMotionTracking(activeSettings) {
                alvr_ios_stop()
                releaseCallbackContext()
                isRunning = false
                statusText = "Не удалось запустить ARKit-трекинг"
                return
            }
            eventTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                self?.pollAlvrEvents()
            }
        } else {
            releaseCallbackContext()
            statusText = "Ошибка запуска: \(code)"
        }
    }

    @discardableResult
    private func startMotionTracking(_ settings: AlvrSettings) -> Bool {
        motion.start(
            hz: settings.motionHz,
            headHeight: settings.headHeight,
            handTrackingEnabled: settings.handTrackingEnabled,
            invertPitch: settings.invertPitch,
            invertYaw: settings.invertYaw,
            invertRoll: settings.invertRoll
        )
    }

    func stop() {
        guard isRunning else { return }
        eventTimer?.invalidate()
        eventTimer = nil
        motion.stop()
        alvr_ios_stop()
        releaseCallbackContext()
        isRunning = false
        statusText = "Остановлено"
    }

    private func pollAlvrEvents() {
        var event = AlvrEvent(kind: 0, codec: -1)
        while alvr_ios_poll_event(&event) {
            switch event.kind {
            case 1:
                statusText = readBridgeStatus()
            case 2:
                alvr_ios_send_view_params(0.064)
                statusText = "Подключено к ALVR, запускается поток…"
            case 3:
                statusText = "Поток прерван; ALVR пытается подключиться снова…"
            case 4:
                configureDecoder(codec: event.codec)
            default:
                break
            }
        }
    }

    private func readBridgeStatus() -> String {
        let required = alvr_ios_copy_status(nil, 0)
        guard required > 1 else { return "Поиск ALVR-сервера…" }
        var bytes = [CChar](repeating: 0, count: Int(required))
        bytes.withUnsafeMutableBufferPointer { buffer in
            _ = alvr_ios_copy_status(buffer.baseAddress, buffer.count)
        }
        return String(cString: bytes)
    }

    private func configureDecoder(codec: Int32) {
        guard codec == 0 || codec == 1 else {
            statusText = "Выберите H.264 или HEVC в настройках ALVR на ПК"
            return
        }

        let required = alvr_ios_copy_decoder_config(nil, 0)
        guard required > 0 else {
            statusText = "ALVR не передал конфигурацию видеодекодера"
            return
        }

        var bytes = [UInt8](repeating: 0, count: Int(required))
        bytes.withUnsafeMutableBufferPointer { buffer in
            _ = alvr_ios_copy_decoder_config(buffer.baseAddress, buffer.count)
        }
        decoder.configure(codec: codec, config: Data(bytes))
    }

    private func releaseCallbackContext() {
        if let ctx = callbackContext {
            Unmanaged<AlvrClientController>.fromOpaque(ctx).release()
            callbackContext = nil
        }
    }

    deinit {
        stop()
    }
}

private func withOptionalFloatBuffer<Result>(
    _ values: [Float]?,
    body: (UnsafePointer<Float>?) -> Result
) -> Result {
    guard let values else { return body(nil) }
    return values.withUnsafeBufferPointer { body($0.baseAddress) }
}
