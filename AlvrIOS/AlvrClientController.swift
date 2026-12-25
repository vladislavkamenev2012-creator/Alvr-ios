
import Foundation
import SwiftUI
import MetalKit
import Network
import Combine

final class AlvrClientController: ObservableObject {
    @Published var isRunning = false
    @Published var statusText = "Остановлено"
    @Published var networkCheckText = "Проверка не запускалась"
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
    private var probeConnection: NWConnection?

    func attach(mtkView: MTKView) {
        renderer = StereoRenderer(mtkView: mtkView)
        renderer?.shaderParams = SIMD3<Float>(activeSettings.k1, activeSettings.k2, activeSettings.eyeOffset)
        decoder.onFrame = { [weak self] pb in
            self?.renderer?.updateFrame(pb)
        }
        motion.onPose = { quat, ts in
            alvr_ios_send_head_pose(quat.vector.x, quat.vector.y, quat.vector.z, quat.vector.w, ts)
        }
    }

    func applySettings(_ settings: AlvrSettings) {
        activeSettings = settings
        renderer?.shaderParams = SIMD3<Float>(settings.k1, settings.k2, settings.eyeOffset)
        if isRunning {
            motion.start(hz: settings.motionHz)
        }
    }

    func testConnection(settings: AlvrSettings) {
        guard settings.isValidIP else {
            networkCheckText = "Некорректный IP"
            return
        }
        guard settings.isValidControlPort else {
            networkCheckText = "Некорректный порт"
            return
        }
        probeConnection?.cancel()
        let host = NWEndpoint.Host(settings.pcIP)
        let port = NWEndpoint.Port(rawValue: UInt16(settings.controlPort)) ?? 9943
        let conn = NWConnection(host: host, port: port, using: .udp)
        probeConnection = conn
        networkCheckText = "Отправка UDP-пробы на \(settings.pcIP):\(port)..."

        conn.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    conn.send(content: Data("ALVR_PROBE".utf8), completion: .contentProcessed { err in
                        DispatchQueue.main.async {
                            if let err {
                                self?.networkCheckText = "Ошибка отправки: \(err.localizedDescription)"
                            } else {
                                self?.networkCheckText = "UDP-пакет отправлен (проверь firewall на ПК)"
                            }
                        }
                    })
                case .failed(let err):
                    self?.networkCheckText = "Сбой сети: \(err.localizedDescription)"
                default:
                    break
                }
            }
        }
        conn.start(queue: .global(qos: .userInitiated))
    }

    func start() {
        guard !isRunning else { return }
        guard activeSettings.isValidIP, activeSettings.isValidControlPort else {
            statusText = "Укажи корректный IP ПК в настройках"
            return
        }

        motion.start(hz: activeSettings.motionHz)

        let ctx = Unmanaged.passRetained(self).toOpaque()
        callbackContext = ctx

        let callbacks = AlvrCallbacks(
            ctx: ctx,
            on_frame: { ctx, data, len, ptsMs, _ in
                guard let ctx, let data, len > 0 else { return }
                let ctrl = Unmanaged<AlvrClientController>.fromOpaque(ctx).takeUnretainedValue()
                let bytes = Data(bytes: data, count: Int(len))
                ctrl.decoder.feedAnnexB(bytes, ptsMs: ptsMs)
            }
        )

        let codecHint = activeSettings.codec == .hevc ? "hevc" : "h264"
        let code = activeSettings.pcIP.withCString { ipPtr in
            codecHint.withCString { codecPtr in
                alvr_ios_start(ipPtr, UInt16(activeSettings.controlPort), codecPtr, callbacks)
            }
        }

        if code == 0 {
            isRunning = true
            statusText = "Сессия → \(activeSettings.pcIP):\(activeSettings.controlPort)"
        } else {
            releaseCallbackContext()
            motion.stop()
            statusText = "Ошибка запуска: \(code)"
        }
    }

    func stop() {
        guard isRunning else { return }
        motion.stop()
        alvr_ios_stop()
        releaseCallbackContext()
        isRunning = false
        statusText = "Остановлено"
    }

    private func releaseCallbackContext() {
        if let ctx = callbackContext {
            Unmanaged<AlvrClientController>.fromOpaque(ctx).release()
            callbackContext = nil
        }
    }

    deinit {
        probeConnection?.cancel()
        stop()
    }
}
