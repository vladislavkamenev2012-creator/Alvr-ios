import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AlvrSettings
    @ObservedObject var controller: AlvrClientController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Подключение к ПК (ALVR)") {
                    TextField("IP компьютера (Wi-Fi или USB)", text: $settings.pcIP)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()

                    if !settings.isValidIP {
                        Text("Проверь формат IPv4-адреса")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    HStack {
                        Text("Порт discovery/control")
                        Spacer()
                        TextField("9943", value: $settings.controlPort, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }

                    HStack {
                        Text("Порт потока")
                        Spacer()
                        TextField("9944", value: $settings.streamPort, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }

                    Picker("Кодек", selection: $settings.codec) {
                        ForEach(VideoCodecOption.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }

                    Button("Проверить UDP-доступность ПК") {
                        controller.testConnection(settings: settings)
                    }

                    Text(controller.networkCheckText)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("Для подключения по USB включите «Режим модема» на iPhone и подключите его к ПК кабелем. Узнайте IPv4-адрес сетевого адаптера iPhone на ПК и укажите его выше. UDP-подключение пойдет через USB-сеть; разрешите ALVR входящий UDP-трафик в брандмауэре.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
}
