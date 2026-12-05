import SwiftUI
import VisionKit
import AVFoundation

/// Full-screen camera that closes itself as soon as it reads one barcode.
/// Falls back to typing the number when there's no camera (e.g. the simulator)
/// or camera access is off.
struct BarcodeScannerSheet: View {
    var onFound: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var cameraState: CameraState = .checking
    @State private var manualCode = ""

    private enum CameraState { case checking, ready, unsupported, denied }

    var body: some View {
        NavigationStack {
            Group {
                switch cameraState {
                case .checking:
                    ProgressView()
                case .ready:
                    DataScannerRepresentable { code in
                        finish(with: code)
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .bottom) {
                        Text("Point the camera at the barcode")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.thinMaterial, in: Capsule())
                            .padding(.bottom, 40)
                    }
                case .unsupported, .denied:
                    manualEntry
                }
            }
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { cameraState = await checkCamera() }
        }
    }

    private var manualEntry: some View {
        Form {
            Section {
                Label(cameraState == .denied
                      ? "Camera access is off. Turn it on in Settings › FreshTrack, or type the number under the barcode."
                      : "This device can't scan with the camera. Type the number under the barcode instead.",
                      systemImage: "camera.badge.ellipsis")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Barcode number") {
                TextField("e.g. 3017620422003", text: $manualCode)
                    .keyboardType(.numberPad)
                    .font(.title3.monospacedDigit())
                Button("Look Up") { finish(with: manualCode) }
                    .disabled(manualCode.filter(\.isNumber).count < 6)
            }
        }
    }

    private func finish(with code: String) {
        let digits = code.filter(\.isNumber)
        guard !digits.isEmpty else { return }
        onFound(digits)
        dismiss()
    }

    private func checkCamera() async -> CameraState {
        guard DataScannerViewController.isSupported else { return .unsupported }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return .denied }
        default:
            return .denied
        }
        return DataScannerViewController.isAvailable ? .ready : .denied
    }
}

private struct DataScannerRepresentable: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var handled = false

        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !handled else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let code = barcode.payloadStringValue {
                    handled = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onFound(code)
                    return
                }
            }
        }
    }
}
