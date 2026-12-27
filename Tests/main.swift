import AppKit

// Everything, including the image fixture used by startup.m, lives in test.sh's
// temporary working directory. Do not request access to the system photo library.
let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
let folder = root.appendingPathComponent("Pictures")
let nested = folder.appendingPathComponent("Nested")
let cache = root.appendingPathComponent("Cache")
let manifest = cache.appendingPathComponent("slides.json")
try fm.createDirectory(at: nested, withIntermediateDirectories: true)

let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 32,
                              bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                              isPlanar: false, colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
for y in 0..<32 {
    for x in 0..<48 {
        let p = bitmap.bitmapData!.advanced(by: y * bitmap.bytesPerRow + x * 3)
        p[0] = y < 16 ? 250 : 12
        p[1] = 110
        p[2] = y < 16 ? 10 : 220
    }
}
let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
let sample = root.appendingPathComponent("Sample.jpg")
let first = folder.appendingPathComponent("First.jpg")
let second = nested.appendingPathComponent("Second.jpg")
for file in [sample, first, second] { try jpeg.write(to: file) }

func sync(_ sources: Sources) throws -> [String] {
    let count = try Library.sync(sources, directory: cache, download: false) { _, _ in }
    let list = try JSONDecoder().decode([String].self, from: Data(contentsOf: manifest))
    precondition(count == list.count && Set(list).count == count)
    for name in list {
        precondition(NSImage(contentsOf: cache.appendingPathComponent(name)) != nil)
    }
    return list
}

var selection = Sources()
precondition(selection.albums.isEmpty && selection.assets.isEmpty)
selection.folders = [folder.path]
selection.files = [first.path, sample.path]
let initial = try sync(selection)
precondition(initial.count == 2, "Loose files must not duplicate folder entries")
selection.recursive = true
selection.folders.append(nested.path)
let expanded = try sync(selection)
precondition(expanded.count == 3, "Overlapping folders must not repeat photos")
selection.folders = [folder.path]
let recursive = try sync(selection)
precondition(recursive == expanded, "Subfolders should be included in recursive mode")

let unowned = cache.appendingPathComponent("Print-unowned.jpg")
try jpeg.write(to: unowned)
selection.excluded = [second.resolvingSymlinksInPath().path]
let filtered = try sync(selection)
precondition(filtered == initial)
let removed = Set(expanded).subtracting(filtered).first!
precondition(!fm.fileExists(atPath: cache.appendingPathComponent(removed).path))
for file in [first, second, sample, unowned] {
    let original = try Data(contentsOf: file)
    precondition(original == jpeg, "Never delete or modify an original or an unowned cache file")
}

selection.folders.append(root.appendingPathComponent("Disconnected").path)
do {
    _ = try sync(selection)
    fatalError("A disconnected folder should fail the refresh")
} catch {
    let unchanged = try JSONDecoder().decode([String].self, from: Data(contentsOf: manifest))
    precondition(unchanged == filtered, "An unsuccessful refresh must preserve the previous selection")
}
print("File and folder deduplication, recursion, exclusions and cache safety passed.")
