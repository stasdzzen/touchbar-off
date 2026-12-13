import SwiftUI
import CryptoKit
import QuickLook

private let fm = FileManager.default
private let home = fm.homeDirectoryForCurrentUser
private func t(_ ru: String, _ en: String) -> String {
    Bundle.preferredLocalizations(from:["en","ru"], forPreferences:Locale.preferredLanguages).first == "ru" ? ru : en
}
private func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

enum SectionID: Int, CaseIterable {
    case junk, large, duplicates, apps, ai, remnants, trash, smart, disk, installers, empty, developer, exclusions, history, login, physical, photos, quick
    var folderRequired: Bool { [.large,.duplicates,.disk,.empty].contains(self) }
    var title: String {
        [t("Мусор","Junk"),t("Большие файлы","Large files"),t("Дубликаты","Duplicates"),
         t("Приложения","Applications"),t("ИИ-приложения","AI apps"),t("Возможные остатки","Possible leftovers"),t("Корзина","Trash"),
         t("Расширенная проверка","Advanced scan"),t("Анализ диска","Disk Analysis"),t("Установщики","Installers"),
         t("Пустые папки","Empty folders"),t("Разработка","Developer"),t("Исключения","Exclusions"),
         t("История","History"),t("Автозагрузка","Login Items"),t("Чистка Mac","Clean Mac"),t("Фото и видео","Photos and videos"),t("Очистка диска","Disk Cleanup")][rawValue]
    }
    var icon: String { ["sparkles","doc","square.on.square","app.dashed","cpu","archivebox","trash","wand.and.stars","chart.bar","shippingbox","folder","hammer","shield","clock","power","macbook","photo","sparkles"][rawValue] }
    var hint: String {
        switch self {
        case .smart: return t("Кеши, журналы, установщики, остатки и данные ИИ без повторов. Проверьте каждую группу.","Review caches, logs, installers, leftovers and AI data without double counting.")
        case .disk: return t("Размер доступных файлов по подпапкам. Выберите папку, чтобы посмотреть её содержимое.","Sizes of accessible files by folder. Select a folder to inspect it.")
        case .empty: return t("Только полностью пустые папки. Каталоги проектов пропускаются.","Only completely empty folders. Project directories are skipped.")
        case .installers: return t("Образы дисков и пакеты из Загрузок. Дата последнего изменения указана рядом.","Disk images and packages from Downloads with modification dates.")
        case .developer: return t("Старые файлы DerivedData и симуляторы Xcode. Симуляторы доступны для просмотра.","Old DerivedData files and Xcode simulators. Simulators are read-only.")
        case .exclusions,.history,.login,.physical,.photos,.quick: return ""
        case .junk: return t("Кеши и журналы старше 30 дней, включая DerivedData. Установщики — из Загрузок.","Caches and logs older than 30 days, including DerivedData. Installers from Downloads.")
        case .large: return t("Файлы от 100 МБ в выбранной папке и её подпапках.","Files of 100 MB or larger in the selected folder and its subfolders.")
        case .duplicates: return t("Сравнение содержимого по SHA-256. Одна копия в каждой группе защищена.","SHA-256 content comparison. One copy in each group is protected.")
        case .apps: return t("Закройте приложение перед удалением. Кеши и настройки проверяются отдельно.","Quit an app before removal. Review caches and preferences separately.")
        case .ai: return t("Известные ИИ-приложения и их остатки. Профили, чаты и модели — только просмотр.","Known AI apps and leftovers. Profiles, chats and models are for review only.")
        case .remnants: return t("Приложение не найдено. Проверьте владельца данных в Finder перед удалением.","App not found. Check the owner in Finder before removing anything.")
        case .trash: return t("Только просмотр. Восстанавливайте файлы и очищайте Корзину в Finder.","Review only. Use Finder to restore files or empty Trash.")
        }
    }
}

struct Stamp: Equatable {
    let device: dev_t, inode: ino_t, bytes: Int64, seconds: Int, nanos: Int
    let directory: Bool, modified: Date
    init?(_ url: URL) {
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        directory = s.st_mode & S_IFMT == S_IFDIR
        guard directory || (s.st_mode & S_IFMT == S_IFREG && s.st_nlink == 1) else { return nil }
        modified = Date(timeIntervalSince1970:Double(s.st_mtimespec.tv_sec))
        device = s.st_dev; inode = s.st_ino; bytes = s.st_size
        seconds = s.st_ctimespec.tv_sec; nanos = s.st_ctimespec.tv_nsec
    }
}
struct Entry: Identifiable {
    let url: URL, stamp: Stamp, label: String
    var id: String { url.path }
    var owner: String? = nil
    var protected = false
    var keeper: URL? = nil
    var digest: String? = nil
    var empty = false
    var total: Int64? = nil
    var bytes: Int64 { total ?? (stamp.directory ? 0 : stamp.bytes) }
}
private func canonical(_ url: URL) -> Bool {
    guard let resolved = realpath(url.path,nil) else { return false }
    defer { free(resolved) }
    return String(cString:resolved) == url.path
}
private func hashFile(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hash = SHA256()
    while let data = try file.read(upToCount: 1048576), !data.isEmpty {
        try Task.checkCancellation()
        hash.update(data: data)
    }
    return hash.finalize().map { String(format:"%02x",$0) }.joined()
}

struct Protection {
    static func excluded(_ path: String, by paths:[String]) -> Bool {
        paths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
    static func sensitive(_ url: URL) -> Bool {
        let names = ["secrets","browser","google chrome","firefox","safari","default","keychains","profiles","cookies","login data","projects","chats","sessions","credentials","tokens","models","blobs","databases","passwords","cloudstorage","mobile documents","libraries","memory","memories","workspaces","conversations","agents","auth"]
        let ext = ["db","sqlite","sqlite3","key","pem","p12","kdbx","plist","gguf","safetensors","jsonl","onnx","pth","pt","heic","jpg","jpeg","png","raw","dng","webp","tiff","doc","docx","pages","pdf","numbers","xlsx","pptx"]
        return ext.contains(url.pathExtension.lowercased()) || url.pathComponents.contains { names.contains($0.lowercased()) }
    }
    static func project(_ url:URL) -> Bool {
        [".git",".hg","Package.swift","package.json","Cargo.toml","pyproject.toml","go.mod"].contains {
            fm.fileExists(atPath:url.appendingPathComponent($0).path)
        }
    }
}

final class DiskScan {
    private let base: URL
    private let library: URL
    private let aiIDs = ["com.openai.chat","com.openai.codex","com.anthropic.claudefordesktop","com.todesktop.230313mzl4w4u92","com.ollama.ollama","ai.perplexity.mac","com.lmstudio.app"]
    private let aiNames = ["ChatGPT","Claude","Codex","Cursor","Ollama","LM Studio","Perplexity"]
    private var installed = [String:URL]()
    private var seen = Set<String>()
    private(set) var rows = [Entry]()
    private(set) var missed = 0
    private let excluded: [String]
    init(root: URL = home, excluding paths: [String] = []) {
        excluded = paths
        base = root; library = root.appendingPathComponent("Library") }
    private func children(_ url: URL) -> [URL] {
        guard !Protection.excluded(url.path,by:excluded), canonical(url), Stamp(url)?.directory == true else {
            if fm.fileExists(atPath:url.path) { missed += 1 }
            return []
        }
        do { return try fm.contentsOfDirectory(at:url,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) }
        catch { missed += 1; return [] }
    }
    private func walk(_ root: URL, _ visit: (URL,Stamp)->Void) {
        guard !Protection.excluded(root.path,by:excluded), canonical(root), let parent = Stamp(root), parent.directory,
              let iterator = fm.enumerator(at:root,includingPropertiesForKeys:[.isPackageKey,.isAliasFileKey,.isUbiquitousItemKey],
                    options:[.skipsHiddenFiles,.skipsPackageDescendants],errorHandler:{ _,_ in self.missed += 1; return true })
        else { missed += 1; return }
        for case let file as URL in iterator {
            if Task.isCancelled { return }
            guard !Protection.excluded(file.path,by:excluded), file.pathExtension.lowercased() != "photoslibrary", let s = Stamp(file), s.device == parent.device,
                  let v = try? file.resourceValues(forKeys:[.isPackageKey,.isAliasFileKey,.isUbiquitousItemKey]),
                  v.isUbiquitousItem != true, v.isAliasFile != true, v.isPackage != true
            else { iterator.skipDescendants(); continue }
            if s.directory {
                if root.path.hasPrefix(base.path + "/") && (!root.path.hasPrefix(library.path + "/") || root.path.hasPrefix(library.appendingPathComponent("Caches").path+"/") || root.path.hasPrefix(library.appendingPathComponent("Logs").path+"/")) && Protection.project(file) { iterator.skipDescendants() }
            } else { visit(file,s) }
        }
    }
    private func add(_ candidate: Entry) {
        guard !Protection.excluded(candidate.id,by:excluded) else { return }
        var entry = candidate
        if Protection.sensitive(entry.url) || (entry.stamp.directory && excluded.contains(where:{$0.hasPrefix(entry.id+"/")})) { entry.protected = true }
        if seen.insert(entry.id).inserted { rows.append(entry) }
    }
    private func oldFiles(_ root: URL, _ name: String, _ owner: String? = nil, review: Bool = false) {
        let cutoff = Date().addingTimeInterval(-30*86400)
        walk(root) { url,s in
            guard s.bytes > 0, let modified = try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
                  modified < cutoff else { return }
            let ext = url.pathExtension.lowercased()
            let sensitive = ["sqlite","sqlite3","db","db3","json","jsonl","plist","gguf","safetensors","bin","pt","pth","onnx","key","pem","pdf","doc","docx","pages","xlsx","zip","mov","mp4"].contains(ext)
                || url.pathComponents.contains(where:{ ["models","blobs","checkpoints","chats","sessions","profiles","projects","databases"].contains($0.lowercased()) })
            let disposable = ["log","tmp","cache","ips","crash","trace","dmp","temp","pcm","o","dia"].contains(ext)
                || url.pathComponents.contains(where:{ ["GPUCache","Code Cache","Cache_Data","ModuleCache.noindex"].contains($0) })
            add(Entry(url:url,stamp:s,label:name,owner:owner,protected:sensitive || review || !disposable))
        }
    }
    private func indexApps() {
        for dir in (base == home ? [URL(fileURLWithPath:"/Applications")] : []) + [base.appendingPathComponent("Applications")] {
            for app in children(dir) where app.pathExtension == "app" {
                guard let id = Bundle(url:app)?.bundleIdentifier, id != "com.dzzen.maccleanup",
                      !id.hasPrefix("com.apple."), canonical(app), Stamp(app)?.directory == true else { continue }
                installed[id] = app
            }
        }
    }
    private func related(_ section: SectionID) {
        indexApps()
        let knownAI = Set(installed.compactMap { aiNames.contains($0.value.deletingPathExtension().lastPathComponent) ? $0.key : nil })
        func isAI(_ id: String) -> Bool { knownAI.contains(id) || aiIDs.contains(id.lowercased()) || aiNames.contains(id) }
        if section != .remnants {
            for (id,app) in installed where section == .apps || isAI(id) {
                guard let stamp = Stamp(app) else { continue }
                var item = Entry(url:app,stamp:stamp,label:id,owner:id)
                var n: Int64 = 0
                walk(app) { _,s in n += s.bytes }
                item.total = n
                add(item)
            }
        }
        for folder in ["Caches","Logs","Preferences","Application Support"] {
            for url in children(library.appendingPathComponent(folder)) {
                if Task.isCancelled { return }
                let prefs = folder == "Preferences"
                if prefs && url.pathExtension != "plist" { continue }
                let id = (prefs ? url.deletingPathExtension() : url).lastPathComponent
                guard !id.lowercased().hasPrefix("com.apple."), id != "com.dzzen.maccleanup",
                      id != "local.touchbaroff.menubar", let stamp = Stamp(url), canonical(url) else { continue }
                let known = installed[id] != nil
                switch section {
                case .apps: guard known else { continue }
                case .ai: guard isAI(id) else { continue }
                default:
                    guard !known, id.split(separator:".").count >= 3 || isAI(id),
                          NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) == nil,
                          !installed.values.contains(where:{$0.deletingPathExtension().lastPathComponent == id}) else { continue }
                }
                let label = id + " · " + folder
                if stamp.directory && (folder == "Caches" || folder == "Logs") {
                    oldFiles(url,label,id,review:section == .remnants)
                } else {
                    add(Entry(url:url,stamp:stamp,label:label,owner:id,protected:true))
                }
            }
        }
        if section == .ai {
            for repo in children(base.appendingPathComponent(".cache/huggingface/hub")) where repo.lastPathComponent.hasPrefix("models--") {
                for revision in children(repo.appendingPathComponent("snapshots")) {
                    if let stamp = Stamp(revision), stamp.directory, canonical(revision) {
                        add(Entry(url:revision,stamp:stamp,label:t("Версия модели","Model revision"),owner:repo.lastPathComponent,protected:true))
                    }
                }
            }
            for path in [".ollama",".lmstudio",".cache/huggingface",".claude",".codex"] {
                let url = base.appendingPathComponent(path)
                if let s = Stamp(url), canonical(url) {
                    if [".ollama",".lmstudio",".cache/huggingface"].contains(path) {
                        walk(url) { file,stamp in
                            let partial = ["partial","part","incomplete","download","tmp"].contains(file.pathExtension.lowercased()) || file.lastPathComponent.contains("-partial")
                            let kind = partial ? t("Незавершённая загрузка","Partial download") :
                                (file.path.contains("/snapshots/") ? t("Версия модели","Model revision") : t("Локальные данные","Local data"))
                            add(Entry(url:file,stamp:stamp,label:kind,owner:path,protected:true))
                        }
                    }
                    add(Entry(url:url,stamp:s,label:path,owner:path,protected:true))
                }
            }
        }
    }
    func scan(_ section: SectionID, folder: URL? = nil) throws {
        switch section {
        case .quick:
            for folder in ["Caches","Logs"] {
                let root = library.appendingPathComponent(folder)
                let cutoff = Date().addingTimeInterval(-30*86400)
                for dir in children(root) where !dir.lastPathComponent.lowercased().hasPrefix("com.apple.") {
                    try Task.checkCancellation()
                    guard Stamp(dir)?.directory == true, !Protection.project(dir) else { continue }
                    walk(dir) { file,stamp in
                        guard stamp.bytes > 0, stamp.modified < cutoff, !Protection.sensitive(file) else { return }
                        let ext = file.pathExtension.lowercased()
                        let logs = ["log","ips","crash"].contains(ext)
                        let gpu = folder == "Caches" && file.deletingLastPathComponent().lastPathComponent == "GPUCache"
                            && (file.lastPathComponent.range(of:"^(data_[0-3]|f_[a-f0-9]{6})$",options:.regularExpression) != nil)
                        guard logs || gpu || (folder == "Caches" && ["tmp","temp","cache"].contains(ext)) else { return }
                        let title = logs ? t("Старые журналы","Old logs") : t("Временные файлы приложений","Temporary app files")
                        add(Entry(url:file,stamp:stamp,label:title,owner:dir.lastPathComponent))
                    }
                }
            }
        case .smart:
            for part in [SectionID.remnants,.ai,.junk] {
                let child = DiskScan(root:base,excluding:excluded)
                try child.scan(part)
                missed += child.missed
                for item in child.rows where !item.stamp.directory {
                    var copy = Entry(url:item.url,stamp:item.stamp,label:part.title+" · "+item.label,owner:item.owner,protected:item.protected)
                    if part == .remnants { copy.protected = true }
                    add(copy)
                }
            }
        case .large,.duplicates,.disk,.empty:
            guard let root = folder, (try? root.resourceValues(forKeys:[.isPackageKey]).isPackage) != true, root.path.hasPrefix(base.path + "/"), canonical(root),
                  !root.pathComponents.dropFirst(base.pathComponents.count).contains(where:{$0.hasPrefix(".") || $0.lowercased()=="library" || ["app","photoslibrary","bundle","framework"].contains(($0 as NSString).pathExtension.lowercased())})
            else { throw CocoaError(.fileReadNoPermission) }
            var ancestor = root
            while ancestor.path != base.path {
                guard ancestor.path.hasPrefix(base.path + "/"), !Protection.project(ancestor),
                      !Protection.sensitive(ancestor) else { throw CocoaError(.fileReadNoPermission) }
                ancestor.deleteLastPathComponent()
            }
            if section == .empty {
                try emptyFolders(root)
                break
            }
            if section == .disk {
                for url in children(root) {
                    try Task.checkCancellation()
                    guard let s = Stamp(url), canonical(url), url.pathExtension.lowercased() != "photoslibrary",
                          (try? url.resourceValues(forKeys:[.isPackageKey]).isPackage) == false, !Protection.project(url) else { continue }
                    var item = Entry(url:url,stamp:s,label:section.title,protected:true)
                    if s.directory {
                        var total:Int64 = 0
                        walk(url) { _,file in total += file.bytes }
                        item.total = total
                    }
                    add(item)
                }
                break
            }
            var buckets = [Int64:[Entry]]()
            walk(root) { url,s in
                if section == .large {
                    if s.bytes >= 100_000_000 { add(Entry(url:url,stamp:s,label:section.title)) }
                } else if s.bytes > 0 { buckets[s.bytes,default:[]].append(Entry(url:url,stamp:s,label:"")) }
            }
            for group in buckets.values where group.count > 1 {
                var matches = [String:[Entry]]()
                for file in group {
                    try Task.checkCancellation()
                    guard let hash = try? hashFile(file.url), Stamp(file.url) == file.stamp else { missed += 1; continue }
                    matches[hash,default:[]].append(file)
                }
                for (hash,files) in matches where files.count > 1 {
                    let sorted = files.sorted{$0.id < $1.id}
                    for (i,file) in sorted.enumerated() {
                        add(Entry(url:file.url,stamp:file.stamp,label:String(hash.prefix(10)),protected:i==0,keeper:sorted[0].url,digest:hash))
                    }
                }
            }
        case .junk,.installers,.developer:
            let roots = section == .developer ? ["Developer/Xcode/DerivedData"] : (section == .junk ? ["Caches","Logs","Developer/Xcode/DerivedData"] : [])
            for name in roots {
                let root = library.appendingPathComponent(name)
                for dir in children(root) where !dir.lastPathComponent.lowercased().hasPrefix("com.apple.") {
                    if Task.isCancelled { return }
                    if Stamp(dir)?.directory == true { oldFiles(dir,name+" · "+dir.lastPathComponent,dir.lastPathComponent) }
                }
            }
            if section != .installers {
            for device in children(library.appendingPathComponent("Developer/CoreSimulator/Devices")) {
                guard let stamp = Stamp(device), stamp.directory, UUID(uuidString:device.lastPathComponent) != nil else { continue }
                add(Entry(url:device,stamp:stamp,label:t("Симулятор Xcode","Xcode simulator"),protected:true))
            }
            }
            if section == .developer { break }
            for url in children(base.appendingPathComponent("Downloads")) where ["dmg","pkg"].contains(url.pathExtension.lowercased()) {
                if let s = Stamp(url), !s.directory { add(Entry(url:url,stamp:s,label:t("Установщик","Installer"))) }
            }
        case .trash:
            for url in children(base.appendingPathComponent(".Trash")) {
                if let s = Stamp(url) { add(Entry(url:url,stamp:s,label:section.title,protected:true)) }
            }
        case .apps,.ai,.remnants: related(section)
        default: break
        }
        try Task.checkCancellation()
        rows.sort { a,b in
            if section == .duplicates && a.label != b.label { return a.label < b.label }
            if section == .duplicates { return a.id < b.id }
            if section == .apps || section == .ai, a.owner != b.owner { return (a.owner ?? "") < (b.owner ?? "") }
            return a.bytes > b.bytes
        }
    }
    private func emptyFolders(_ root: URL) throws {
        guard !Protection.excluded(root.path, by:excluded), canonical(root), let s = Stamp(root), s.directory else { return }
        for child in children(root) {
            try Task.checkCancellation()
            guard let stamp = Stamp(child), stamp.directory, stamp.device == s.device, canonical(child),
                  !Protection.excluded(child.path,by:excluded), !Protection.sensitive(child), !Protection.project(child),
                  child.pathExtension.lowercased() != "photoslibrary",
                  (try? child.resourceValues(forKeys:[.isPackageKey]).isPackage) == false else { continue }
            if (try? fm.contentsOfDirectory(atPath:child.path).isEmpty) == true {
                add(Entry(url:child,stamp:stamp,label:SectionID.empty.title,empty:true))
            } else { try emptyFolders(child) }
        }
    }
    @discardableResult func move(_ item: Entry) throws -> URL? {
        guard !item.protected, !Protection.sensitive(item.url), !Protection.excluded(item.id,by:excluded),
              !excluded.contains(where:{$0.hasPrefix(item.id+"/")}), canonical(item.url), Stamp(item.url) == item.stamp,
              !item.stamp.directory || (item.empty && (try? fm.contentsOfDirectory(atPath:item.id).isEmpty) == true) || (item.url.pathExtension == "app" && item.owner != nil && Bundle(url:item.url)?.bundleIdentifier == item.owner),
              !NSWorkspace.shared.runningApplications.contains(where:{ app in
                  item.owner != nil && (app.bundleIdentifier == item.owner || app.localizedName == item.owner)
              }) else { throw CocoaError(.fileWriteNoPermission) }
        if let keeper = item.keeper {
            guard keeper != item.url, canonical(keeper), Stamp(keeper)?.directory == false,
                  try hashFile(keeper) == item.digest, try hashFile(item.url) == item.digest else { throw CocoaError(.fileReadCorruptFile) }
        }
        guard canonical(item.url), Stamp(item.url) == item.stamp else { throw CocoaError(.fileWriteNoPermission) }
        var result: NSURL?
        try fm.trashItem(at:item.url,resultingItemURL:&result)
        return result as URL?
    }
}

@MainActor final class StorageModel: ObservableObject {
    @Published var section: SectionID? = .quick
    @Published var didMoveFiles = false
    @Published var rows = [Entry]()
    @Published var message = ""
    @Published var query = ""
    @Published var busy = false
    @Published var moving = false
    @Published var selected = Set<String>()
    @Published var sort = 0
    @Published var preview: URL?
    @Published var location: URL?
    @Published var exclusions = UserDefaults.standard.stringArray(forKey:"DiskExclusions") ?? [] {
        didSet { UserDefaults.standard.set(exclusions,forKey:"DiskExclusions") }
    }
    @Published var history = UserDefaults.standard.array(forKey:"DiskHistory") as? [[String:String]] ?? [] {
        didSet { UserDefaults.standard.set(history,forKey:"DiskHistory") }
    }
    func exclude(_ url:URL) {
        guard !moving, !exclusions.contains(url.path) else { return }
        exclusions.append(url.path)
        rows.removeAll { Protection.excluded($0.id,by:exclusions) }
        selected.removeAll()
        message = t("Добавлено в исключения","Added to exclusions")
    }
    func chooseExclusion() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url { exclude(url) }
    }
    @Published var free: Int64 = 0
    @Published var capacity: Int64 = 0
    private var worker: Task<Void,Never>?
    func refresh() {
        let v = try? home.resourceValues(forKeys:[.volumeAvailableCapacityKey,.volumeTotalCapacityKey])
        free = Int64(v?.volumeAvailableCapacity ?? 0)
        capacity = Int64(v?.volumeTotalCapacity ?? 0)
    }
    func reset() {
        worker?.cancel()
        didMoveFiles = false
        rows = []; selected.removeAll(); location = nil; preview = nil; query = ""; message = ""; busy = false
    }
    func scan(at path:URL? = nil) {
        guard let section else { return }
        var folder = path
        if section.folderRequired && folder == nil {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.message = t("Выберите локальную папку внутри домашней папки, кроме Библиотеки.","Choose a local folder inside your home folder, excluding Library.")
            guard panel.runModal() == .OK else { return }
            folder = panel.url
        }
        reset()
        busy = true
        location = folder
        let rules = exclusions
        let root = folder
        worker = Task.detached(priority:.userInitiated) { [weak self] in
            let scan = DiskScan(excluding:rules)
            do {
                try scan.scan(section,folder:root)
                let summary = t("Объектов: ","Items: ") + "\(scan.rows.count) · " + size(scan.rows.reduce(0){ $0 + $1.bytes }) +
                    (scan.missed > 0 ? t(" · Неполный доступ"," · Partial access") : "")
                var report = summary
                if section == .quick {
                    report = scan.rows.isEmpty ? t("Нет старых файлов для очистки","No old files to clean") :
                        t("Отметьте категории. Стрелка раскрывает список файлов.","Check categories. Use the arrow to review files.")
                    if scan.missed > 0 { report += t(" · Проверены не все папки"," · Some folders couldn’t be checked") }
                }
                await self?.finish(scan.rows,report)
            } catch { await self?.finish([],t("Папка недоступна или защищена. Выберите другую.","Folder unavailable or protected. Choose another.")) }
        }
    }
    private func finish(_ result:[Entry],_ text:String) {
        guard !Task.isCancelled else { return }
        busy = false; rows = result; message = text
        refresh()
    }
    func confirm(_ items:[Entry]) {
        guard !moving, !items.isEmpty, items.count == selected.count,
              items.allSatisfy({selected.contains($0.id) && !$0.protected}),
              items.count == 1 || items.allSatisfy({!$0.stamp.directory || $0.empty}) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = t("Переместить в Корзину?","Move to Trash?")
        let app = items.contains { $0.stamp.directory && !$0.empty }
        let warning = app ? t("Приложение станет недоступно всем пользователям. Данные останутся.","All users will lose access to the app. Its data will remain.") :
            t("Проверьте пути. Для восстановления откройте Корзину.","Check the paths. To restore items, open Trash.")
        alert.informativeText = "\(items.count) · " + size(items.reduce(0){$0+$1.bytes}) + "\n" + warning
        let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:440,height:145))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame:scroll.bounds)
        text.isEditable = false
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.string = items.map(\.id).joined(separator:"\n\n")
        scroll.documentView = text
        if section == .quick {
            let names = Set(items.map(\.label)).sorted().joined(separator:", ")
            alert.informativeText = names + "\n" + t("Файлов: ","Files: ") + String(items.count) + " · " +
                size(items.reduce(0){$0+$1.bytes}) + "\n\n" +
                t("Файлы можно вернуть из Корзины в Finder.","You can restore these files from Trash in Finder.")
        } else {
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle:t("Отмена","Cancel")).keyEquivalent = "\r"
        let button = alert.addButton(withTitle:t("В Корзину","Move to Trash"))
        button.hasDestructiveAction = true
        button.keyEquivalent = ""
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        moving = true
        let rules = exclusions
        Task.detached {
            let scan = DiskScan(excluding:rules)
            var moved = [[String:String]]()
            for item in items {
                do {
                    let result = try scan.move(item)
                    moved.append(["from":item.id,"to":result?.path ?? "","date":Date().formatted(),"size":size(item.bytes)])
                } catch { continue }
            }
            await self.didMove(moved,items.count)
        }
    }
    private func didMove(_ moved:[[String:String]],_ count:Int) {
        moving = false
        history = Array((moved + history).prefix(200))
        let paths = Set(moved.compactMap{$0["from"]})
        rows.removeAll{paths.contains($0.id)}
        selected.removeAll()
        message = t("В Корзине: ","Moved: ") + "\(moved.count)/\(count)" +
            (moved.count < count ? t(" · Проверьте доступ и повторите поиск"," · Check permissions and rescan") : "")
        if section == .quick {
            didMoveFiles = !moved.isEmpty
            if rows.isEmpty && didMoveFiles { message = t("Файлы в Корзине","Files moved to Trash") }
            if !rows.isEmpty && didMoveFiles { message += t(" · Место освободится после очистки Корзины."," · Empty Trash to reclaim space.") }
        }
        refresh()
    }
}

enum PhotosShortcut {
    static let url = URL(fileURLWithPath: "/System/Applications/Photos.app", isDirectory: true)

    @MainActor static func open() {
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            guard let error else { return }
            DispatchQueue.main.async { NSAlert(error: error).runModal() }
        }
    }
}

private struct QuickCleanup: View {
    @ObservedObject var model: StorageModel
    private var chosen: [Entry] { model.rows.filter { model.selected.contains($0.id) } }
    private var groups: [String:[Entry]] { Dictionary(grouping:model.rows,by: \.label) }

    var body: some View {
        VStack(spacing:18) {
            if model.busy || model.moving {
                Spacer()
                ProgressView()
                Text(model.moving ? t("Перемещаем файлы в Корзину…","Moving files to Trash…") :
                     t("Ищем старые временные файлы…","Looking for old temporary files…")).font(.headline)
                if !model.moving { Button(t("Остановить","Stop")) { model.reset() } }
                Spacer()
            } else if model.rows.isEmpty {
                Spacer()
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:100,height:100)
                Text(model.message.isEmpty ? t("Освободить место на Mac","Free up space on your Mac") : model.message)
                    .font(.largeTitle.bold()).multilineTextAlignment(.center)
                if model.message.isEmpty {
                    Text(t("Проверим кеш приложений и журналы старше 30 дней.\nДокументы, фото и загрузки останутся на месте.",
                           "Check app caches and logs older than 30 days.\nDocuments, photos and downloads stay untouched."))
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                if model.capacity > 0 {
                    VStack(spacing:7) {
                        ProgressView(value:Double(max(0,model.capacity-model.free)),total:Double(model.capacity))
                        Text(size(model.free) + t(" свободно из "," free of ") + size(model.capacity)).foregroundStyle(.secondary)
                    }.frame(width:310).padding(.vertical,6)
                }
                if model.didMoveFiles {
                    Button(t("Открыть Корзину","Open Trash")) { NSWorkspace.shared.open(home.appendingPathComponent(".Trash")) }
                    Text(t("Место освободится после очистки Корзины в Finder.","Empty Trash in Finder to reclaim space.")).foregroundStyle(.secondary)
                }
                Button(model.message.isEmpty ? t("Проверить Mac","Scan Mac") : t("Проверить снова","Scan again")) {model.scan()}
                    .controlSize(.large).buttonStyle(.borderedProminent)
                if model.message.isEmpty { Text(t("Без вашего подтверждения ничего не удалится.","Nothing is removed without your approval.")).font(.callout).foregroundStyle(.secondary) }
                if !model.message.isEmpty { moreSpace }
                Spacer()
            } else {
                Text(t("Найдено ","Found ") + size(model.rows.reduce(0){$0+$1.bytes})).font(.largeTitle.bold())
                Text(model.message).foregroundStyle(.secondary)
                List {
                    ForEach(groups.keys.sorted(),id:\.self) { name in
                        group(name,groups[name] ?? [])
                    }
                }.listStyle(.inset)
                moreSpace
                Divider()
                HStack {
                    Button(t("Проверить снова","Scan again")) { model.scan() }
                    Spacer()
                    Text(t("Выбрано ","Selected ") + size(chosen.reduce(0){$0+$1.bytes}))
                    Button(t("В Корзину…","Move to Trash…")) { model.confirm(chosen) }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(chosen.isEmpty)
                }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(28)
    }
    private var moreSpace: some View {
        HStack {
            Text(t("Нужно больше места?","Need more space?")).foregroundStyle(.secondary)
            Button(t("Найти большие файлы","Find large files")) {model.section = .large}.buttonStyle(.link)
            Button(t("Проверить установщики","Review installers")) {model.section = .installers}.buttonStyle(.link)
        }
    }
    private func group(_ name:String,_ entries:[Entry]) -> some View {
        let ids = Set(entries.map(\.id))
        let count = ids.intersection(model.selected).count
        return DisclosureGroup {
            ForEach(entries) { file in
                HStack {
                    Toggle(isOn:Binding(get:{model.selected.contains(file.id)},set:{ on in
                        if on {model.selected.insert(file.id)} else {model.selected.remove(file.id)}
                    })) {
                        Text((file.owner ?? "")+" · "+file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    }.toggleStyle(.checkbox).help(file.id)
                    Spacer()
                    Text(size(file.bytes)).foregroundStyle(.secondary)
                    Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }.buttonStyle(.borderless)
                }.contextMenu {
                    Button(t("Исключить файл","Exclude file")) {model.exclude(file.url)}
                }
            }
        } label: {
            HStack {
                Toggle(isOn:Binding(get:{count == ids.count},set:{ on in
                    if on {model.selected.formUnion(ids)} else {model.selected.subtract(ids)}
                })) {
                    Text(name).font(.headline)
                }.toggleStyle(.checkbox)
                Spacer()
                Text("\(count) / \(entries.count)").foregroundStyle(.secondary)
                Text(size(entries.reduce(0){$0+$1.bytes})).monospacedDigit().frame(minWidth:90,alignment:.trailing)
            }.padding(.vertical,9)
        }
    }
}

struct StorageView: View {
    @ObservedObject var model: StorageModel
    var body: some View {
        VStack(spacing:0) {
            HStack {
                if model.section != .quick {
                    Button { model.section = .quick } label: {Label(t("К очистке","Back to cleanup"),systemImage:"chevron.left")}
                }
                Spacer()
                Button(t("Клавиатура и экран","Keyboard and screen")) { model.section = .physical }
                Menu(t("Другие инструменты","More tools")) {
                    links(t("Файлы","Files"),[.large,.duplicates,.photos,.installers,.empty,.disk,.trash])
                    links(t("Программы","Apps"),[.apps,.ai,.remnants,.developer,.junk,.smart])
                    links(t("Настройки","Settings"),[.exclusions,.history,.login])
                }.fixedSize()
            }.padding(.horizontal,18).padding(.vertical,10).disabled(model.moving)
            if let section = model.section {
                Group {
                    switch section {
                    case .quick: QuickCleanup(model:model)
                    case .physical: physical
                    case .photos:
                        VStack(spacing:16) {
                            Image(systemName:"photo.on.rectangle.angled").font(.largeTitle)
                            Text(t("В «Фото» выберите «Утилиты» → «Дубликаты».","In Photos, choose Utilities → Duplicates."))
                            Button(t("Открыть Фото","Open Photos"),action:PhotosShortcut.open).buttonStyle(.borderedProminent)
                        }
                    case .exclusions: exclusions
                    case .history: history
                    case .login:
                        Button(t("Объекты входа в настройках macOS","Open Login Items in System Settings")) {
                            NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                        }
                    default: ScanResults(model:model,section:section)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).navigationTitle(section.title)
            }
        }
        .onChange(of:model.section) { section in model.reset(); storageWindow?.title = section?.title ?? SectionID.quick.title }
        .onAppear { model.refresh() }
        .frame(minWidth:720,minHeight:510)
    }
    private func links(_ title:String,_ sections:[SectionID]) -> some View {
        Section(title) {
            ForEach(sections,id:\.self) { item in Button { model.section = item } label: {Label(item.title,systemImage:item.icon)} }
        }
    }
    private var physical: some View {
        Form {
            Section(t("Физическая чистка","Physical cleaning")) {
                mode(5,"keyboard",t("Блокировка клавиатуры","Keyboard lock"))
                mode(2,"rectangle",t("Чистка трекпада","Clean trackpad"))
                mode(4,"switch.2",t("Переключить Touch Bar","Toggle Touch Bar"))
            }
            Section(t("Экран","Screen")) {
                mode(6,"circle.fill",t("Чёрный экран","Black screen"))
                mode(1,"circle",t("Белый экран","White screen"))
            }
            Section {
                mode(3,"macbook",t("Чистка всего Mac","Clean entire Mac"))
                Text(t("Для выхода нажмите Esc, удерживайте обе ⌘ три секунды или сделайте пять правых кликов за три секунды.","To exit press Esc, hold both ⌘ keys for three seconds, or right-click five times in three seconds.")).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
    private func mode(_ tag:Int,_ icon:String,_ title:String) -> some View {
        LabeledContent {
            Button(tag == 4 || tag == 5 ? t("Переключить","Toggle") : t("Начать","Start")) {
                let item = NSMenuItem(title:title,action:nil,keyEquivalent:"")
                item.tag = tag
                NSApp.sendAction(NSSelectorFromString("storageCleaning:"),to:NSApp.delegate,from:item)
            }
        } label: { Label(title,systemImage:icon) }
    }
    private var exclusions: some View {
        VStack(alignment:.leading) {
            Text(t("Не предлагать эти файлы и папки к очистке.","Exclude these files and folders from cleanup.")).padding()
            List(model.exclusions,id:\.self) { path in
                HStack {
                    Text(path).textSelection(.enabled)
                    Spacer()
                    Button(t("Вернуть в поиск","Include again")) {model.exclusions.removeAll{$0 == path}}
                }
            }
            Button(t("Добавить исключение…","Add exclusion…")) { model.chooseExclusion() }.padding()
        }
    }
    private var history: some View {
        VStack(alignment:.leading) {
            Text(t("Последние 200 перемещений на этом Mac. Пути сохраняются локально.","Last 200 moves on this Mac. Paths are stored locally.")).padding()
            List(model.history.indices,id:\.self) { index in
                let record = model.history[index]
                HStack {
                    VStack(alignment:.leading) {
                        Text(record["from"] ?? "").textSelection(.enabled)
                        Text((record["date"] ?? "")+" · "+(record["size"] ?? "")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(t("Корзина","Trash")) { NSWorkspace.shared.open(home.appendingPathComponent(".Trash")) }
                }
            }
            Button(t("Очистить историю","Clear history")) {model.history=[]}.padding()
        }
    }
}

private struct ScanResults: View {
    @ObservedObject var model: StorageModel
    let section: SectionID
    private var visible:[Entry] {
        let result = model.query.isEmpty ? model.rows : model.rows.filter { $0.id.localizedCaseInsensitiveContains(model.query) || $0.label.localizedCaseInsensitiveContains(model.query) }
        switch model.sort {
        case 1: return result.sorted{$0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending}
        case 2: return result.sorted{$0.stamp.modified < $1.stamp.modified}
        default: return result.sorted{$0.bytes > $1.bytes}
        }
    }
    private func key(_ item:Entry) -> String {
        switch section {
        case .duplicates: return item.label
        case .apps,.remnants,.ai: return item.owner ?? item.label
        case .smart,.junk: return item.label.components(separatedBy:" · ").first ?? item.label
        default: return section.title
        }
    }
    private var photos: some View {
        HStack {
            Image(systemName:"photo.on.rectangle.angled").font(.title2)
            Text(t("В «Фото» выберите «Утилиты» → «Дубликаты».","In Photos, choose Utilities → Duplicates."))
            Spacer()
            Button(t("Открыть Фото","Open Photos"),action:PhotosShortcut.open)
        }.padding()
    }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            if section == .duplicates { photos; Divider() }
            Text(section.hint).foregroundStyle(.secondary).padding()
            Divider()
            if model.busy || model.moving {
                VStack {
                    ProgressView()
                    if !model.moving { Button(t("Остановить","Stop")){model.reset()} }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if model.rows.isEmpty {
                VStack(spacing:16) {
                    Image(systemName:section.icon).font(.system(size:44)).foregroundStyle(.secondary)
                    Text(model.message.isEmpty ? t("Поиск не изменяет файлы","Scanning leaves files unchanged") : model.message).font(.headline)
                    Button(section.folderRequired ? t("Выбрать папку…","Choose folder…") : t("Сканировать","Scan")) { model.scan() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    if section == .trash { Button(t("Открыть Корзину","Open Trash")) { NSWorkspace.shared.open(home.appendingPathComponent(".Trash")) } }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else { table(visible) }
        }
        .searchable(text:$model.query,prompt:t("Поиск","Search"))
        .quickLookPreview($model.preview)
        .onChange(of:model.query) { _ in model.selected.removeAll() }
        .toolbar {
            if !model.rows.isEmpty && !model.moving {
                Picker(t("Сортировка","Sort"),selection:$model.sort) {
                    Text(t("Размер","Size")).tag(0)
                    Text(t("Имя","Name")).tag(1)
                    Text(t("Сначала старые","Oldest")).tag(2)
                }.pickerStyle(.menu)
                Button { model.scan() } label: { Label(t("Повторить поиск","Scan again"),systemImage:"arrow.clockwise") }
            }
        }
    }
    private func table(_ files:[Entry]) -> some View {
        let groups = Dictionary(grouping:files,by:key)
        let chosen = files.filter{model.selected.contains($0.id)}
        let current = chosen.count == 1 ? chosen.first : nil
        let maxSize = files.map(\.bytes).max() ?? 1
        return VStack(spacing:0) {
            if section == .smart {
                Text(t("Замок означает «Только просмотр». Сумма включает защищённые файлы.","A lock means review only. Totals include protected files.")).font(.caption).foregroundStyle(.secondary).padding(8)
            }
            if section == .disk, let url = model.location {
                HStack {
                    Button { model.scan(at:url.deletingLastPathComponent()) } label:{Image(systemName:"chevron.left")}
                        .disabled(url.deletingLastPathComponent().path == home.path)
                    Text(url.path).lineLimit(1).truncationMode(.middle)
                }.padding(8)
            }
            List(selection:$model.selected) {
                ForEach(groups.keys.sorted(),id:\.self) { title in
                    let entries = groups[title] ?? []
                    Section(title+" · "+String(entries.count)+" · "+size(entries.reduce(0){$0+$1.bytes})) {
                        ForEach(entries) { item in row(item,maxSize) }
                    }
                }
            }.listStyle(.inset)
            Divider()
            HStack {
                Text(chosen.isEmpty ? model.message : "\(chosen.count) · " + size(chosen.reduce(0){$0+$1.bytes})).font(.caption)
                Spacer()
                Button { model.preview = current?.url } label: { Image(systemName:"eye") }
                    .keyboardShortcut(.space,modifiers:[]).disabled(current == nil).help("Quick Look")
                Button("Finder") {
                    if section == .trash { NSWorkspace.shared.open(home.appendingPathComponent(".Trash")) }
                    else if let current { NSWorkspace.shared.activateFileViewerSelecting([current.url]) }
                }.disabled(current == nil && section != .trash)
                if section != .trash && section != .disk {
                    Button(t("В Корзину…","Move to Trash…"),role:.destructive) {model.confirm(chosen)}
                        .disabled(chosen.isEmpty || chosen.contains{$0.protected || (chosen.count > 1 && $0.stamp.directory && !$0.empty)})
                }
            }.padding()
        }
    }
    private func row(_ item:Entry,_ maxSize:Int64) -> some View {
        HStack {
            VStack(alignment:.leading,spacing:3) {
                Text(item.url.lastPathComponent).fontWeight(.medium)
                Text(item.label+" · "+item.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                if section == .disk { ProgressView(value:Double(item.bytes),total:Double(max(1,maxSize))) }
            }.lineLimit(1).truncationMode(.middle)
            Spacer()
            if item.protected { Image(systemName:"lock").help(t("Только просмотр","Review only")) }
            VStack(alignment:.trailing) {
                Text(item.stamp.directory && item.total == nil ? "—" : size(item.bytes)).monospacedDigit()
                Text(item.stamp.modified,style:.date).font(.caption).foregroundStyle(.secondary)
            }
            if section == .disk && item.stamp.directory {
                Button { model.scan(at:item.url) } label: { Image(systemName:"chevron.right") }.buttonStyle(.borderless)
            }
        }.padding(.vertical,4).tag(item.id).help(item.id)
        .contextMenu {
            Button("Quick Look"){model.preview = item.url}
            Button(t("Не предлагать к очистке","Exclude from cleanup")){model.exclude(item.url)}
            Button(t("Исключить родительскую папку","Exclude parent folder")){model.exclude(item.url.deletingLastPathComponent())}
        }
    }
}

@MainActor private enum StorageState { static let model = StorageModel() }
@MainActor private var storageWindow: NSWindow?
@MainActor @_cdecl("ShowStorage") public func showStorage() {
    if storageWindow == nil {
        let window = NSWindow(contentViewController:NSHostingController(rootView:StorageView(model:StorageState.model)))
        window.styleMask = [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView]
        window.title = t("Очистка диска","Disk Cleanup")
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        _ = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { _ in
            Task { @MainActor in
                if !StorageState.model.moving { StorageState.model.reset(); StorageState.model.section = .quick }
            }
        }
        window.setContentSize(NSSize(width:760,height:570))
        window.center()
        storageWindow = window
    }
    if !StorageState.model.moving { StorageState.model.section = .quick }
    StorageState.model.refresh()
    NSApp.activate(ignoringOtherApps:true)
    storageWindow?.makeKeyAndOrderFront(nil)
}

@MainActor final class AccessState: ObservableObject {
    @Published var trusted = AXIsProcessTrusted()
}

struct SetupView: View {
    @ObservedObject var access: AccessState
    private var trusted: Bool { access.trusted }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:64,height:64)
                VStack(alignment:.leading,spacing:4) {
                    Text(t("Настройка «Чистки мака»","Set up Mac Cleanup")).font(.title2.bold())
                    Text(t("После настройки снова включите нужный режим.","After setup, turn on your cleaning mode again.")).foregroundStyle(.secondary)
                }
            }
            GroupBox {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Label(t("Универсальный доступ","Accessibility"),systemImage:"keyboard").font(.headline)
                        Spacer()
                        Label(trusted ? t("Разрешён","Granted") : t("Нет доступа","Not granted"),
                              systemImage:trusted ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .foregroundStyle(trusted ? Color.green : Color.secondary)
                    }
                    Text(t("Нужен для блокировки ввода при чистке клавиатуры, экрана и трекпада. Для Touch Bar и очистки диска можно пропустить.",
                           "Required to block input while cleaning your keyboard, screen or trackpad. Optional for Touch Bar and disk cleanup."))
                    if !trusted {
                        Text(t("В настройках нажмите «+», выберите Mac Cleanup.app из «Программ» и включите доступ. Затем вернитесь сюда.",
                               "In Settings click +, select Mac Cleanup.app in Applications and enable access. Then return here."))
                        HStack {
                            Button(t("Открыть настройки","Open Settings")) { action(1) }.buttonStyle(.borderedProminent)
                            Button(t("Проверить снова","Check again")) { access.trusted = AXIsProcessTrusted() }
                        }
                        Divider()
                        Text(t("Уже включено после обновления? Сбросьте разрешение этой копии и выдайте его заново.",
                               "Already enabled after updating? Reset this app’s permission and grant it again.")).foregroundStyle(.secondary)
                        Button(t("Восстановить доступ…","Restore Access…")) { action(2) }
                    }
                }.padding(8)
            }
            Divider()
            HStack {
                Text(t("Настройки → Настройка доступа…","Settings → Set Up Access…")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(trusted ? t("Готово","Done") : t("Позже","Later")) {
                    setupWindow?.close()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal:false,vertical:true)
        .padding(24).frame(width:560)
        .onAppear { access.trusted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            access.trusted = AXIsProcessTrusted()
        }
    }
    private func action(_ tag:Int) {
        let item = NSMenuItem()
        item.tag = tag
        NSApp.sendAction(NSSelectorFromString("setupAction:"),to:NSApp.delegate,from:item)
    }
}

@MainActor private var setupWindow: NSWindow?
@MainActor @_cdecl("ShowSetup") public func showSetup() {
    if setupWindow == nil {
        let window = NSWindow(contentViewController:NSHostingController(rootView:SetupView(access:AccessState())))
        window.styleMask = [.titled,.closable]
        window.title = t("Настройка доступа","Set Up Access")
        window.isReleasedWhenClosed = false
        window.center()
        setupWindow = window
    }
    NSApp.activate(ignoringOtherApps:true)
    setupWindow?.makeKeyAndOrderFront(nil)
}
