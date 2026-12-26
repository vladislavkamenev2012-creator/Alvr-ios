
import SwiftUI
import MetalKit

struct MetalVRView: UIViewRepresentable {
    let controller: AlvrClientController

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        controller.attach(mtkView: view)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}

struct ContentView: View {
    @ObservedObject var settings: AlvrSettings
    @ObservedObject var controller: AlvrClientController
    @State private var showControls = true
    @State private var showSettings = false

    var body: some View {
        ZStack {
            MetalVRView(controller: controller)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation { showControls.toggle() }
                }

            if showControls {
                VStack {
                    HStack {
                        Text("\(controller.statusText) · \(settings.connectionMode == .wifi ? settings.pcIP : "USB")")
                            .font(.caption)
                            .padding(8)
                            .background(.black.opacity(0.65))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                        Spacer()

                        Button("Настройки") {
                            showSettings = true
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)

                        Button(controller.isRunning ? "Стоп" : "Старт") {
                            controller.isRunning ? controller.stop() : controller.start()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                }
                .padding()
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: settings, controller: controller)
        }
    }
}
