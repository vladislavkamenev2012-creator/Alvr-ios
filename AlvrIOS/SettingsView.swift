import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AlvrSettings
    @ObservedObject var controller: AlvrClientController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Подключение к ПК (ALVR)") {
                    Picker("Тип подключения", selection: $settings.connectionMode) {
                        ForEach(AlvrConnectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    if settings.connectionMode == .wifi {
                        TextField("IPv4-адрес компьютера", text: $settings.pcIP)
                            .keyboardType(.decimalPad)
                            .autocorrectionDisabled()

                        if !settings.isValidIP {
                            Text("Укажите корректный IPv4-адрес")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    Text(connectionInstructions)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LabeledContent("Состояние", value: controller.statusText)
                }

                Section("6DoF и линзы шлема") {
                    Text("6DoF использует ARKit и заднюю камеру. Камера должна видеть комнату; её изображение не показывается и не записывается. Высота задаёт положение глаз над полом.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("Отслеживание рук", isOn: $settings.handTrackingEnabled)
                    Text("Руки должны попадать в изображение задней камеры. Для управления жестами включите Hand Tracking / Gestures в настройках ALVR на ПК.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading) {
                        Text("Высота глаз от пола: \(settings.headHeight, specifier: "%.2f") м")
                        Slider(value: $settings.headHeight, in: 0.5...2.5, step: 0.01)
                    }

                    Picker("Частота трекинга", selection: $settings.motionHz) {
                        Text("60 Гц").tag(60.0)
                        Text("100 Гц").tag(100.0)
                        Text("120 Гц").tag(120.0)
                    }

                    Toggle("Инвертировать наклон вверх/вниз", isOn: $settings.invertPitch)
                    Toggle("Инвертировать поворот влево/вправо", isOn: $settings.invertYaw)
                    Toggle("Инвертировать наклон к плечу", isOn: $settings.invertRoll)

                    VStack(alignment: .leading) {
                        Text("Дисторсия k1: \(settings.k1, specifier: "%.2f")")
                        Slider(value: $settings.k1, in: 0.0...0.5)
                    }

                    VStack(alignment: .leading) {
                        Text("Дисторсия k2: \(settings.k2, specifier: "%.2f")")
                        Slider(value: $settings.k2, in: 0.0...0.2)
                    }

                    VStack(alignment: .leading) {
                        Text("Сдвиг глаз (IPD trim): \(settings.eyeOffset, specifier: "%.3f")")
                        Slider(value: $settings.eyeOffset, in: -0.05...0.05)
                    }
                }

                Section("Диагностика") {
                    LabeledContent("FFI Bridge", value: controller.bridgeVersion)
                    LabeledContent("Статус", value: controller.statusText)
                }
            }
            .navigationTitle("Настройки ALVR")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        controller.applySettings(settings)
                        dismiss()
                    }
                }
            }
        }
    }

    private var connectionInstructions: String {
        let transportInstructions: String
        switch settings.connectionMode {
        case .wifi:
            transportInstructions = "Подключите iPhone и ПК к одной сети Wi-Fi и укажите IP компьютера в этой сети."
        case .usbCable:
            transportInstructions = "Подключите iPhone одним USB-кабелем к ПК и подтвердите доверие компьютеру на iPhone. На ПК запустите scripts/windows-usb-bridge.ps1 (нужен iproxy.exe от libimobiledevice и драйвер Apple Mobile Device). В ALVR Dashboard добавьте доверенное устройство с IP 127.0.0.1. Не включайте отдельный переключатель Wired Connection — он требует Android/ADB."
        }

        return "\(transportInstructions) Нажмите «Старт» в приложении. Выберите H.264 или HEVC; AV1 пока не поддерживается."
    }
}
