import AppKit
import CryptoKit
import Darwin
import ImageIO
import Photos
import UniformTypeIdentifiers

private let cacheTag = "io.github.brianmarkowitz.gallery.export"
private let cacheOwner = "Gallery2"
private let files = FileManager.default

struct Sources: Codable, Equatable {
    var albums: [String] = []
    var assets: [String] = []
    var folders: [String] = []
    var files: [String] = []
    var excluded: Set<String> = []
    var recursive = false
}

struct Choice: Identifiable {
    let id: String
    let name: String
    let count: Int
}

private func diskImage(_ url: URL, pixels: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache:false] as CFDictionary) else { return nil }
    let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                 kCGImageSourceCreateThumbnailWithTransform:true,
                                 kCGImageSourceThumbnailMaxPixelSize:pixels]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

struct Picture: Identifiable {
    let id: String
    let name: String
    let origin: String
    fileprivate let asset: PHAsset?

    fileprivate func image(_ size: CGSize, download: Bool) -> NSImage? {
        if let asset = asset {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = download
            options.isSynchronous = true
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .exact
            var photo: NSImage?
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { image, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) != true { photo = image }
            }
            return photo
        }
        guard let cg = diskImage(URL(fileURLWithPath: id), pixels:Int(max(size.width, size.height))) else { return nil }
        return NSImage(cgImage:cg, size:.zero)
    }

    func thumbnail(_ pixels: Int) -> NSImage? {
        let side = max(1, pixels)
        return image(CGSize(width: side, height: side), download: false)
    }

    fileprivate var filename: String {
        if asset != nil, let first = id.split(separator:"/").first, let uuid = UUID(uuidString:String(first)) {
            return "Print-\(uuid.uuidString).jpg"
        }
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format:"%02x", $0) }.joined()
        return "Print-\(hash).jpg"
    }

    fileprivate var stamp: String? {
        if let asset = asset {
            let date = String(format:"%.6f", asset.modificationDate?.timeIntervalSince1970 ?? 0)
            return "\(cacheOwner)|\(filename)|\(date)"
        }
        var st = stat()
        guard lstat(id, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }
        return "\(cacheOwner)|\(filename)|\(st.st_size)-\(st.st_mtimespec.tv_sec)-\(st.st_mtimespec.tv_nsec)-\(st.st_ino)"
    }
}

private struct SourceIssue: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private func ownedTag(_ url: URL) -> String? {
    var st = stat()
    guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == getuid() else { return nil }
    var buffer = [UInt8](repeating:0, count:512)
    let length = getxattr(url.path, cacheTag, &buffer, buffer.count, 0, XATTR_NOFOLLOW)
    guard length > 0, let tag = String(bytes:buffer.prefix(length), encoding:.utf8),
          tag.hasPrefix("\(cacheOwner)|\(url.lastPathComponent)|") else { return nil }
    return tag
}

enum Library {
    private static var canReadPhotos: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    private static func images() -> PHFetchOptions {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format:"mediaType == %d", PHAssetMediaType.image.rawValue)
        o.includeHiddenAssets = false
        return o
    }

    static func albums() -> [Choice] {
        guard canReadPhotos else { return [] }
        var choices = [Choice]()
        let sets = [PHAssetCollection.fetchAssetCollections(with:.album, subtype:.any, options:nil),
                    PHAssetCollection.fetchAssetCollections(with:.smartAlbum, subtype:.smartAlbumFavorites, options:nil)]
        for collections in sets {
            collections.enumerateObjects { album,_,_ in
                let count = PHAsset.fetchAssets(in:album, options:images()).count
                choices.append(Choice(id:album.localIdentifier, name:album.localizedTitle ?? "Untitled album", count:count))
            }
        }
        return choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func pictures(_ sources: Sources) -> [Picture] {
        collect(sources, skipping:nil).pictures
    }

    static func scan(_ sources: Sources) -> (pictures:[Picture], issue:String?) {
        let result = collect(sources, skipping:nil)
        return (result.pictures, result.issue?.errorDescription)
    }

    private static func collect(_ sources: Sources, skipping destination: URL?) -> (pictures:[Picture], issue:SourceIssue?) {
        var list = [Picture]()
        var seen = Set<String>()
        var issue: SourceIssue?
        let dates = DateFormatter()
        dates.dateStyle = .medium
        dates.timeStyle = .short
        func append(_ asset:PHAsset, _ origin:String) {
            guard seen.insert(asset.localIdentifier).inserted else { return }
            let name = asset.creationDate.map { dates.string(from:$0) } ?? "Photo \(list.count+1)"
            list.append(Picture(id:asset.localIdentifier, name:name, origin:origin, asset:asset))
        }
        if !sources.albums.isEmpty || !sources.assets.isEmpty {
            if canReadPhotos {
                for id in sources.albums {
                    guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers:[id], options:nil).firstObject else {
                        issue = SourceIssue("A selected album is unavailable. Reconnect it or remove it from your selection.")
                        continue
                    }
                    let origin = album.localizedTitle ?? "Untitled album"
                    PHAsset.fetchAssets(in:album, options:images()).enumerateObjects { asset,_,_ in append(asset,origin) }
                }
                if !sources.assets.isEmpty {
                    var assets = [String:PHAsset]()
                    PHAsset.fetchAssets(withLocalIdentifiers:sources.assets, options:images()).enumerateObjects { asset,_,_ in
                        assets[asset.localIdentifier] = asset
                    }
                    for id in sources.assets {
                        if let asset = assets[id] { append(asset,"Individual photos") }
                    }
                }
            } else {
                issue = SourceIssue("Allow access to Photos or remove the Photos sources to use files and folders only.")
            }
        }

        let cache = files.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Gallery Screen Saver")
        let blocked = [cache,destination].compactMap { $0?.standardizedFileURL.resolvingSymlinksInPath().path }
        func blockedPath(_ path:String) -> Bool {
            blocked.contains { path == $0 || path.hasPrefix($0+"/") } ||
                path.lowercased().contains(".photoslibrary/") || path.lowercased().hasSuffix(".photoslibrary")
        }
        func addFile(_ url:URL, _ origin:String) {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard !blockedPath(path), !seen.contains(path),
                  let type = UTType(filenameExtension:url.pathExtension), type.conforms(to:.image),
                  (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true,
                  !url.lastPathComponent.hasPrefix("Print-") || ownedTag(url) == nil else { return }
            seen.insert(path)
            list.append(Picture(id:path, name:url.lastPathComponent, origin:origin, asset:nil))
        }
        let keys: [URLResourceKey] = [.isDirectoryKey,.isSymbolicLinkKey,.isRegularFileKey]
        for path in sources.folders {
            let folder = URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath()
            var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles,.skipsPackageDescendants]
            if !sources.recursive { options.insert(.skipsSubdirectoryDescendants) }
            let unavailable = SourceIssue("Can’t open “\(folder.lastPathComponent)”. Check its location and access permissions.")
            guard !blockedPath(folder.path), files.isReadableFile(atPath:folder.path),
                  let walker = files.enumerator(at:folder, includingPropertiesForKeys:keys, options:options, errorHandler:{ _,_ in
                      issue = unavailable; return true
                  }) else { issue = unavailable; continue }
            var urls = [URL]()
            for case let url as URL in walker {
                let info = try? url.resourceValues(forKeys:Set(keys))
                if info?.isSymbolicLink == true || blockedPath(url.standardizedFileURL.resolvingSymlinksInPath().path) {
                    if info?.isDirectory == true { walker.skipDescendants() }
                    continue
                }
                if info?.isRegularFile == true { urls.append(url) }
            }
            for url in urls.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
                addFile(url,folder.lastPathComponent)
            }
        }
        for path in sources.files {
            let url = URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath()
            if !sources.excluded.contains(url.path) && !files.isReadableFile(atPath:url.path) {
                issue = SourceIssue("Can’t read “\(url.lastPathComponent)”. Reconnect its drive or remove it from your selection.")
                continue
            }
            addFile(url,"Individual photos")
        }
        return (list,issue)
    }

    // Only prior exports bearing our name-specific ownership tag may be replaced or pruned.
    private static func export(_ picture:Picture, to url:URL, download:Bool) throws -> Bool {
        let name = url.lastPathComponent
        guard let tag = picture.stamp else { return false }
        var st = stat()
        if lstat(url.path,&st) == 0 {
            guard let old = ownedTag(url) else { throw SourceIssue("A different file already uses the cache name \(name).") }
            if old == tag, st.st_size > 0 { return true }
        } else if errno != ENOENT { throw SourceIssue("Can’t read the Gallery cache.") }
        guard let photo = picture.image(CGSize(width:4250,height:2050), download:download),
              let cg = photo.cgImage(forProposedRect:nil, context:nil, hints:nil) else { return false }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".gallery-\(UUID().uuidString)")
        defer { try? files.removeItem(at:temp) }
        let failure = SourceIssue("Can’t write a photo to the Gallery cache. Check available disk space and permissions.")
        guard let dst = CGImageDestinationCreateWithURL(temp as CFURL,UTType.jpeg.identifier as CFString,1,nil) else { throw failure }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality:0.94] as CFDictionary)
        guard CGImageDestinationFinalize(dst), chmod(temp.path,0o600) == 0,
              tag.withCString({ setxattr(temp.path,cacheTag,$0,tag.utf8.count,0,XATTR_NOFOLLOW) }) == 0,
              rename(temp.path,url.path) == 0 else { throw failure }
        return true
    }

    static func sync(_ sources:Sources, directory:URL, download:Bool, progress:(Int,Int)->Void) throws -> Int {
        if !files.fileExists(atPath:directory.path) {
            try files.createDirectory(at:directory, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        }
        let fd = open(directory.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
        defer { if fd >= 0 { close(fd) } }
        var st = stat()
        guard fd >= 0, fstat(fd,&st) == 0, st.st_uid == getuid(), st.st_mode & 0o077 == 0 else {
            throw SourceIssue("Gallery needs a private, writable cache folder.")
        }
        guard flock(fd,LOCK_EX|LOCK_NB) == 0 else { throw SourceIssue("Gallery is already refreshing. Try again shortly.") }
        let collection = collect(sources, skipping:directory)
        if let issue = collection.issue { throw issue }
        let chosen = collection.pictures.filter { !sources.excluded.contains($0.id) }
        var slides = [String]()
        progress(0,chosen.count)
        for (index,picture) in chosen.enumerated() {
            try autoreleasepool {
                let file = directory.appendingPathComponent(picture.filename)
                if try export(picture,to:file,download:download) { slides.append(file.lastPathComponent) }
            }
            progress(index+1,chosen.count)
        }
        if !chosen.isEmpty && slides.isEmpty {
            throw SourceIssue("No selected photos could be loaded. Check your files or iCloud connection.")
        }
        let manifest = directory.appendingPathComponent("slides.json")
        let data = try JSONEncoder().encode(slides)
        if (try? Data(contentsOf:manifest)) != data {
            try data.write(to:manifest,options:.atomic)
        }
        let keep = Set(chosen.map(\.filename))
        if let existing = try? files.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) {
            for url in existing {
                let name = url.lastPathComponent
                if name.hasPrefix("Print-"), name.hasSuffix(".jpg"), !keep.contains(name), ownedTag(url) != nil {
                    try? files.removeItem(at:url)
                }
            }
        }
        return slides.count
    }
}
