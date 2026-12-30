//
//  Components.swift
//  PriceWatch
//
//  Building blocks of the GSA look: colour tiles, pills, cards, prices, undo bar.
//

import SwiftUI

// MARK: - Pictures

@MainActor
final class PictureStore {
    static let shared = PictureStore()

    final class Entry {
        let image: UIImage
        let ambient: Ambient
        init(image: UIImage, ambient: Ambient) {
            self.image = image
            self.ambient = ambient
        }
    }

    private let cache = NSCache<NSURL, Entry>()
    private var running: [URL: Task<Entry?, Never>] = [:]

    private init() { cache.countLimit = 250 }

    func known(_ url: URL?) -> Entry? { url.flatMap { cache.object(forKey: $0 as NSURL) } }

    func load(_ url: URL) async -> Entry? {
        if let entry = known(url) { return entry }
        if let task = running[url] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { () -> Entry? in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data)?.preparingThumbnail(of: Self.fit(UIImage(data: data)!.size, 900)),
                  let pixels = image.cgImage else { return nil }
            return Entry(image: image, ambient: Ambient.dominant(in: pixels))
        }
        running[url] = task
        let entry = await task.value
        running[url] = nil
        if let entry { cache.setObject(entry, forKey: url as NSURL) }
        return entry
    }

    private nonisolated static func fit(_ size: CGSize, _ limit: CGFloat) -> CGSize {
        let scale = min(1, limit / max(size.width, size.height, 1))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

/// Shows a picture and reports its colours. `path` may be relative to the GSA server.
struct Picture<Placeholder: View>: View {
    let path: String?
    var fill = false
    var onAmbient: (Ambient) -> Void = { _ in }
    @ViewBuilder let placeholder: Placeholder

    @State private var entry: PictureStore.Entry?

    private var url: URL? { GSAClient.pictureURL(path, base: GSASettingsStore.shared.resolvedBaseURL) }

    var body: some View {
        Group {
            if let image = (entry ?? PictureStore.shared.known(url))?.image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                placeholder
            }
        }
        .accessibilityHidden(true)
        .task(id: url) {
            entry = nil
            guard let url, let found = await PictureStore.shared.load(url), !Task.isCancelled else { return }
            entry = found
            onAmbient(found.ambient)
        }
    }
}

struct Thumbnail: View {
    let path: String?
    let symbol: String
    var size: CGFloat = 44

    var body: some View {
        Picture(path: path) {
            Image(systemName: symbol).font(.system(size: size * 0.4)).foregroundStyle(Color.pwMuted)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Colour tile

/// Rounded surface in the colour of the picture on it; everything on it is white.
struct AmbientTile<Content: View>: View {
    let key: String
    var ambient: Ambient?
    var radius: CGFloat = 26
    var center = UnitPoint(x: 0.72, y: 0.3)
    @ViewBuilder let content: Content

    var body: some View {
        content
            .foregroundStyle(.white)
            .background { AmbientBackground(ambient: ambient ?? .seeded(key), center: center) }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .animation(.easeOut(duration: 0.35), value: ambient)
            .environment(\.colorScheme, .dark)
    }
}

/// Product tile as on the GSA start page: name, picture, price.
struct ProductTile: View {
    let key: String
    let name: String
    let detail: String
    let picture: String?
    let priceCents: Int?
    var note: String?
    var wide = false

    @State private var ambient: Ambient?

    var body: some View {
        AmbientTile(key: key, ambient: ambient, center: wide ? UnitPoint(x: 0.72, y: 0.3) : UnitPoint(x: 0.5, y: 0.4)) {
            Group {
                if wide {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            title
                            Spacer(minLength: 8)
                            price(42)
                        }
                        Spacer(minLength: 0)
                        image.frame(maxWidth: 140, maxHeight: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        title
                        image.frame(maxWidth: .infinity, maxHeight: .infinity)
                        price(28)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: wide ? 190 : 234)
        }
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.pw(16, .semibold)).tracking(-0.3).lineLimit(2).multilineTextAlignment(.leading)
            Text(detail).font(.pw(13)).opacity(0.8).lineLimit(1)
        }
    }

    private var image: some View {
        Picture(path: picture, onAmbient: { ambient = $0 }) {
            Image(systemName: "basket").font(.system(size: 34, weight: .light)).opacity(0.5)
        }
        .shadow(color: .black.opacity(0.34), radius: 11, y: 9)
    }

    @ViewBuilder
    private func price(_ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let priceCents { PriceText(cents: priceCents, size: size) }
            if let note { Text(note).font(.pw(13)).opacity(0.85).lineLimit(1) }
        }
    }
}

// MARK: - Text

struct PriceText: View {
    let cents: Int
    var size: CGFloat = 28

    var body: some View {
        Text(euroString(cents: cents))
            .font(.pw(size, .semibold, relativeTo: size > 30 ? .largeTitle : .title2))
            .monospacedDigit()
            .tracking(-size * 0.045)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
                Text(title)
                    .font(.pw(34, .bold, relativeTo: .largeTitle)).tracking(-1.3)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing
            }
            if let subtitle { Text(subtitle).font(.pw(16)).foregroundStyle(Color.pwMuted) }
        }
        .foregroundStyle(Color.pwInk)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.pw(22, .semibold, relativeTo: .title2)).tracking(-0.6)
            .foregroundStyle(Color.pwInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Buttons and pills

struct PillLabel: View {
    let text: String
    var symbol: String?
    var isOn = false
    var isMenu = false

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
            Text(text).font(.pw(15, .medium)).lineLimit(1)
            if isMenu { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).opacity(0.6) }
        }
        .foregroundStyle(isOn ? Color.pwCanvas : Color.pwInk)
        .padding(.horizontal, 15)
        .frame(minHeight: 40)
        .background(isOn ? Color.pwInk : Color.pwFill, in: Capsule())
        .contentShape(Capsule())
    }
}

struct RoundIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.pwInk)
            .frame(width: 44, height: 44)
            .background(Color.pwFill, in: Circle())
            .contentShape(Circle())
    }
}

/// Main action of a screen: a full capsule in the theme colour.
struct MainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.pw(17, .semibold))
            .foregroundStyle(Color.pwOnAccent)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(.tint, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

struct SoftButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.pw(16, .medium))
            .foregroundStyle(Color.pwInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.pwFill, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == MainButtonStyle {
    static var main: MainButtonStyle { MainButtonStyle() }
}

extension ButtonStyle where Self == SoftButtonStyle {
    static var soft: SoftButtonStyle { SoftButtonStyle() }
}

extension ButtonStyle where Self == TileButtonStyle {
    static var tile: TileButtonStyle { TileButtonStyle() }
}

extension View {
    /// White or dark grey card with GSA's large corners.
    func card(padding: CGFloat = 18) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// Common look of forms and sheets.
    func pwForm() -> some View {
        self.scrollContentBackground(.hidden).background(Color.pwCanvas).font(.pw(16))
    }
}

struct Hairline: View {
    var body: some View { Color.pwLine.frame(height: 1) }
}

struct EmptyHint: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(Color.pwMuted).padding(.bottom, 4)
            Text(title).font(.pw(20, .semibold)).tracking(-0.4).foregroundStyle(Color.pwInk)
            Text(text).font(.pw(15)).foregroundStyle(Color.pwMuted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 20)
    }
}

// MARK: - Undo

/// Bar with a countdown; the last change can be taken back until it runs out.
struct UndoBar: View {
    @ObservedObject var repo = ShoppingListRepository.shared

    var body: some View {
        ZStack {
            if let action = repo.undo {
                HStack(spacing: 12) {
                    TimelineView(.animation(minimumInterval: 0.1)) { context in
                        let left = max(0, action.until.timeIntervalSince(context.date))
                        ZStack {
                            Circle().stroke(Color.pwLine, lineWidth: 3)
                            Circle().trim(from: 0, to: left / Double(UndoAction.seconds))
                                .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(Int(left.rounded(.up)))").font(.pw(13, .semibold)).monospacedDigit()
                        }
                        .frame(width: 30, height: 30)
                    }
                    .accessibilityHidden(true)
                    Text(action.message).font(.pw(15, .medium)).lineLimit(2)
                    Spacer(minLength: 4)
                    if action.canRevert {
                        Button("Rückgängig") { Task { await repo.performUndo() } }
                            .font(.pw(15, .semibold))
                            .foregroundStyle(.tint)
                            .frame(minHeight: 44)
                    }
                }
                .foregroundStyle(Color.pwInk)
                .padding(.leading, 12)
                .padding(.trailing, 18)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.pwInk.opacity(0.1), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(action.id)
                .onAppear { AccessibilityNotification.Announcement(action.message).post() }
            }
        }
        .animation(.spring(duration: 0.35), value: repo.undo?.id)
    }
}

// MARK: - Place

struct LocationPill: View {
    @ObservedObject var settings = GSASettingsStore.shared
    @State private var isEditing = false

    var body: some View {
        Button { isEditing = true } label: {
            PillLabel(text: settings.normalizedZip.map { "\($0), \(Int(settings.radiusKm)) km" } ?? "Ort wählen", symbol: "mappin")
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isEditing) { LocationSheet() }
    }
}

struct LocationSheet: View {
    @ObservedObject var settings = GSASettingsStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var zip = ""
    @State private var radius: Double = 25
    @State private var info: GSAPostcodeInfo?
    @State private var chosen: Set<String> = []
    @State private var problem: String?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Postleitzahl", text: $zip).keyboardType(.numberPad)
                    Picker("Umkreis", selection: $radius) {
                        ForEach([5.0, 10, 15, 25, 50], id: \.self) { Text("\(Int($0)) km").tag($0) }
                    }
                } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.pwUp) }
                    else if let info { Text(info.place) }
                    else { Text("Preise und Angebote gelten für Märkte in diesem Umkreis.") }
                }
                if let info, !info.chains.isEmpty {
                    Section {
                        ForEach(info.chains) { chain in
                            Button {
                                if chosen.contains(chain.slug) { chosen.remove(chain.slug) } else { chosen.insert(chain.slug) }
                            } label: {
                                HStack {
                                    Image(systemName: chosen.contains(chain.slug) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(chosen.contains(chain.slug) ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.pwMuted))
                                    Text(chain.name).foregroundStyle(Color.pwInk)
                                    Spacer()
                                    if let km = chain.distanceKm {
                                        Text("\(km.formatted(.number.precision(.fractionLength(1)))) km").foregroundStyle(Color.pwMuted)
                                    }
                                }
                            }
                            .accessibilityAddTraits(chosen.contains(chain.slug) ? .isSelected : [])
                        }
                    } header: { Text("Meine Märkte") } footer: { Text("Ohne Auswahl zählen alle Märkte.") }
                }
            }
            .pwForm()
            .navigationTitle("Ort und Märkte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save).disabled(!zip.isEmpty && (info?.zip != zip || isLoading))
                }
            }
            .task(id: "\(zip)|\(radius)") { await lookUp() }
            .onAppear {
                zip = settings.zipCode
                radius = settings.radiusKm
                chosen = Set(settings.preferredChains)
            }
        }
    }

    private func lookUp() async {
        problem = nil
        guard zip.count == 5, zip.allSatisfy({ $0.isASCII && $0.isNumber }) else { info = nil; return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await Task.sleep(for: .milliseconds(250))
            info = try await GSAClient.shared.fetchPostcode(zip, radiusKm: radius)
        } catch is CancellationError {
        } catch {
            info = nil
            problem = error.localizedDescription
        }
    }

    private func save() {
        settings.zipCode = zip
        settings.placeName = zip.isEmpty ? "" : (info?.place ?? settings.placeName)
        settings.radiusKm = radius
        // A chain outside the new radius would silently hide every price.
        let near = Set(info?.chains.map(\.slug) ?? [])
        settings.preferredChains = zip.isEmpty ? [] : chosen.intersection(near).sorted()
        dismiss()
        Task { await ShoppingListRepository.shared.refreshAllDeals(notifyNewDeals: false) }
    }
}
