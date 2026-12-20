import NucleusUI
import PhotosUI
import SwiftUI
import Vision
import VisionKit

/// Point the camera at a card: Dex reads only what's inside the frame, waits until the same card wins several
/// readings in a row, then holds that answer. The shutter reads one still for a fixed answer. Works offline.
struct ScannerView: View {
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @State private var controller = ScannerController()
    @State private var roi: CGRect = .zero
    @State private var stabilizer = ScanStabilizer()
    /// What the panel shows: the locked card first, then other candidates from the same reading.
    @State private var matches: [CardMatcher.Match] = []
    /// A captured still or a picked candidate: live readings don't replace it until "Scan next".
    @State private var frozen = false
    @State private var added: [CardSummary] = []
    @State private var justAdded: String?
    @State private var photo: PhotosPickerItem?
    @State private var reading = false
    @State private var autoAdd = false

    private var liveAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if catalog.isEmpty {
                VStack { Spacer(); CatalogEmptyView().padding(16); Spacer() }
            } else if liveAvailable {
                LiveTextScanner(roi: roi, languages: TextReader.languages(for: catalog.languages), controller: controller) { handleLive($0) }
                    .ignoresSafeArea()
                dimmedOutside.ignoresSafeArea()
                frameGuide
            } else {
                unavailable
            }
            VStack(spacing: 0) {
                topBar
                Spacer()
                if let best = matches.first { matchPanel(best) } else if liveAvailable, !catalog.isEmpty { shutterBar }
                if !added.isEmpty { tray }
            }
        }
        .onDisappear { controller.stop() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await readPhoto(item) }
        }
    }

    // MARK: Parts

    private var topBar: some View {
        HStack(spacing: 10) {
            GlassCircleButton("xmark") { close() }.accessibilityLabel("Close")
            Spacer()
            if liveAvailable {
                Button {
                    autoAdd.toggle()
                    Haptics.selection()
                } label: {
                    Label(autoAdd ? "Auto-add on" : "Auto-add off", systemImage: autoAdd ? "bolt.fill" : "bolt.slash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(autoAdd ? .yellow : .white)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .nucleusGlass(in: Capsule())
                }
            }
            PhotosPicker(selection: $photo, matching: .images) {
                Image(systemName: reading ? "hourglass" : "photo.on.rectangle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .nucleusGlass(in: Circle())
            }
            .accessibilityLabel("Scan a photo")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private static let guideSize = CGSize(width: 260, height: 363)

    /// The card-shaped window; reports its frame so recognition and the still crop use the same area.
    private var frameGuide: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(stabilizer.locked != nil ? Nucleus.success : .white.opacity(0.85), lineWidth: 3)
                .frame(width: Self.guideSize.width, height: Self.guideSize.height)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { roi = g.frame(in: .global) }
                        .onChange(of: g.frame(in: .global)) { _, f in roi = f }
                })
                .animation(NucleusMotion.quick, value: stabilizer.locked)
            Text(stabilizer.locked != nil || frozen ? " " : "Fill the frame with one card and hold still.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .allowsHitTesting(false)
        .offset(y: -50)
    }

    /// Darkens everything outside the frame, so it's clear only the inside counts.
    private var dimmedOutside: some View {
        Canvas { ctx, size in
            var path = Path(CGRect(origin: .zero, size: size))
            path.addRoundedRect(in: roi, cornerSize: CGSize(width: 16, height: 16))
            ctx.fill(path, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
        }
        .allowsHitTesting(false)
    }

    private var shutterBar: some View {
        Button {
            Task { await captureStill() }
        } label: {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4).frame(width: 74, height: 74)
                Circle().fill(.white).frame(width: 60, height: 60)
                if reading { SwiftUI.ProgressView().tint(.black) }
            }
        }
        .disabled(reading)
        .accessibilityLabel("Read the card in the frame")
        .padding(.bottom, 24)
    }

    private var unavailable: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.metering.unknown").font(.system(size: 44)).foregroundStyle(.white.opacity(0.8))
            Text("Live scanning isn't available here").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            Text("Allow camera access in Settings, or pick a photo of a card instead.")
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            PhotosPicker(selection: $photo, matching: .images) {
                Label("Choose a photo", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(NucleusPrimaryButtonStyle())
            .frame(maxWidth: 260)
        }
        .padding(30)
    }

    private func matchPanel(_ best: CardMatcher.Match) -> some View {
        let isAdded = justAdded == best.card.cardId
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                CachedImage(url: best.card.image.flatMap(URL.init(string:))) { CardPlaceholder() }
                    .frame(width: 70, height: 98)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: best.card.name).font(.system(size: 18, weight: .bold)).foregroundStyle(Nucleus.primaryText).lineLimit(2)
                    Text(verbatim: subtitle(best.card)).font(.system(size: 13)).foregroundStyle(Nucleus.secondaryText).lineLimit(1)
                    if let item = store.item(best.card.cardId) {
                        Text("You have \(item.quantity)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Nucleus.accent)
                    }
                }
                Spacer(minLength: 0)
                Button { add(best.card) } label: {
                    Image(systemName: isAdded ? "checkmark" : "plus").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(isAdded ? AnyShapeStyle(Nucleus.success) : AnyShapeStyle(Nucleus.primaryGradient)))
                }
                .accessibilityLabel(isAdded ? "Add another \(best.card.name)" : "Add \(best.card.name)")
            }
            if matches.count > 1 {
                Text("Not this one? Pick the right card:").font(.system(size: 12)).foregroundStyle(Nucleus.secondaryText)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(matches.dropFirst()) { m in
                            Button { pick(m) } label: {
                                HStack(spacing: 6) {
                                    CachedImage(url: m.card.image.flatMap(URL.init(string:))) { CardPlaceholder() }.frame(width: 24, height: 34)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(verbatim: m.card.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                        Text(verbatim: subtitle(m.card)).font(.system(size: 10)).foregroundStyle(Nucleus.secondaryText).lineLimit(1)
                                    }
                                }
                                .foregroundStyle(Nucleus.primaryText)
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Nucleus.well))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Button { scanNext() } label: {
                Label("Scan next card", systemImage: "viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(NucleusSecondaryButtonStyle())
        }
        .padding(14)
        .nucleusGlass(cornerRadius: 24)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var tray: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: -14) {
                    ForEach(Array(added.suffix(12).enumerated()), id: \.offset) { _, s in
                        CachedImage(url: s.image.flatMap(URL.init(string:))) { CardPlaceholder() }
                            .frame(width: 34, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .shadow(radius: 2)
                    }
                }
                .padding(.leading, 4)
            }
            Text("\(added.count) added").font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.primaryText)
            Button("Undo") { undo() }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Nucleus.accent)
        }
        .padding(12)
        .nucleusGlass(in: Capsule())
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    // MARK: Reading

    /// One live frame's text from inside the frame. Only a settled card reaches the panel.
    private func handleLive(_ lines: [String]) {
        guard !frozen, !reading else { return }
        let found = CardMatcher(catalog: catalog).match(lines, thorough: false)
        // A name alone (no number) is too vague to lock on live; the still or a tap can still pick it.
        let best = found.first.flatMap { $0.score >= 0.5 ? $0 : nil }
        guard stabilizer.feed(best?.card.cardId) else { return }
        if let locked = stabilizer.locked, let lead = found.first(where: { $0.card.cardId == locked }) {
            Haptics.selection()
            withAnimation(NucleusMotion.quick) { matches = [lead] + found.filter { $0.card.cardId != locked }.prefix(5) }
            if autoAdd, lead.score >= CardMatcher.confident, justAdded != locked { add(lead.card) }
        } else if stabilizer.locked == nil, justAdded == nil {
            withAnimation(NucleusMotion.quick) { matches = [] }
        }
    }

    private func captureStill() async {
        guard let image = await controller.capture(cropTo: roi) else {
            navigator.show(String(localized: "Couldn't take a picture."), icon: "exclamationmark.triangle.fill")
            return
        }
        await read(image)
    }

    private func readPhoto(_ item: PhotosPickerItem) async {
        defer { photo = nil }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data)?.cgImage else { return }
        await read(image)
    }

    private func read(_ image: CGImage) async {
        reading = true
        defer { reading = false }
        let found = CardMatcher(catalog: catalog).match(await TextReader.lines(in: image))
        guard let best = found.first else {
            navigator.show(String(localized: "Couldn't read a card. Fill the frame with it and try again."), icon: "exclamationmark.triangle.fill")
            return
        }
        Haptics.selection()
        frozen = true
        stabilizer.force(best.card.cardId)
        withAnimation(NucleusMotion.quick) { matches = Array(found.prefix(6)) }
    }

    // MARK: Actions

    /// The camera stops before the page slides away: VisionKit crashes reading a frame whose scan area has left the view.
    private func close() {
        controller.stop()
        dismiss()
    }

    private func subtitle(_ s: CardSummary) -> String {
        guard let set = catalog.set(s.setId) else { return s.number }
        let total = set.printedTotal > 0 ? "/\(set.printedTotal)" : ""
        return "\(set.name) · \(set.code) \(s.number)\(total)"
    }

    private func pick(_ m: CardMatcher.Match) {
        Haptics.selection()
        frozen = true
        stabilizer.force(m.card.cardId)
        withAnimation(NucleusMotion.quick) { matches = [m] + matches.filter { $0.id != m.id } }
    }

    private func add(_ s: CardSummary) {
        Task {
            guard let card = await catalog.card(s.cardId) else { return }
            store.add(card)
            Haptics.success()
            withAnimation(NucleusMotion.quick) {
                added.append(s)
                justAdded = s.cardId
            }
        }
    }

    /// Clears the answer and listens again; the card just added won't lock again until it leaves the frame.
    private func scanNext() {
        frozen = false
        withAnimation(NucleusMotion.quick) { matches = [] }
        if justAdded == nil { stabilizer.force(nil) }
        justAdded = nil
    }

    private func undo() {
        guard let last = added.popLast(), let item = store.item(last.cardId) else { return }
        if item.quantity > 1 { store.updateItem(last.cardId) { $0.quantity -= 1 } } else { store.remove(last.cardId) }
        if justAdded == last.cardId { justAdded = nil }
        Haptics.warning()
    }
}

/// Holds the live scanner so the shutter can take a still from it.
@MainActor
final class ScannerController {
    weak var scanner: DataScannerViewController?
    private(set) var stopped = false

    func stop() {
        stopped = true
        scanner?.stopScanning()
    }

    /// A full-resolution still, cropped to `rect` (in the scanner view's coordinates).
    func capture(cropTo rect: CGRect) async -> CGImage? {
        guard let scanner, !stopped, let photo = try? await scanner.capturePhoto() else { return nil }
        return Self.crop(photo, to: rect, in: scanner.view.bounds.size)
    }

    /// The preview fills the view (aspect fill), so map the on-screen rect back into the photo.
    static func crop(_ photo: UIImage, to rect: CGRect, in viewSize: CGSize) -> CGImage? {
        let upright = UIGraphicsImageRenderer(size: photo.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { _ in photo.draw(at: .zero) }
        guard let cg = upright.cgImage, viewSize.width > 0, rect.width > 0 else { return upright.cgImage }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let scale = max(viewSize.width / w, viewSize.height / h)
        let offset = CGPoint(x: (viewSize.width - w * scale) / 2, y: (viewSize.height - h * scale) / 2)
        // A little margin: people rarely line the card up exactly.
        let padded = rect.insetBy(dx: -rect.width * 0.08, dy: -rect.height * 0.06)
        let inPhoto = CGRect(x: (padded.minX - offset.x) / scale, y: (padded.minY - offset.y) / scale,
                             width: padded.width / scale, height: padded.height / scale)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
        return inPhoto.isEmpty ? cg : cg.cropping(to: inPhoto.integral)
    }
}

/// VisionKit's live text scanner, limited to `roi` (screen coordinates) and reporting the lines inside it.
private struct LiveTextScanner: UIViewControllerRepresentable {
    let roi: CGRect
    let languages: [String]
    let controller: ScannerController
    let onLines: ([String]) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        // Balanced reads printed card text fine and keeps the preview smooth; accurate lags.
        let vc = DataScannerViewController(recognizedDataTypes: [.text(languages: languages)], qualityLevel: .balanced,
                                           recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: false)
        vc.delegate = context.coordinator
        controller.scanner = vc
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        context.coordinator.apply(roi, to: vc, controller: controller)
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) { vc.stopScanning() }

    func makeCoordinator() -> Coordinator { Coordinator(onLines: onLines) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onLines: ([String]) -> Void
        var roi: CGRect = .zero
        private var lastReport = Date.distantPast

        init(onLines: @escaping ([String]) -> Void) { self.onLines = onLines }

        /// Starts once the view is on screen, which can be a moment after SwiftUI first updates it.
        @MainActor
        func apply(_ screenRect: CGRect, to vc: DataScannerViewController, controller: ScannerController, attempt: Int = 0) {
            guard !controller.stopped else { return }
            guard vc.view.window != nil else {
                if attempt < 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak vc] in
                        guard let self, let vc else { return }
                        self.apply(screenRect, to: vc, controller: controller, attempt: attempt + 1)
                    }
                }
                return
            }
            // VisionKit wants the area in its own view's coordinates, inside its bounds.
            let area = vc.view.convert(screenRect, from: nil).intersection(vc.view.bounds)
            guard area.width > 50, area.height > 50 else { return }
            roi = area
            if vc.regionOfInterest != area { vc.regionOfInterest = area }
            if !vc.isScanning { try? vc.startScanning() }
        }

        func dataScanner(_ s: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
        func dataScanner(_ s: DataScannerViewController, didUpdate updated: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
        func dataScanner(_ s: DataScannerViewController, didRemove removed: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }

        /// Every update counts as a frame, even unchanged, so the stabilizer sees agreement accumulate.
        private func report(_ items: [RecognizedItem]) {
            // VisionKit updates many times a second; a few readings a second settle just as well.
            guard Date().timeIntervalSince(lastReport) > 0.2 else { return }
            lastReport = Date()
            let area = roi.isEmpty ? nil : roi.insetBy(dx: -12, dy: -12)
            let lines = items.compactMap { item -> String? in
                guard case .text(let t) = item else { return nil }
                if let area {
                    let b = t.bounds
                    let center = CGPoint(x: (b.topLeft.x + b.bottomRight.x) / 2, y: (b.topLeft.y + b.bottomRight.y) / 2)
                    guard area.contains(center) else { return nil }
                }
                return t.transcript
            }
            onLines(lines)
        }
    }
}

/// Text in a still picture, with Vision.
enum TextReader {
    static let languages = ["en-US", "ja-JP", "ko-KR", "zh-Hans", "zh-Hant"]

    /// English plus the catalog's other languages: each extra one slows live reading down.
    static func languages(for catalog: [String]) -> [String] {
        let map = ["ja": "ja-JP", "ko": "ko-KR", "zh-cn": "zh-Hans", "zh-tw": "zh-Hant", "th": "th-TH"]
        return ["en-US"] + catalog.compactMap { map[$0] }
    }

    static func lines(in image: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = languages
            request.usesLanguageCorrection = false
            DispatchQueue.global(qos: .userInitiated).async {
                do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { continuation.resume(returning: []) }
            }
        }
    }
}
