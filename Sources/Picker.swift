import AppKit
import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

private struct PhotoSheet: NSViewControllerRepresentable {
    var picked: ([String]) -> Void
    final class Delegate: NSObject, PHPickerViewControllerDelegate {
        let picked: ([String]) -> Void
        init(_ picked: @escaping ([String]) -> Void) { self.picked = picked }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picked(results.compactMap(\.assetIdentifier))
        }
    }
    func makeCoordinator() -> Delegate { Delegate(picked) }
    func makeNSViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 0
        configuration.selection = .ordered
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }
    func updateNSViewController(_ controller: PHPickerViewController, context: Context) {}
}

private final class BrowserData: ObservableObject {
    @Published var albums: [Choice] = []
    @Published var pictures: [Picture] = []
    @Published var issue: String?
    @Published var busy = false
    @Published var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    var authorized: Bool { access == .authorized || access == .limited }
    private var request = UUID()
    private let work = DispatchQueue(label: "Gallery.sources", qos: .userInitiated)
    func reload(_ selection: Sources) {
        request = UUID()
        let ticket = request
        busy = true
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let allowed = authorized
        // Wait until a burst of album toggles settles before enumerating the sources.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self, self.request == ticket else { return }
            self.work.async {
                let albums = allowed ? Library.albums() : []
                let scan = Library.scan(selection)
                DispatchQueue.main.async {
                    guard self.request == ticket else { return }
                    self.albums = albums
                    self.pictures = scan.pictures
                    self.issue = scan.issue
                    self.busy = false
                }
            }
        }
    }
}

private struct BrowserTile: View {
    let item: Picture
    let included: Bool
    let toggle: () -> Void
    @State private var image: NSImage?
    @State private var missing = false
    @State private var hovered = false
    @State private var ticket = UUID()
    @State private var pending: Operation?
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private func load() {
        guard image == nil else { return }
        missing = false
        ticket = UUID()
        let key = ticket
        let op = BlockOperation {
            let bitmap = autoreleasepool { item.thumbnail(360) }
            DispatchQueue.main.async {
                guard key == ticket else { return }
                image = bitmap
                missing = bitmap == nil
                pending = nil
            }
        }
        pending = op
        Self.queue.addOperation(op)
    }
    var body: some View {
        Button(action: toggle) {
            Color(nsColor: .controlBackgroundColor).aspectRatio(1.22, contentMode: .fit)
                .overlay {
                    if let image {
                        GeometryReader { geometry in
                            Image(nsImage: image).resizable().scaledToFill()
                                .frame(width:geometry.size.width,height:geometry.size.height)
                                .clipped()
                                .opacity(included || hovered ? 1.0 : 0.45)
                        }
                    } else if missing {
                        VStack(spacing: 5) {
                            Image(systemName: "photo")
                            Text(item.name).font(.caption).lineLimit(1)
                        }.foregroundColor(.secondary).padding(6)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .clipped()
                .overlay(alignment: .topTrailing) {
                    Image(systemName: included ? "checkmark.circle.fill" : "circle")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .font(.system(size: 21, weight: .medium))
                        .background(Circle().fill(.black.opacity(0.35)))
                        .shadow(color: .black.opacity(0.25), radius: 2)
                        .padding(7)
                }
                .overlay(alignment: .bottomLeading) {
                    if hovered {
                        Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
                            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundColor(.white).background(.black.opacity(0.65))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(hovered ? Color.accentColor : Color.primary.opacity(0.1),
                                  lineWidth: hovered ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("\(item.name)  •  \(item.origin)")
        .accessibilityLabel("\(item.name), \(item.origin)")
        .accessibilityValue(included ? "Included" : "Excluded")
        .onAppear(perform: load)
        .onDisappear {
            pending?.cancel()
            pending = nil
            ticket = UUID()
            image = nil
        }
    }
}

private enum PhotoFilter: String, CaseIterable { case all = "All", included = "Included", excluded = "Excluded" }

struct PhotoEditor: View {
    @Binding var sources: Sources
    @StateObject private var data = BrowserData()
    @State private var showPicker = false
    @State private var query = ""
    @State private var filter = PhotoFilter.all
    @State private var albumQuery = ""
    @State private var tileWidth = 134.0
    init(sources: Binding<Sources>) { _sources = sources }

    private var inputs: Sources {
        var copy = sources
        copy.excluded.removeAll()
        return copy
    }
    private var standalone: Int { sources.files.count + sources.assets.count }
    private var visible: [Picture] {
        data.pictures.filter { p in
            let excluded = sources.excluded.contains(p.id)
            guard filter == .all || (filter == .excluded) == excluded else { return false }
            return query.isEmpty || p.name.localizedCaseInsensitiveContains(query)
                || p.origin.localizedCaseInsensitiveContains(query)
        }
    }
    private var count: Int { data.pictures.reduce(0) { $0 + (sources.excluded.contains($1.id) ? 0 : 1) } }
    private func add(_ paths: [String], to field: WritableKeyPath<Sources, [String]>) {
        guard !paths.isEmpty else { return }
        var updated = sources
        var known = Set(updated[keyPath: field])
        for path in paths {
            if known.insert(path).inserted { updated[keyPath: field].append(path) }
            updated.excluded.remove(path)
        }
        sources = updated
        query = ""
        filter = .all
    }
    private func browse(folders: Bool) {
        let panel = NSOpenPanel()
        panel.title = folders ? "Choose photo folders" : "Choose pictures"
        panel.prompt = "Add"
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.allowsMultipleSelection = true
        if !folders { panel.allowedContentTypes = [.image] }
        guard panel.runModal() == .OK else { return }
        let paths = panel.urls.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        add(paths, to: folders ? \.folders : \.files)
    }
    private func connect() {
        if data.access == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                DispatchQueue.main.async { data.reload(inputs) }
            }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
            NSWorkspace.shared.open(url)
        }
    }
    private func heading(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var singles: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                heading("Individual photos", "photo.on.rectangle")
                if standalone > 0 {
                    Button("Clear \(standalone)") {
                        sources.files.removeAll()
                        sources.assets.removeAll()
                    }.buttonStyle(.link).help("Remove individual picks from Gallery only")
                }
            }
            HStack(spacing: 8) {
                Button { showPicker = true } label: {
                    Label("Photos…", systemImage: "photo").frame(maxWidth: .infinity)
                }.disabled(!data.authorized)
                Button { browse(folders: false) } label: {
                    Label("Finder…", systemImage: "folder").frame(maxWidth: .infinity)
                }
            }
        }
    }
    private var folders: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                heading("Folders", "folder")
                Button("Add…") { browse(folders: true) }.help("Add one or more folders")
            }
            ForEach(sources.folders, id: \.self) { path in
                HStack {
                    let url = URL(fileURLWithPath: path)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(url.deletingLastPathComponent().path).foregroundColor(.secondary)
                            .lineLimit(1).truncationMode(.middle).font(.caption)
                    }.help(path)
                    Spacer()
                    Button {
                        sources.folders.removeAll { $0 == path }
                    } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                        .buttonStyle(.plain).help("Remove this folder from Gallery")
                }
            }
            Toggle("Include subfolders", isOn: $sources.recursive).disabled(sources.folders.isEmpty)
        }
    }
    private var albums: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("Photos albums", "rectangle.stack")
            if !data.authorized {
                Text("Allow Photos access to combine albums and individual photos. You can also choose files in Finder.")
                    .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(data.access == .notDetermined ? "Connect Photos…" : "Open Photos Privacy…", action: connect)
                if !sources.albums.isEmpty || !sources.assets.isEmpty {
                    Button("Use Finder sources only") {
                        sources.albums.removeAll()
                        sources.assets.removeAll()
                    }.buttonStyle(.link)
                }
            } else {
                if data.albums.count > 8 || !albumQuery.isEmpty {
                    TextField("Find an album", text: $albumQuery).textFieldStyle(.roundedBorder)
                }
                if !data.busy && data.albums.isEmpty { Text("No albums found.").foregroundColor(.secondary) }
                ForEach(data.albums.filter { albumQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(albumQuery) }) { album in
                    Toggle(isOn: Binding(get: { sources.albums.contains(album.id) }, set: { chosen in
                        if chosen { add([album.id], to: \.albums) }
                        else { sources.albums.removeAll { $0 == album.id } }
                    })) {
                        HStack {
                            Text(album.name).lineLimit(1).truncationMode(.middle).help(album.name)
                            Spacer()
                            Text("\(album.count)").foregroundColor(.secondary).monospacedDigit()
                        }
                    }
                }
                if !data.busy {
                    let unknown = sources.albums.filter { id in !data.albums.contains { $0.id == id } }
                    if !unknown.isEmpty {
                        Text(unknown.count == 1 ? "1 unavailable album" : "\(unknown.count) unavailable albums")
                            .foregroundColor(.secondary)
                        Button("Remove unavailable albums") {
                            sources.albums.removeAll { unknown.contains($0) }
                        }.buttonStyle(.link)
                    }
                }
            }
        }
    }
    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                singles
                Divider()
                folders
                Divider()
                albums
            }.padding(16)
        }
        .frame(width: 268)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }
    private func searchBox() -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField("Search photos or sources", text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                }.buttonStyle(.plain).help("Clear search")
            }
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)))
        .frame(maxWidth: 230)
    }
    private func tile(_ p: Picture) -> some View {
        let selected = !sources.excluded.contains(p.id)
        return BrowserTile(item: p, included: selected) {
            if selected { sources.excluded.insert(p.id) } else { sources.excluded.remove(p.id) }
        }.contextMenu {
            Button(selected ? "Exclude from slideshow" : "Include in slideshow") {
                if selected { sources.excluded.insert(p.id) } else { sources.excluded.remove(p.id) }
            }
            if sources.files.contains(p.id) || sources.assets.contains(p.id) {
                Button("Remove from individual picks") {
                    sources.files.removeAll { $0 == p.id }
                    sources.assets.removeAll { $0 == p.id }
                }
            }
        }
    }
    private func grid(_ results: [Picture]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 10)], spacing: 10) {
                ForEach(results) { p in tile(p) }
            }.padding(.horizontal, 18).padding(.vertical, 6)
        }
    }
    private func blank() -> some View {
        VStack(spacing: 10) {
            if data.busy {
                ProgressView().controlSize(.small)
                Text("Loading photos…").foregroundColor(.secondary)
            } else if data.pictures.isEmpty {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 34)).foregroundColor(.secondary)
                Text("No photos to show").font(.headline)
                Text("Choose an album, add a folder, or pick photos individually.\nIf a source is already selected, check that it’s available.")
                    .foregroundColor(.secondary).multilineTextAlignment(.center)
            } else {
                Text("No matching photos").font(.headline)
                Button("Show all photos") { query = ""; filter = .all }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var browser: some View {
        let results = visible
        return VStack(spacing: 0) {
            HStack {
                Text("\(count) of \(data.pictures.count) selected").font(.title3.weight(.semibold)).monospacedDigit()
                Spacer()
                searchBox()
                Button { data.reload(inputs) } label: {
                    Image(systemName: "arrow.clockwise")
                }.help("Refresh photos and albums").disabled(data.busy)
            }.padding(.horizontal, 18).padding(.top, 16)
            HStack {
                Picker("Show", selection: $filter) {
                    ForEach(PhotoFilter.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 232)
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.3x3.fill")
                    Slider(value: $tileWidth, in: 82...235)
                        .frame(width: 82).accessibilityLabel("Thumbnail size")
                    Image(systemName: "square.grid.2x2.fill")
                }.font(.caption).foregroundColor(.secondary).help("Thumbnail size")
                Spacer()
                Group {
                    Button("Select all") { sources.excluded.subtract(results.map(\.id)) }
                    Button("Deselect all") { sources.excluded.formUnion(results.map(\.id)) }
                }.disabled(results.isEmpty || data.busy).help("Applies to the \(results.count) matching photos")
            }.padding(.horizontal, 18).padding(.vertical, 12)
            if !data.busy, let issue = data.issue {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    Text(issue).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 18).padding(.bottom, 6)
            }
            if results.isEmpty || data.busy { blank() } else { grid(results) }
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text("Click photos to include or exclude them. Your originals stay untouched.")
                Spacer()
                if query != "" || filter != .all { Text("\(results.count) shown") }
            }.font(.callout).foregroundColor(.secondary).padding(.horizontal, 18).padding(.vertical, 10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    var body: some View {
        HStack(spacing: 0) { sidebar; Divider(); browser }
            .onAppear { data.reload(inputs) }
            .onChange(of: inputs) { data.reload($0) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if data.access != PHPhotoLibrary.authorizationStatus(for: .readWrite) { data.reload(inputs) }
            }
            .sheet(isPresented: $showPicker) {
                PhotoSheet { ids in
                    showPicker = false
                    add(ids, to: \.assets)
                }.frame(width: 760, height: 500)
            }
    }
}
