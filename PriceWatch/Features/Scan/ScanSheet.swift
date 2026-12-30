//
//  ScanSheet.swift
//  PriceWatch
//
//  Reads a product barcode with the camera and puts the product on a list.
//

import AVFoundation
import SwiftUI

struct ScanSheet: View {
    var listId: UUID?
    var onSearch: ((String) -> Void)?

    @ObservedObject var repo = ShoppingListRepository.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private enum Access { case unknown, allowed, denied, noCamera }

    @State private var access = Access.unknown
    @State private var code: String?
    @State private var name = ""
    @State private var isKnown = false
    @State private var isLooking = false
    @State private var problem: String?
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    camera
                    if code != nil { result } else { manual }
                }
                .padding(16)
            }
            .background(Color.pwCanvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Barcode scannen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { UndoBar().padding(.bottom, 8) }
            .task { await askForCamera() }
        }
    }

    private var camera: some View {
        ZStack {
            Color.black
            switch access {
            case .allowed:
                CameraReader(isPaused: code != nil, onCode: found)
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.9), lineWidth: 3).frame(width: 260, height: 130)
                    .accessibilityHidden(true)
            case .denied:
                VStack(spacing: 12) {
                    Text("PriceWatch darf die Kamera nicht benutzen.").font(.pw(16))
                    Button("Einstellungen öffnen") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.font(.pw(16, .semibold))
                }
            case .noCamera:
                Text("Hier gibt es keine Kamera. Tippe die Nummer unten ein.").font(.pw(16))
            case .unknown:
                ProgressView().tint(.white)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var manual: some View {
        HStack(spacing: 10) {
            TextField("Nummer unter dem Strichcode", text: $typed).keyboardType(.numberPad).font(.pw(17)).monospacedDigit()
            Button("Suchen") { found(typed) }.font(.pw(16, .semibold)).disabled(!BarcodeLookup.isValid(typed)).frame(minHeight: 44)
        }
        .card(padding: 14)
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isLooking {
                HStack(spacing: 10) { ProgressView(); Text("Suche das Produkt …").font(.pw(16)) }
            } else {
                Text(problem ?? (isKnown ? "Gefunden" : "Dieses Produkt ist noch unbekannt. Gib ihm einen Namen, dann erkennt die App es beim nächsten Mal."))
                    .font(.pw(15)).foregroundStyle(Color.pwMuted)
                TextField("Name des Produkts", text: $name).font(.pw(20, .semibold)).padding(14).background(Color.pwFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Button("Auf die Liste") { Task { await add() } }.buttonStyle(.main).disabled(isNameEmpty)
                if onSearch != nil {
                    Button("Preise suchen") {
                        learn()
                        dismiss()
                        onSearch?(name)
                    }
                    .buttonStyle(.soft).disabled(isNameEmpty)
                }
                Button("Nächstes scannen", action: reset).buttonStyle(.soft)
            }
        }
        .card()
    }

    private var isNameEmpty: Bool { name.trimmingCharacters(in: .whitespaces).isEmpty }

    private func askForCamera() async {
        guard AVCaptureDevice.default(for: .video) != nil else { access = .noCamera; return }
        access = await AVCaptureDevice.requestAccess(for: .video) ? .allowed : .denied
    }

    private func found(_ scanned: String) {
        guard code == nil, BarcodeLookup.isValid(scanned) else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        code = scanned
        isLooking = true
        Task {
            defer { isLooking = false }
            do {
                if let product = try await BarcodeLookup.product(for: scanned) {
                    name = product.name
                    isKnown = true
                }
            } catch { problem = "Die Produktsuche ist gerade nicht erreichbar. Du kannst den Namen selbst eintragen." }
        }
    }

    private func learn() {
        if let code { KitchenStore.shared.learn(barcode: code, name: name.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func add() async {
        learn()
        var target = listId
        if target == nil { target = await repo.ensurePrimaryList()?.id }
        guard let target else { return }
        if await repo.add(ItemDraft(name: name.trimmingCharacters(in: .whitespacesAndNewlines)), to: target) { reset() }
    }

    private func reset() {
        code = nil
        name = ""
        typed = ""
        problem = nil
        isKnown = false
    }
}

private struct CameraReader: UIViewRepresentable {
    let isPaused: Bool
    let onCode: (String) -> Void

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "pricewatch.scan")
        var onCode: (String) -> Void = { _ in }

        func configure() {
            queue.async { [self] in
                guard session.inputs.isEmpty, let camera = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
                let output = AVCaptureMetadataOutput()
                session.beginConfiguration()
                session.addInput(input)
                if session.canAddOutput(output) {
                    session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: .main)
                    output.metadataObjectTypes = [.ean13, .ean8].filter(output.availableMetadataObjectTypes.contains)
                }
                session.commitConfiguration()
            }
        }

        func run(_ on: Bool) {
            queue.async { [session] in
                if on, !session.isRunning { session.startRunning() } else if !on, session.isRunning { session.stopRunning() }
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            if let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue { onCode(code) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = context.coordinator.session
        context.coordinator.configure()
        return view
    }

    func updateUIView(_ view: Preview, context: Context) {
        context.coordinator.onCode = onCode
        context.coordinator.run(!isPaused)
    }

    static func dismantleUIView(_ view: Preview, coordinator: Coordinator) { coordinator.run(false) }
}
