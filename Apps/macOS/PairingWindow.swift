import AppKit
import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI

/// What the pairing window shows. `LinkService` drives it.
@MainActor
@Observable
final class PairingModel {
    enum Status: Equatable {
        /// The QR is live.
        case waiting
        /// A phone presented the token; the QR is spent.
        case pairing
        case paired
        /// The ceremony ended without a pairing; `reason` says how. The QR is spent.
        case failed(String)
    }

    var status: Status = .waiting
    var qr: NSImage
    var deadline: Date
    /// The Bonjour service's name, which the phone shows too.
    let name: String
    /// A phone is paired already, and this pairing replaces it.
    let replacing: Bool
    @ObservationIgnored var newCode: () -> Void = {}
    @ObservationIgnored var cancel: () -> Void = {}

    init(qr: NSImage, deadline: Date, name: String, replacing: Bool) {
        self.qr = qr
        self.deadline = deadline
        self.name = name
        self.replacing = replacing
    }

    /// The QR for `payload`'s bytes, drawn with square modules. Only this window shows it.
    static func qr(_ payload: Data) -> NSImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = payload
        filter.correctionLevel = "M"
        let image = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let representation = NSCIImageRep(ciImage: image)
        let qr = NSImage(size: representation.size)
        qr.addRepresentation(representation)
        return qr
    }
}

struct PairingView: View {
    let model: PairingModel

    var body: some View {
        VStack(spacing: 14) {
            Text("Pair your iPhone")
                .font(.title2.bold())
            Image(nsImage: model.qr)
                .interpolation(.none)
                .resizable()
                .frame(width: 240, height: 240)
                .opacity(model.status == .waiting ? 1 : 0.15)
                .accessibilityLabel("Pairing code")
            Text(model.name)
                .font(.headline.monospaced())
            Text("On your iPhone, open Threshold, go to Settings, tap Pair with your Mac, and scan this code.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if model.replacing {
                Text("Pairing again replaces the iPhone that's paired now.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            StatusLine(status: model.status, deadline: model.deadline)
            HStack {
                Button("New Code") { model.newCode() }
                    .disabled(model.status == .pairing || model.status == .paired)
                Button("Cancel", role: .cancel) { model.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 380)
    }
}

private struct StatusLine: View {
    let status: PairingModel.Status
    let deadline: Date

    var body: some View {
        switch status {
        case .waiting:
            HStack(spacing: 4) {
                Text("Waiting for your iPhone. The code expires in")
                Text(timerInterval: Date.now...max(deadline, Date.now), countsDown: true)
                    .monospacedDigit()
            }
            .foregroundStyle(.secondary)
        case .pairing:
            Label("Pairing with an iPhone…", systemImage: "iphone.radiowaves.left.and.right")
        case .paired:
            Label("Paired.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
        }
    }
}

/// The transient window: floating, brought forward with `activate()` (probe 5). Closing it
/// ends the pairing.
@MainActor
final class PairingWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let closed: () -> Void

    init(model: PairingModel, closed: @escaping () -> Void) {
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        self.closed = closed
        super.init()
        window.title = "Threshold"
        window.contentViewController = NSHostingController(rootView: PairingView(model: model))
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Closes it without calling back.
    func close() {
        window.delegate = nil
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        closed()
    }
}
