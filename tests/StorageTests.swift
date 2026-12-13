import Cocoa
@main struct StorageTests {
    @MainActor static func main() throws {
        if CommandLine.arguments.contains("--read-only") {
            for section in [SectionID.apps,.ai,.remnants,.junk,.trash] {
                let scan = DiskScan()
                try scan.scan(section)
                print(section,scan.rows.count,scan.rows.reduce(Int64(0)){$0+$1.bytes},scan.missed)
            }
            return
        }
        let fm = FileManager.default
        let root = URL(fileURLWithPath:NSTemporaryDirectory().replacingOccurrences(of:"^/var/",with:"/private/var/",options:.regularExpression)).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        func file(_ path:String,_ text:String = "abc") throws -> URL {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:url)
            return url
        }
        precondition(Bundle(url:PhotosShortcut.url)?.bundleIdentifier == "com.apple.Photos")
        let photo = try file("Files/Test.photoslibrary/originals/photo.jpg")
        do {
            try DiskScan(root:root).scan(.duplicates,folder:photo.deletingLastPathComponent())
            fatalError("Photos library subdirectory accepted")
        } catch CocoaError.fileReadNoPermission {}
        let first = try file("Files/a")
        let second = try file("Files/b")
        _ = try file("Files/c","def")
        _ = try file("Files/.secret")
        try fm.createSymbolicLink(at:root.appendingPathComponent("Files/link"),withDestinationURL:first)
        let scan = DiskScan(root:root)
        try scan.scan(.duplicates,folder:first.deletingLastPathComponent())
        precondition(scan.rows.count == 2 && scan.rows[0].protected && !scan.rows[1].protected)
        func denied(_ item: Entry) {
            do { try scan.move(item); fatalError("unexpected trash") } catch {}
        }
        denied(scan.rows[0])
        try Data("changed".utf8).write(to:first)
        denied(scan.rows[1])
        try Data("abc".utf8).write(to:first)
        try Data("changed".utf8).write(to:second)
        denied(scan.rows[1])
        let old = try file("Library/Caches/com.example.removed/old.log")
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:0)],ofItemAtPath:old.path)
        _ = try file("Library/Caches/com.example.removed/new")
        _ = try file("Library/Application Support/Claude/chat")
        let junk = DiskScan(root:root)
        try junk.scan(.junk)
        precondition(junk.rows.map(\.id) == [old.path])
        let model = try file("Library/Caches/Claude/models/test.gguf")
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:0)],ofItemAtPath:model.path)
        let ai = DiskScan(root:root)
        try ai.scan(.ai)
        precondition(ai.rows.contains{$0.url.lastPathComponent == "Claude" && $0.protected})
        precondition(ai.rows.contains{$0.id == model.path && $0.protected})
        let trash = DiskScan(root:root)
        _ = try file(".Trash/File")
        try trash.scan(.trash)
        precondition(trash.rows.count == 1 && trash.rows[0].protected)
        denied(trash.rows[0])
        let large = try file("Files/big")
        let handle = try FileHandle(forWritingTo:large)
        try handle.truncate(atOffset:100_000_001)
        try handle.close()
        let files = DiskScan(root:root)
        try files.scan(.large,folder:large.deletingLastPathComponent())
        precondition(files.rows.map(\.id) == [large.path])
        precondition(!junk.rows[0].protected)
        let unknown = try file("Library/Caches/Example/mystery")
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:0)],ofItemAtPath:unknown.path)
        let blocked = DiskScan(root:root,excluding:[old.deletingLastPathComponent().path])
        try blocked.scan(.junk)
        precondition(!blocked.rows.contains{$0.id == old.path})
        precondition(blocked.rows.contains{$0.id == unknown.path && $0.protected})
        do { try blocked.move(junk.rows[0]); fatalError("excluded path moved") } catch {}
        let downloads = try file("Downloads/installer.dmg")
        let temporary = try file("Library/Caches/Example/stale.tmp")
        let log = try file("Library/Logs/Example/stale.log")
        _ = try file("Library/Caches/Example/fresh.tmp")
        for url in [temporary, log] {
            try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:0)],ofItemAtPath:url.path)
        }
        let quick = DiskScan(root:root)
        try quick.scan(.quick)
        precondition(Set(quick.rows.map(\.id)) == [old.path,temporary.path,log.path])
        let quickExcluded = DiskScan(root:root,excluding:[old.path,temporary.path,log.deletingLastPathComponent().path])
        try quickExcluded.scan(.quick)
        precondition(quickExcluded.rows.isEmpty)
        let installer = DiskScan(root:root)
        try installer.scan(.installers)
        precondition(installer.rows.map(\.id) == [downloads.path])
        let smart = DiskScan(root:root)
        try smart.scan(.smart)
        precondition(smart.rows.filter{$0.id == model.path}.count == 1)
        precondition(smart.rows.first{$0.id == model.path}?.protected == true)
        precondition(Set(smart.rows.map(\.id)).count == smart.rows.count)
        let empty = root.appendingPathComponent("Files/Empty")
        try fm.createDirectory(at:empty,withIntermediateDirectories:true)
        _ = try file("Files/NotEmpty/.hidden")
        _ = try file("Files/Project/package.json")
        try fm.createDirectory(at:root.appendingPathComponent("Files/Project/Empty"),withIntermediateDirectories:true)
        let folders = DiskScan(root:root)
        try folders.scan(.empty,folder:first.deletingLastPathComponent())
        precondition(folders.rows.map(\.id) == [empty.path])
        _ = try file("Files/Empty/new")
        denied(folders.rows[0])
        let analysis = DiskScan(root:root)
        try analysis.scan(.disk,folder:first.deletingLastPathComponent())
        precondition(analysis.rows.contains{$0.id == large.path && $0.protected})
        precondition(!analysis.rows.contains{$0.url.lastPathComponent == "Project"})
        if CommandLine.arguments.contains("--trash-fixture") {
            let unique = try file("Files/MacCleanup-Test-"+UUID().uuidString)
            let original = Stamp(unique)!
            let moved = try scan.move(Entry(url:unique,stamp:original,label:"test"))
            guard let moved, moved.lastPathComponent == unique.lastPathComponent, Stamp(moved)?.inode == original.inode else { fatalError("fixture not found") }
            do {
                try fm.moveItem(at:moved,to:unique.deletingLastPathComponent().appendingPathComponent("restored"))
            }
            precondition(!fm.fileExists(atPath:unique.path))
        }
        print("OK storage safeguards")
    }
}
