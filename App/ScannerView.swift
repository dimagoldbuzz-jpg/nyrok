import AVFoundation
import SwiftUI

struct ScannerView: View {
    let found: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isAllowed: Bool?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.back.ignoresSafeArea()
                if isAllowed == true {
                    Camera(found: found).ignoresSafeArea(edges: .bottom)
                } else if isAllowed == false {
                    VStack(spacing: 12) {
                        Text("Нет доступа к камере").font(.title3.weight(.semibold))
                        Button("Открыть настройки") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .navigationTitle("Наведи на QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .task { isAllowed = await AVCaptureDevice.requestAccess(for: .video) }
    }
}

private struct Camera: UIViewRepresentable {
    let found: (String) -> Void

    final class Preview: UIView, AVCaptureMetadataOutputObjectsDelegate {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "nyrok.camera")
        private var found: ((String) -> Void)?

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        init(found: @escaping (String) -> Void) {
            self.found = found
            super.init(frame: .zero)
            let output = AVCaptureMetadataOutput()
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input), session.canAddOutput(output) else { return }
            session.addInput(input)
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            (layer as? AVCaptureVideoPreviewLayer)?.session = session
            (layer as? AVCaptureVideoPreviewLayer)?.videoGravity = .resizeAspectFill
            queue.async { [session] in session.startRunning() }
        }

        required init?(coder: NSCoder) { fatalError() }

        func stop() { queue.async { [session] in session.stopRunning() } }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, let found else { return }
            self.found = nil
            stop()
            found(text)
        }
    }

    func makeUIView(context: Context) -> Preview { Preview(found: found) }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: ()) { view.stop() }
}
