import Link
import SwiftUI
import VisionKit

/// Pairing: the camera scans the QR the Mac's pairing window shows, and the ceremony runs.
/// The scanned code stays in memory.
struct PairingSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.dismiss) private var dismiss
    @State private var browser: LinkBrowser?
    @State private var problem: String?
    /// Codes this sheet has tried. A spent code stays in front of the camera after a failure,
    /// and the scanner that comes back would read it again.
    @State private var tried: Set<String> = []

    var body: some View {
        NavigationStack {
            Form {
                switch link.pairing {
                case .idle, .failed:
                    scanning
                case .pairing:
                    Section {
                        LabeledContent("Pairing with your Mac…") { ProgressView() }
                    }
                case .paired:
                    Section {
                        Label("Paired with \(link.mac?.name ?? String(localized: "your Mac", comment: "Stands in for the Mac's name, mid-sentence, when it has none.")).",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    ChecksSection(lines: link.checks)
                }
            }
            .navigationTitle("Pair with your Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(link.pairing == .pairing)
                }
            }
        }
        .interactiveDismissDisabled(link.pairing == .pairing)
        .onAppear {
            // Browsing first brings the Local Network prompt now, not in the middle of the
            // ceremony, whose dial would wait on it.
            browser = LinkBrowser(type: LinkWire.enrollBonjourType)
        }
        .onDisappear {
            browser?.cancel()
            browser = nil
            link.dismissPairing()
        }
    }

    @ViewBuilder private var scanning: some View {
        Section {
            if DataScannerViewController.isSupported {
                QRScanner { text in found(text) }
                    .frame(height: 320)
                    .listRowInsets(EdgeInsets())
            } else {
                ContentUnavailableView("No camera to scan with", systemImage: "camera", description: Text("This device can't scan the pairing code."))
            }
        } footer: {
            Text("On your Mac, open Threshold to show its pairing code, then point the camera at the code. Pairing replaces the Mac paired before.")
        }
        if let problem {
            Section {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        if case .failed(let why) = link.pairing {
            Section {
                Label("Pairing failed: \(why). Make a new code on your Mac and scan it.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func found(_ text: String) {
        guard link.pairing != .pairing, !tried.contains(text) else { return }
        do {
            let payload = try PairingPayload.parse(text)
            problem = nil
            tried.insert(text)
            Task { await link.pair(payload) }
        } catch {
            problem = "That isn't a Threshold pairing code: \(error)"
        }
    }
}

/// Debug builds' checks after a pairing (`PairingChecks`).
struct ChecksSection: View {
    let lines: [String]

    var body: some View {
        if !lines.isEmpty {
            Section("Checks (Debug builds)") {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(.footnote.monospaced())
                        .foregroundStyle(line.hasPrefix("PASS") ? Color.primary : Color.red)
                }
            }
        }
    }
}

/// VisionKit's scanner, for QR codes only.
struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.found = found
        if !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(found: found)
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var found: (String) -> Void

        init(found: @escaping (String) -> Void) {
            self.found = found
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue {
                    found(text)
                }
            }
        }
    }
}
