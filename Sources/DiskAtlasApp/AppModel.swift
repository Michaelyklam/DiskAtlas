import AppKit
import DiskAtlasCore
import Foundation
import SwiftUI

public enum AppScreen: Equatable {
    case home
    case map
}

@MainActor
@Observable
public final class AppModel {
    // MARK: - Navigation & Screen
    public var screen: AppScreen = .home
    public var volumes: [VolumeInfo] = []
    public var customFolders: [CachedFolderInfo] = []
    public var hasFullDiskAccess: Bool = false

    // MARK: - Active Map State
    public var activeCache: DiskCache?
    public var activeVolume: VolumeInfo?
    public var activeSummary: VolumeSummary?
    public var currentPath: String = ""
    public var currentView: ViewResult?
    public var layout: SunburstLayout?

    // History
    public var history: [String] = []
    public var historyIndex: Int = -1

    // Hover & Selection
    public var hoveredNodeID: String?
    public var isHoveringCenter: Bool = false
    public var expandedPackages: Set<String> = []

    // Smaller objects drilldown in side list
    public var smallerObjectsPath: String?
    public var smallerObjectsChildren: [ChildEntry] = []
    public var smallerObjectsFilter: String = ""

    // Sheets & Toasts
    public var showingHiddenSpaceSheet: Bool = false
    public var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    // Scanning state
    public var scanProgress: ScanProgress = ScanProgress()
    public var isScanning: Bool = false
    private var activeScanner: DiskScanner?

    public init() {
        refreshVolumes()
    }

    // MARK: - Computed Properties

    public var canGoBack: Bool { historyIndex > 0 }
    public var canGoForward: Bool { historyIndex >= 0 && historyIndex < history.count - 1 }

    public var canGoUp: Bool {
        guard let cache = activeCache else { return false }
        return currentPath != cache.root && !currentPath.isEmpty
    }

    public var isViewingVolumeRoot: Bool {
        guard let cache = activeCache, let vol = activeVolume else { return false }
        return currentPath == cache.root && cache.root == vol.scanPath
    }

    public var hoveredSegment: SunburstSegment? {
        guard let id = hoveredNodeID else { return nil }
        return layout?.segmentByID[id]
    }

    public var activeDisplayTitle: String {
        guard let view = currentView else {
            return activeVolume?.name ?? VolumeInspector.displayPath(currentPath)
        }
        if isViewingVolumeRoot, let vol = activeVolume {
            return vol.name
        }
        let dp = view.path
        if dp == "/" { return activeVolume?.name ?? "Macintosh HD" }
        return (dp as NSString).lastPathComponent
    }

    /// Breadcrumb trail from scan root down to `currentPath`.
    public var breadcrumbs: [(label: String, resolvedPath: String)] {
        guard let cache = activeCache, !currentPath.isEmpty else { return [] }
        let root = cache.root
        let rootLabel: String
        if let vol = activeVolume, vol.scanPath == root {
            rootLabel = vol.name
        } else {
            let dp = VolumeInspector.displayPath(root)
            rootLabel = dp == "/" ? "Macintosh HD" : (dp as NSString).lastPathComponent
        }
        var items: [(String, String)] = [(rootLabel, root)]
        if currentPath != root && currentPath.hasPrefix(root == "/" ? "/" : root + "/") {
            let dropLen = root == "/" ? 1 : root.count
            let comps = currentPath.dropFirst(dropLen).split(separator: "/").map(String.init)
            var running = root == "/" ? "" : root
            for comp in comps {
                running += "/" + comp
                items.append((comp, running))
            }
        }
        return items
    }

    // MARK: - Volume Discovery

    public func refreshVolumes() {
        hasFullDiskAccess = VolumeInspector.hasFullDiskAccess()
        volumes = VolumeInspector.mountedVolumes()
        customFolders = VolumeInspector.cachedCustomFolders()
    }

    // MARK: - Opening & Navigating

    public func goHome() {
        screen = .home
        hoveredNodeID = nil
        smallerObjectsPath = nil
        refreshVolumes()
    }

    public func openVolume(_ volume: VolumeInfo) {
        activeVolume = volume
        if let cache = DiskCache(root: volume.scanPath) {
            loadCache(cache, at: volume.scanPath, resetHistory: true)
            screen = .map
            refreshSummaryAsync(for: volume.scanPath)
        } else {
            // No cache yet: open map view and immediately begin scanning
            activeCache = nil
            currentPath = volume.scanPath
            currentView = nil
            layout = nil
            history = [volume.scanPath]
            historyIndex = 0
            screen = .map
            refreshSummaryAsync(for: volume.scanPath)
            startScan(path: volume.scanPath, quick: false)
        }
    }

    public func openCachedFolder(root: String) {
        activeVolume = volumes.first { root == $0.scanPath || root.hasPrefix($0.scanPath + "/") }
        if let cache = DiskCache(root: root) {
            loadCache(cache, at: root, resetHistory: true)
            screen = .map
            refreshSummaryAsync(for: root)
        } else {
            startScan(path: root, quick: false)
        }
    }

    public func openOrScanFolder(url: URL) {
        let resolved = VolumeInspector.resolvePath(url.path)
        activeVolume = volumes.first { resolved == $0.scanPath || resolved.hasPrefix($0.scanPath + "/") }
        if let covering = DiskCache.cache(covering: resolved), covering.find(resolved) != nil {
            loadCache(covering, at: resolved, resetHistory: true)
            screen = .map
            refreshSummaryAsync(for: resolved)
        } else {
            activeCache = nil
            currentPath = resolved
            currentView = nil
            layout = nil
            history = [resolved]
            historyIndex = 0
            screen = .map
            refreshSummaryAsync(for: resolved)
            startScan(path: resolved, quick: false)
        }
    }

    public func navigateTo(_ resolvedPath: String, pushHistory: Bool = true) {
        guard let cache = activeCache else { return }
        guard cache.find(resolvedPath) != nil else { return }
        if pushHistory && resolvedPath != currentPath {
            if historyIndex >= 0 && historyIndex < history.count - 1 {
                history.removeSubrange((historyIndex + 1)..<history.count)
            }
            history.append(resolvedPath)
            historyIndex = history.count - 1
        }
        currentPath = resolvedPath
        hoveredNodeID = nil
        isHoveringCenter = false
        smallerObjectsPath = nil
        smallerObjectsFilter = ""
        rebuildViewAndLayout()
    }

    public func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        navigateTo(history[historyIndex], pushHistory: false)
    }

    public func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        navigateTo(history[historyIndex], pushHistory: false)
    }

    public func goUp() {
        guard canGoUp, let cache = activeCache else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        let target = parent.count < cache.root.count ? cache.root : parent
        navigateTo(target)
    }

    public func handleNodeClick(_ node: ViewNode) {
        switch node.kind {
        case .dir, .package:
            navigateTo(node.path)
        case .smaller, .small:
            openSmallerObjects(for: node.path)
        case .hidden, .otherVolumes, .free, .restricted:
            showingHiddenSpaceSheet = true
        case .file, .mount:
            break
        }
    }

    public func togglePackageExpansion(_ resolvedPath: String) {
        if expandedPackages.contains(resolvedPath) {
            expandedPackages.remove(resolvedPath)
        } else {
            expandedPackages.insert(resolvedPath)
        }
        rebuildViewAndLayout()
    }

    public func openSmallerObjects(for resolvedPath: String) {
        guard let cache = activeCache else { return }
        smallerObjectsPath = resolvedPath
        smallerObjectsFilter = ""
        smallerObjectsChildren = cache.directChildren(of: resolvedPath, limit: 1000) ?? []
    }

    public func closeSmallerObjects() {
        smallerObjectsPath = nil
        smallerObjectsFilter = ""
        smallerObjectsChildren = []
    }

    // MARK: - View & Layout Construction

    private func loadCache(_ cache: DiskCache, at resolvedPath: String, resetHistory: Bool) {
        activeCache = cache
        let target = cache.find(resolvedPath) != nil ? resolvedPath : cache.root
        currentPath = target
        if resetHistory {
            history = [target]
            historyIndex = 0
        }
        hoveredNodeID = nil
        smallerObjectsPath = nil
        rebuildViewAndLayout()
    }

    public func rebuildViewAndLayout() {
        guard let cache = activeCache else {
            currentView = nil
            layout = nil
            return
        }
        guard let view = cache.buildView(
            for: currentPath,
            maxDepth: DiskAtlasConstants.defaultMaxDepth,
            minRelativeSize: DiskAtlasConstants.defaultMinRelativeSize,
            expandedPackages: expandedPackages
        ) else {
            return
        }
        currentView = view

        var extras: [ViewNode] = []
        if isViewingVolumeRoot, let summary = activeSummary {
            if summary.otherVolumesBytes > 0 {
                extras.append(ViewNode(
                    id: "__other_volumes__",
                    name: "other APFS volumes",
                    path: currentPath,
                    size: summary.otherVolumesBytes,
                    kind: .otherVolumes
                ))
            }
            if let hidden = summary.hidden, hidden > 0 {
                extras.append(ViewNode(
                    id: "__hidden_space__",
                    name: "hidden space…",
                    path: currentPath,
                    size: hidden,
                    kind: .hidden
                ))
            }
        }

        layout = SunburstLayout(tree: view.tree, extraTopLevelNodes: extras)
    }

    private func refreshSummaryAsync(for resolvedPath: String) {
        Task.detached(priority: .utility) {
            let summary = VolumeInspector.summary(for: resolvedPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeSummary = summary
                if self.activeCache != nil {
                    self.rebuildViewAndLayout()
                }
            }
        }
    }

    // MARK: - Scanning

    public func startScan(path rawPath: String, quick: Bool) {
        guard !isScanning else {
            showToast("A scan is already in progress")
            return
        }
        let resolved = VolumeInspector.resolvePath(rawPath)
        isScanning = true
        scanProgress = ScanProgress(
            state: .scanning,
            root: resolved,
            displayRoot: VolumeInspector.displayPath(resolved),
            quick: quick
        )

        Task.detached(priority: .utility) { [weak self] in
            do {
                let cache = try DiskCache.performScan(
                    root: resolved,
                    quick: quick,
                    scannerRef: { scanner in
                        Task { @MainActor [weak self] in
                            self?.activeScanner = scanner
                        }
                    },
                    progress: { prog in
                        Task { @MainActor [weak self] in
                            self?.scanProgress = prog
                        }
                    }
                )

                let summary = VolumeInspector.summary(for: cache.root)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isScanning = false
                    self.activeScanner = nil
                    self.activeSummary = summary
                    self.refreshVolumes()
                    if self.screen == .map {
                        let keepPath = (cache.find(self.currentPath) != nil) ? self.currentPath : cache.root
                        self.loadCache(cache, at: keepPath, resetHistory: self.activeCache == nil || self.activeCache?.root != cache.root)
                    } else {
                        self.activeVolume = self.volumes.first { $0.scanPath == cache.root }
                        self.loadCache(cache, at: cache.root, resetHistory: true)
                        self.screen = .map
                    }
                    let msg = "Scan finished — \(DiskFormat.humanBytes(cache.size(0))) in \(DiskFormat.duration(cache.header.seconds))"
                    self.showToast(msg)
                }
            } catch DiskCacheError.scanCancelled {
                await MainActor.run { [weak self] in
                    self?.isScanning = false
                    self?.activeScanner = nil
                    self?.showToast("Scan cancelled")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isScanning = false
                    self?.activeScanner = nil
                    self?.scanProgress.state = .error
                    self?.scanProgress.error = error.localizedDescription
                    self?.showToast("Scan failed: \(error.localizedDescription)")
                }
            }
        }
    }

    public func rescanSubtree(_ resolvedPath: String) {
        guard !isScanning else {
            showToast("A scan is already in progress")
            return
        }
        guard let cache = activeCache else {
            startScan(path: resolvedPath, quick: false)
            return
        }
        if resolvedPath == cache.root {
            startScan(path: resolvedPath, quick: false)
            return
        }

        isScanning = true
        scanProgress = ScanProgress(
            state: .scanning,
            root: resolvedPath,
            displayRoot: VolumeInspector.displayPath(resolvedPath),
            quick: false
        )

        Task.detached(priority: .utility) { [weak self] in
            let start = Date()
            do {
                let updated = try cache.rescanSubtree(
                    at: resolvedPath,
                    scannerRef: { scanner in
                        Task { @MainActor [weak self] in
                            self?.activeScanner = scanner
                        }
                    },
                    progress: { prog in
                        Task { @MainActor [weak self] in
                            self?.scanProgress = prog
                        }
                    }
                )
                let summary = VolumeInspector.summary(for: updated.root)
                let elapsed = Date().timeIntervalSince(start)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isScanning = false
                    self.activeScanner = nil
                    self.activeSummary = summary
                    self.refreshVolumes()
                    let target = (updated.find(self.currentPath) != nil) ? self.currentPath : updated.root
                    self.loadCache(updated, at: target, resetHistory: false)
                    self.showToast("Updated \(VolumeInspector.displayPath(resolvedPath)) in \(DiskFormat.duration(elapsed))")
                }
            } catch DiskCacheError.scanCancelled {
                await MainActor.run { [weak self] in
                    self?.isScanning = false
                    self?.activeScanner = nil
                    self?.showToast("Rescan cancelled")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isScanning = false
                    self?.activeScanner = nil
                    self?.showToast("Rescan failed: \(error.localizedDescription)")
                }
            }
        }
    }

    public func cancelScan() {
        activeScanner?.cancel()
    }

    // MARK: - macOS System Actions

    public func chooseFolderToScan() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan Folder"
        panel.message = "Choose a folder or drive to map with DiskAtlas"
        if panel.runModal() == .OK, let url = panel.url {
            openOrScanFolder(url: url)
        }
    }

    public func revealInFinder(_ resolvedPath: String) {
        let display = VolumeInspector.displayPath(resolvedPath)
        let url = URL(fileURLWithPath: display)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func openInTerminal(_ resolvedPath: String) {
        let display = VolumeInspector.displayPath(resolvedPath)
        var isDir: ObjCBool = false
        let target: String
        if FileManager.default.fileExists(atPath: display, isDirectory: &isDir), isDir.boolValue {
            target = display
        } else {
            target = (display as NSString).deletingLastPathComponent
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", "Terminal", target]
        try? process.run()
    }

    public func ejectVolume(_ volume: VolumeInfo) {
        let url = URL(fileURLWithPath: volume.mountPath)
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            showToast("Ejected \(volume.name)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.refreshVolumes()
            }
        } catch {
            showToast("Could not eject \(volume.name): \(error.localizedDescription)")
        }
    }

    public func copyToClipboard(_ text: String, toast: String = "Copied to clipboard") {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast(toast)
    }

    public func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    public func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}

public extension AtlasColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}
