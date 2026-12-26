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

                    TextField("IPv4-адрес компьютера", text: $settings.pcIP)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()

                    if !settings.isValidIP {
                        Text("Укажите корректный IPv4-адрес")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Text(connectionInstructions)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LabeledContent("Состояние", value: controller.statusText)
                }

                Section("Гироскоп и линзы шлема") {
                    Picker("Частота CoreMotion", selection: $settings.motionHz) {
                        Text("60 Гц").tag(60.0)
                        Text("100 Гц").tag(100.0)
                        Text("120 Гц").tag(120.0)
                    }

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
        case .usbEthernet:
            transportInstructions = "Для проводного соединения нужен Ethernet-адаптер, подключённый к iPhone (USB-C или Lightning) и кабель Ethernet до ПК. Укажите IP проводного интерфейса ПК; при необходимости задайте обоим интерфейсам статические адреса в одной подсети. Один USB-кабель с режимом модема iPhone не создаёт поддерживаемое соединение ALVR от телефона к ПК."
        }

        return "\(transportInstructions) Нажмите «Старт», затем в ALVR Dashboard откройте Devices и нажмите Trust рядом с iPhone. Не включайте Wired Connection в ALVR: этот режим рассчитан на Android/ADB. Выберите H.264 или HEVC; AV1 пока не поддерживается."
    }
}
