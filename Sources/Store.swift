import AppKit
import Foundation
import Photos
import SwiftUI

struct Style: Codable, Equatable {
    var frame = "charcoal"
    var mat = "ivory"
    var wall = "linen"
    var size = 1.0
    var matWidth = 1.0
    var seconds = 30
    var order = "randomStart"
    var fade = false
    var options: [String:Any] { ["frame":frame, "mat":mat, "wall":wall, "size":size, "matWidth":matWidth] }
}

enum Store {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let dir = home.appendingPathComponent("Pictures/Gallery Screen Saver")
    static let style = dir.appendingPathComponent("style.json")
    static let selection = dir.appendingPathComponent(".sources.json")
    static let manifest = dir.appendingPathComponent("slides.json")
    static func read<T:Decodable>(_ url: URL, _ fallback: T) throws -> T {
        guard FileManager.default.fileExists(atPath:url.path) else {return fallback}
        return try JSONDecoder().decode(T.self,from:Data(contentsOf:url))
    }
    static func cached() -> [URL] {
        let names = (try? read(manifest, [String]())) ?? []
        return names.filter { $0.hasPrefix("Print-") && $0.hasSuffix(".jpg") && !$0.contains("/") }.map { dir.appendingPathComponent($0) }
    }
    static func write<T:Encodable>(_ object:T, to url:URL) throws {
        let data = try JSONEncoder().encode(object)
        try data.write(to:url,options:.atomic)
    }
    static func withLock<T>(_ action:() throws -> T) throws -> T {
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let file = dir.appendingPathComponent(".settings.lock")
        let fd = open(file.path,O_CREAT|O_RDWR|O_NOFOLLOW,0o600)
        defer { if fd >= 0 {close(fd)} }
        guard fd >= 0, flock(fd,LOCK_EX|LOCK_NB)==0 else {
            throw NSError(domain:"Gallery",code:1,userInfo:[NSLocalizedDescriptionKey:"A refresh is in progress. Try saving again in a moment."])
        }
        return try action()
    }
    static func syncBackground() throws {
        try withLock {
            guard FileManager.default.fileExists(atPath:selection.path) else {return}
            let sources = try read(selection,Sources())
            _ = try Library.sync(sources,directory:dir,download:true) {_,_ in }
        }
    }
}

enum Slide {
    case saved(URL), draft(Picture)
    func photo() -> NSImage? {
        switch self {
        case .saved(let url): return NSImage(contentsOf:url)
        case .draft(let item): return item.thumbnail(3200)
        }
    }
}

final class Studio: ObservableObject {
    @Published var style = Style()
    @Published var sources = Sources()
    @Published var photosTab = false
    @Published var photo:NSImage?
    @Published var loading = false
    @Published var working = false
    @Published var message = ""
    @Published var error:String?
    @Published var position = 0
    @Published var frameNumber = 0
    @Published var count = 0
    @Published var playing = false
    private(set) var savedStyle = Style()
    private(set) var savedSources = Sources()
    private var deck:[Slide] = []
    private var ticket = UUID()
    private var timer:Timer?
    private var previewQueue=DispatchQueue(label:"Gallery.preview",qos:.userInitiated)
    var changed:Bool {style != savedStyle || sources != savedSources}
    init() {
        do {
            savedStyle=try Store.read(Store.style, Style())
            savedSources=try Store.read(Store.selection, Sources())
            sources=savedSources; style=savedStyle
            photosTab = !FileManager.default.fileExists(atPath: Store.selection.path)
        } catch {self.error=error.localizedDescription}
        prepare()
    }
    func prepare() {
        pause()
        ticket=UUID()
        let token=ticket, selected=sources, useCache=selected==savedSources, order=style.order
        loading=true
        photo=nil
        previewQueue.async {
            var slides=useCache ? Store.cached().map(Slide.saved) :
                Library.pictures(selected).filter { !selected.excluded.contains($0.id) }.map(Slide.draft)
            if order=="shuffle" {slides.shuffle()}
            if order=="reverse" {slides.reverse()}
            DispatchQueue.main.async {
                guard token==self.ticket else {return}
                self.deck=slides; self.position=0; self.frameNumber=0; self.count=slides.count; self.display()
            }
        }
    }
    private func display() {
        ticket=UUID()
        guard deck.indices.contains(position) else {photo=nil;loading=false;return}
        let token=ticket,slide=deck[position]
        loading=true
        previewQueue.async {
            let image=autoreleasepool {slide.photo()}
            DispatchQueue.main.async {
                guard token==self.ticket else{return}
                self.photo=image; self.loading=false
            }
        }
    }
    func step(_ delta:Int) {
        guard count>0 else {return}
        position=(position+delta+count)%count
        frameNumber=(frameNumber+delta+5)%5
        display()
        if playing {play()}
    }
    func play() {
        pause()
        playing=true
        timer=Timer.scheduledTimer(withTimeInterval:TimeInterval(style.seconds), repeats:false) { [weak self] _ in self?.step(1) }
    }
    func pause() {timer?.invalidate();timer=nil;playing=false}
    func save() {
        guard !working else {return}
        pause()
        working=true
        let current=sources, look=style, update=current != savedSources
        message=update ? "Preparing photos…" : "Saving…"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let result = try Store.withLock { () -> String in
                    var note="Saved for the next screen saver session."
                    if update {
                        let candidates=Library.pictures(current).filter { !current.excluded.contains($0.id) }
                        guard !candidates.isEmpty else {
                            throw NSError(domain:"Gallery",code:2,userInfo:[NSLocalizedDescriptionKey:"Select at least one available photo. If you use Photos, connect your library in the Photos tab."])
                        }
                        var total=0
                        let written=try Library.sync(current,directory:Store.dir,download:true) { i,n in
                            total=n
                            if i==n || i%max(n/100,1)==0 {
                                DispatchQueue.main.async {self.message="Preparing \(i) of \(n) photos…"}
                            }
                        }
                        try Store.write(current,to:Store.selection)
                        note=written<total ? "Saved \(written) of \(total). Unavailable photos will retry." : "Saved \(written) \(written==1 ? "photo" : "photos")."
                    }
                    try Store.write(look,to:Store.style)
                    return note
                }
                DispatchQueue.main.async {
                    self.savedStyle=look;self.savedSources=current
                    self.working=false; self.message=result
                    if update {self.prepare()}
                }
            } catch {
                DispatchQueue.main.async {
                    self.working=false; self.message="";self.error=error.localizedDescription
                }
            }
        }
    }
}
