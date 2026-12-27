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

// Keep the full library in PhotoKit. Only visible cells request image data.
private final class PhotoSurface: NSView {
    private let picture = NSImageView()
    private let placeholder = NSTextField(labelWithString: "Loading…")
    private var request: PHImageRequestID?
    private var token = UUID()
    private var key = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        picture.imageScaling = .scaleProportionallyUpOrDown
        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        placeholder.font = .systemFont(ofSize: 12)
        addSubview(placeholder)
        addSubview(picture)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override func layout() {
        super.layout()
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        picture.frame = bounds
        placeholder.frame = NSRect(x: 0, y: bounds.midY - 9, width: bounds.width, height: 18)
    }
    func clear() {
        token = UUID()
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
        picture.image = nil
        key = ""
    }
    deinit { if let request { PHImageManager.default().cancelImageRequest(request) } }
    func show(_ asset: PHAsset, pixels: Int) {
        let next = "\(asset.localIdentifier)-\(pixels)"
        guard next != key else { return }
        let previous = key.hasPrefix(asset.localIdentifier + "-") ? picture.image : nil
        clear()
        picture.image = previous
        key = next
        placeholder.isHidden = previous != nil
        placeholder.stringValue = "Loading…"
        let ticket = token
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        let size = CGSize(width: pixels, height: pixels)
        request = PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { [weak self] image, info in
            DispatchQueue.main.async {
                guard let self, self.token == ticket else { return }
                if let image {
                    self.picture.image = image
                    self.placeholder.isHidden = true
                } else if self.picture.image == nil {
                    self.placeholder.stringValue = "Unavailable"
                }
            }
        }
    }
}

private final class LibraryCell: NSCollectionViewItem {
    static let reuse = NSUserInterfaceItemIdentifier("GalleryPhoto")
    let surface = PhotoSurface()
    private let toggle = NSButton()
    private let badge = NSImageView()
    private let zoom = NSButton()
    var choose: (() -> Void)?
    var enlarge: (() -> Void)?
    var identifierForPhoto = ""
    override func loadView() {
        view = surface
        toggle.isBordered = false
        toggle.title = ""
        toggle.target = self
        toggle.action = #selector(selectPhoto)
        toggle.setButtonType(.momentaryChange)
        zoom.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "Preview photo")
        zoom.title = ""
        zoom.isBordered = false
        zoom.setAccessibilityLabel("Preview photo")
        zoom.toolTip = "Preview photo"
        zoom.contentTintColor = .white
        zoom.target = self
        zoom.action = #selector(previewPhoto)
        for overlay in [badge, zoom] as [NSView] {
            overlay.wantsLayer = true
            overlay.layer?.cornerRadius = 14
            overlay.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
            overlay.translatesAutoresizingMaskIntoConstraints = false
        }
        surface.addSubview(badge)
        surface.addSubview(toggle)
        surface.addSubview(zoom)
        toggle.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toggle.leftAnchor.constraint(equalTo: surface.leftAnchor),
            toggle.rightAnchor.constraint(equalTo: surface.rightAnchor),
            toggle.topAnchor.constraint(equalTo: surface.topAnchor),
            toggle.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            badge.widthAnchor.constraint(equalToConstant: 28), badge.heightAnchor.constraint(equalToConstant: 28),
            badge.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -7),
            badge.topAnchor.constraint(equalTo: surface.topAnchor, constant: 7),
            zoom.widthAnchor.constraint(equalToConstant: 28), zoom.heightAnchor.constraint(equalToConstant: 28),
            zoom.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -7),
            zoom.trailingAnchor.constraint(equalTo: badge.trailingAnchor)
        ])
    }
    @objc private func selectPhoto() { choose?() }
    @objc private func previewPhoto() { enlarge?() }
    func mark(_ selected: Bool) {
        let label = selected ? "Deselect photo" : "Select photo"
        toggle.setAccessibilityLabel(label)
        toggle.toolTip = label
        badge.contentTintColor = .white
        badge.image = NSImage(systemSymbolName: selected ? "checkmark" : "circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
        badge.layer?.backgroundColor = (selected ? NSColor.controlAccentColor : NSColor.black.withAlphaComponent(0.58)).cgColor
        surface.layer?.borderColor = NSColor.controlAccentColor.cgColor
        surface.layer?.borderWidth = selected ? 3 : 0
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        surface.clear()
        choose = nil
        enlarge = nil
    }
}

private struct LibraryGrid: NSViewRepresentable {
    let items: PHFetchResult<PHAsset>
    let columns: Int
    let selected: Set<String>
    let toggle: (String) -> Void
    let preview: (Int) -> Void
    let anchor: Int
    final class Coordinator: NSObject, NSCollectionViewDataSource {
        var owner: LibraryGrid
        let layout = NSCollectionViewFlowLayout()
        let grid = NSCollectionView()
        var pixels = 640
        init(_ owner: LibraryGrid) { self.owner = owner }
        func collectionView(_ cv: NSCollectionView, numberOfItemsInSection section: Int) -> Int { owner.items.count }
        func collectionView(_ cv: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
            let cell = cv.makeItem(withIdentifier: LibraryCell.reuse, for: path) as! LibraryCell
            let asset = owner.items.object(at: path.item)
            let id = asset.localIdentifier
            cell.identifierForPhoto = id
            cell.surface.show(asset, pixels: pixels)
            cell.mark(owner.selected.contains(id))
            cell.choose = { [weak self] in self?.owner.toggle(id) }
            cell.enlarge = { [weak self] in self?.owner.preview(path.item) }
            return cell
        }
        func collectionView(_ cv: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt path: IndexPath) {
            (item as? LibraryCell)?.surface.clear()
        }
        func resize(_ scroll: NSScrollView, focus: Int) {
            // Account for a non-overlay vertical scrollbar before the first layout.
            let gutter = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            let width = max(200, min(scroll.contentSize.width, scroll.bounds.width - gutter))
            let n = CGFloat(owner.columns)
            let cell = floor((width - 25 - (n - 1) * 10) / n)
            let height = min(432, floor(cell * 0.9))
            layout.itemSize = NSSize(width: cell, height: height)
            pixels = Int(min(2048, max(320, ceil(cell * 2))))
            grid.reloadData()
            grid.layoutSubtreeIfNeeded()
            if focus > 0 && focus < owner.items.count {
                // SwiftUI attaches the scroll view after makeNSView returns.
                // Restore the previewed photo once the viewport has its final size.
                DispatchQueue.main.async { [weak self, weak scroll] in
                    guard let self, let scroll, focus < self.owner.items.count else { return }
                    scroll.layoutSubtreeIfNeeded()
                    self.grid.layoutSubtreeIfNeeded()
                    self.grid.scrollToItems(at: [IndexPath(item: focus, section: 0)], scrollPosition: .centeredVertically)
                }
            } else {
                grid.scroll(NSPoint.zero)
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 434))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        scroll.drawsBackground = false
        c.layout.sectionInset = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        c.layout.minimumLineSpacing = 10
        c.layout.minimumInteritemSpacing = 10
        c.grid.collectionViewLayout = c.layout
        c.grid.register(LibraryCell.self, forItemWithIdentifier: LibraryCell.reuse)
        c.grid.backgroundColors = [.clear]
        c.grid.dataSource = c
        c.grid.delegate = c
        c.grid.isSelectable = false
        c.grid.frame = scroll.contentView.bounds
        c.grid.autoresizingMask = [.width]
        scroll.documentView = c.grid
        c.resize(scroll, focus: anchor)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        let prior = c.owner
        c.owner = self
        if prior.items !== items {
            c.resize(scroll, focus: 0)
        } else if prior.columns != columns {
            let center = NSPoint(x: c.grid.visibleRect.midX, y: c.grid.visibleRect.midY)
            let visible = c.grid.indexPathsForVisibleItems()
            let focus = c.grid.indexPathForItem(at: center)?.item ?? visible.sorted().dropFirst(visible.count/2).first?.item ?? 0
            c.resize(scroll, focus: c.grid.visibleRect.minY <= 1 ? 0 : focus)
        } else if prior.selected != selected {
            for case let cell as LibraryCell in c.grid.visibleItems() {
                cell.mark(selected.contains(cell.identifierForPhoto))
            }
        }
    }
}
extension LibraryGrid.Coordinator: NSCollectionViewDelegate {}

private struct LargePhoto: NSViewRepresentable {
    let asset: PHAsset
    func makeNSView(context: Context) -> PhotoSurface { PhotoSurface() }
    func updateNSView(_ view: PhotoSurface, context: Context) { view.show(asset, pixels: 2048) }
}

struct IndividualPhotoPicker: View {
    let albums: [Choice]
    let picked: ([String]) -> Void
    let cancel: () -> Void
    @AppStorage("GalleryIndividualZoom") private var zoom = 5.0
    @State private var album = ""
    @State private var items: PHFetchResult<PHAsset>?
    @State private var selection: [String] = []
    @State private var previewIndex: Int?
    @State private var anchor = 0
    @State private var searchSheet = false

    private func load() {
        let id = album
        items = nil
        anchor = 0
        previewIndex = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let options = PHFetchOptions()
            options.includeHiddenAssets = false
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result: PHFetchResult<PHAsset>
            if id.isEmpty {
                result = PHAsset.fetchAssets(with: options)
            } else if let group = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
                result = PHAsset.fetchAssets(in: group, options: options)
            } else {
                result = PHAsset.fetchAssets(withLocalIdentifiers: [], options: nil)
            }
            DispatchQueue.main.async { if album == id { items = result } }
        }
    }
    private func toggle(_ id: String) {
        if let index = selection.firstIndex(of: id) { selection.remove(at: index) }
        else { selection.append(id) }
    }
    private func back() { anchor = previewIndex ?? 0; previewIndex = nil }
    private func step(_ delta: Int) {
        guard let index = previewIndex, let items, (0..<items.count).contains(index + delta) else { return }
        previewIndex = index + delta
    }
    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("Add photos").font(.title2.bold())
            Picker("Album", selection: $album) {
                Text("All photos").tag("")
                ForEach(albums) { choice in Text(choice.name).tag(choice.id) }
            }.labelsHidden().frame(width: 200)
            Spacer()
            HStack(spacing: 8) {
                Text("Size").foregroundColor(.primary)
                Image(systemName: "square.grid.3x3.fill")
                Slider(value: $zoom, in: 1...7, step: 1).frame(width: 154).accessibilityLabel("Photo size")
                Image(systemName: "photo")
            }.help("Drag right for larger photos").foregroundColor(.secondary)
            Button("Search Photos…") { searchSheet = true }.help("Open the system photo picker for search")
        }
    }
    private func detail(_ result: PHFetchResult<PHAsset>, _ index: Int) -> some View {
        let asset = result.object(at: index)
        let chosen = selection.contains(asset.localIdentifier)
        return VStack(spacing: 10) {
            HStack {
                Button { back() } label: { Label("Grid", systemImage: "chevron.left") }
                Spacer()
                Button { step(-1) } label: { Image(systemName: "chevron.left") }.disabled(index == 0).help("Previous photo")
                Text("\(index+1) of \(result.count)").monospacedDigit().frame(minWidth: 100)
                Button { step(1) } label: { Image(systemName: "chevron.right") }.disabled(index+1 == result.count).help("Next photo")
                Spacer()
                Button(chosen ? "Deselect photo" : "Select photo") { toggle(asset.localIdentifier) }
                    .keyboardShortcut(.space, modifiers: [])
            }
            LargePhoto(asset: asset)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen ? Color.accentColor : .clear,lineWidth: 3))
                .contentShape(Rectangle()).onTapGesture { toggle(asset.localIdentifier) }
        }.padding(.horizontal, 16)
        .onMoveCommand { direction in
            if direction == .left { step(-1) }
            if direction == .right { step(1) }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            if let items, let previewIndex {
                detail(items, previewIndex).padding(.vertical, 12)
            } else {
                toolbar.padding(.horizontal, 16).frame(height: 54)
                Divider()
                if let items {
                    if items.count > 0 {
                        LibraryGrid(items: items, columns: 8 - Int(zoom), selected: Set(selection),
                                    toggle: toggle, preview: { previewIndex = $0 }, anchor: anchor)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Text("No photos in this selection.").foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity,maxHeight: .infinity)
                }
            }
            Divider()
            HStack(spacing: 12) {
                Text("\(selection.count) selected").font(.headline).monospacedDigit()
                if previewIndex == nil {
                    Text("Click to select. Use the magnifier to see one photo.").foregroundColor(.secondary)
                }
                Spacer()
                Button("Cancel") { cancel() }
                Button(selection.count == 1 ? "Add 1 photo" : "Add \(selection.count) photos") { picked(selection) }
                    .keyboardShortcut(.defaultAction).disabled(selection.isEmpty)
            }.padding(16)
        }
        .frame(width: 900, height: 572)
        .onExitCommand { if previewIndex != nil { back() } else { cancel() } }
        .onAppear(perform: load)
        .onChange(of: album) { _ in load() }
        .sheet(isPresented: $searchSheet) {
            PhotoSheet { ids in
                searchSheet = false
                var known = Set(selection)
                for id in ids where known.insert(id).inserted { selection.append(id) }
            }.frame(width: 760, height: 500)
        }
    }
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
                IndividualPhotoPicker(albums: data.albums, picked: { ids in
                    showPicker = false
                    add(ids, to: \.assets)
                }, cancel: { showPicker = false })
            }
    }
}
