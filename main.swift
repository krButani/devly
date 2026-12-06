import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Theme (dark, code-editor look)

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}
extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                  green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum Theme {
    static let bg = Color(hex: 0x1E1E1E)
    static let tabBar = Color(hex: 0x252526)
    static let border = Color(hex: 0x3C3C3C)
    static let accent = Color(hex: 0x007ACC)
    static let tabText = Color(hex: 0x969696)
    static let tabTextActive = Color(hex: 0xFFFFFF)
    static let nsText = NSColor(hex: 0xD4D4D4)
    static let nsCaret = NSColor(hex: 0xAEAFAD)
    static let nsSelection = NSColor(hex: 0x264F78)
    static let nsBg = NSColor(hex: 0x1E1E1E)
}

// MARK: - Model

struct Note: Identifiable, Equatable {
    var id = UUID()
    var name: String        // file name without ".txt"
    var text: String
}

struct OrderFile: Codable {
    var order: [String]
    var selected: String?
    var closed: [String]?
}

/// Every note is its own  <name>.txt  file inside `folder`.
final class NotesModel: ObservableObject {
    @Published var notes: [Note] = []
    @Published var selected: UUID?
    @Published var renamingID: UUID?
    @Published var closedNames: [String] = []     // closed tabs: file stays in the folder, just not shown
    @Published var folder: URL
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var fontSize: CGFloat = NotesModel.loadFontSize()
    @Published var isBig: Bool = (UserDefaults.standard.object(forKey: "bigSize") as? Bool) ?? true
    var onSizeChange: (() -> Void)?
    @Published var pinned: Bool = (UserDefaults.standard.object(forKey: "pinned") as? Bool) ?? true
    var onPinChange: (() -> Void)?
    var onHide: (() -> Void)?

    var draggingID: UUID?            // tab currently being dragged
    private var dirty = Set<UUID>()
    private var saveWork: DispatchWorkItem?
    private let orderName = ".stickybar-order.json"
    private let defaultsKey = "storageFolder"
    private let fm = FileManager.default

    init() {
        if let p = UserDefaults.standard.string(forKey: defaultsKey) {
            folder = URL(fileURLWithPath: p, isDirectory: true)
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let newDir = docs.appendingPathComponent("devly-notes", isDirectory: true)
            // carry over notes from earlier default folder names
            if !FileManager.default.fileExists(atPath: newDir.path) {
                for old in ["krButani-Notes", "StickyBar"] {
                    let oldDir = docs.appendingPathComponent(old, isDirectory: true)
                    if FileManager.default.fileExists(atPath: oldDir.path) {
                        try? FileManager.default.moveItem(at: oldDir, to: newDir)
                        break
                    }
                }
            }
            folder = newDir
        }
        load()
    }

    func togglePin() {
        pinned.toggle()
        UserDefaults.standard.set(pinned, forKey: "pinned")     // remembered
        onPinChange?()
    }

    func toggleSize() {
        isBig.toggle()
        UserDefaults.standard.set(isBig, forKey: "bigSize")     // remembered
        onSizeChange?()
    }

    static func loadFontSize() -> CGFloat {
        let v = UserDefaults.standard.double(forKey: "fontSize")
        return v >= 8 ? CGFloat(v) : 13
    }

    func setFontSize(_ v: CGFloat) {
        fontSize = min(40, max(8, v))
        UserDefaults.standard.set(Double(fontSize), forKey: "fontSize")   // remembered next launch
    }

    private func fileURL(_ name: String) -> URL { folder.appendingPathComponent(name + ".txt") }

    // MARK: load / reload

    func load() {
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "txt" }
        var byName: [String: URL] = [:]
        for f in files { byName[f.deletingPathExtension().lastPathComponent] = f }

        var order: [String] = []
        var selName: String?
        var closed: [String] = []
        if let d = try? Data(contentsOf: folder.appendingPathComponent(orderName)),
           let o = try? JSONDecoder().decode(OrderFile.self, from: d) {
            order = o.order
            selName = o.selected
            closed = o.closed ?? []
        }
        closedNames = closed.filter { byName[$0] != nil }
        var names = order.filter { byName[$0] != nil && !closedNames.contains($0) }
        let rest = byName.keys.filter { !names.contains($0) && !closedNames.contains($0) }.sorted()
        names.append(contentsOf: rest)

        let previousSelectedName = notes.first(where: { $0.id == selected })?.name
        var result: [Note] = []
        for n in names {
            let text = (try? String(contentsOf: byName[n]!, encoding: .utf8)) ?? ""
            let old = notes.first(where: { $0.name == n })
            result.append(Note(id: old?.id ?? UUID(), name: n, text: text))
        }
        if result.isEmpty {
            var nm = "Untitled"
            var k = 2
            while byName[nm] != nil { nm = "Untitled \(k)"; k += 1 }
            let n = Note(name: nm, text: "")
            result = [n]
            dirty.insert(n.id)
        }
        notes = result
        let wanted = previousSelectedName ?? selName
        selected = (notes.first(where: { $0.name == wanted }) ?? notes[0]).id
        if !dirty.isEmpty { scheduleSave() }
    }

    /// Re-read the folder (picks up edits / new .txt files made outside the app).
    func reload() {
        saveNow()
        load()
    }

    // MARK: saving

    func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func saveNow() {
        saveWork?.cancel()
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in notes where dirty.contains(n.id) {
            try? n.text.write(to: fileURL(n.name), atomically: true, encoding: .utf8)
        }
        dirty.removeAll()
        saveOrder()
    }

    private func saveOrder() {
        let o = OrderFile(order: notes.map { $0.name },
                          selected: notes.first(where: { $0.id == selected })?.name,
                          closed: closedNames)
        if let d = try? JSONEncoder().encode(o) {
            try? d.write(to: folder.appendingPathComponent(orderName), options: .atomic)
        }
    }

    func binding(for id: UUID) -> Binding<String> {
        Binding(
            get: { self.notes.first(where: { $0.id == id })?.text ?? "" },
            set: { v in
                if let i = self.notes.firstIndex(where: { $0.id == id }), self.notes[i].text != v {
                    self.notes[i].text = v
                    self.dirty.insert(id)
                    self.scheduleSave()
                }
            })
    }

    // MARK: tabs

    func select(_ id: UUID) {
        selected = id
        scheduleSave()
    }

    private func uniqueName(_ base: String, excluding: UUID? = nil) -> String {
        var name = base
        var i = 2
        while notes.contains(where: { $0.name.lowercased() == name.lowercased() && $0.id != excluding })
                || closedNames.contains(where: { $0.lowercased() == name.lowercased() }) {
            name = "\(base) \(i)"
            i += 1
        }
        return name
    }

    func add() {
        let n = Note(name: uniqueName("Untitled"), text: "")
        notes.append(n)
        selected = n.id
        dirty.insert(n.id)
        scheduleSave()
    }

    func rename(_ id: UUID, to raw: String) {
        renamingID = nil
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        var base = raw.replacingOccurrences(of: "/", with: "-")
                      .replacingOccurrences(of: ":", with: "-")
                      .trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasPrefix(".") { base.removeFirst() }
        if base.isEmpty || base == notes[i].name { return }
        let name = uniqueName(base, excluding: id)
        saveNow()
        let old = fileURL(notes[i].name)
        let new = fileURL(name)
        do {
            if old.path.lowercased() == new.path.lowercased() {   // case-only rename
                let tmp = folder.appendingPathComponent(UUID().uuidString + ".tmp")
                try fm.moveItem(at: old, to: tmp)
                try fm.moveItem(at: tmp, to: new)
            } else {
                try fm.moveItem(at: old, to: new)
            }
        } catch {
            NSSound.beep()
            return
        }
        notes[i].name = name
        saveOrder()
    }

    /// Close = hide the tab only (file stays in the folder and can be reopened).
    /// An empty note is moved to the Trash instead.
    func closeTab(_ id: UUID) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        saveNow()
        if notes[i].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // empty note: nothing to keep, so send its file to the Trash
            try? fm.trashItem(at: fileURL(notes[i].name), resultingItemURL: nil)
        } else {
            closedNames.append(notes[i].name)
        }
        notes.remove(at: i)
        dirty.remove(id)
        if notes.isEmpty {
            let n = Note(name: uniqueName("Untitled"), text: "")
            notes = [n]
            dirty.insert(n.id)
        }
        if selected == id { selected = notes[min(i, notes.count - 1)].id }
        saveNow()
    }

    func reopenClosed(_ name: String) {
        closedNames.removeAll { $0 == name }
        saveNow()
        load()
        if let n = notes.first(where: { $0.name == name }) { select(n.id) }
    }

    func confirmDelete(_ id: UUID) {
        guard let n = notes.first(where: { $0.id == id }) else { return }
        if !n.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let a = NSAlert()
            a.messageText = "Delete “\(n.name)”?"
            a.informativeText = "The file will be moved to the Trash. Any original file you opened stays untouched."
            a.addButton(withTitle: "Delete")
            a.addButton(withTitle: "Cancel")
            if a.runModal() != .alertFirstButtonReturn { return }
        }
        delete(id)
    }

    private func delete(_ id: UUID) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        saveNow()
        try? fm.trashItem(at: fileURL(notes[i].name), resultingItemURL: nil)
        notes.remove(at: i)
        dirty.remove(id)
        if notes.isEmpty {
            let n = Note(name: uniqueName("Untitled"), text: "")
            notes = [n]
            dirty.insert(n.id)
        }
        if selected == id { selected = notes[min(i, notes.count - 1)].id }
        saveNow()
    }

    // MARK: open outside files (a COPY is stored in the main folder; the original is never touched)

    func openExternal() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.prompt = "Open"
        p.message = "Choose text files. A copy is added to your notes folder as a new tab."
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK else { return }

        var failed: [String] = []
        var lastID: UUID?
        for u in p.urls {
            // already one of our own notes? just switch to it
            if let existing = notes.first(where: { fileURL($0.name).standardizedFileURL.path == u.standardizedFileURL.path }) {
                lastID = existing.id
                continue
            }
            if u.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path,
               u.pathExtension.lowercased() == "txt" {
                let nm = u.deletingPathExtension().lastPathComponent
                if closedNames.contains(nm) {
                    reopenClosed(nm)
                    lastID = notes.first(where: { $0.name == nm })?.id
                    continue
                }
            }
            let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            var enc = String.Encoding.utf8
            guard size < 5_000_000, let text = try? String(contentsOf: u, usedEncoding: &enc) else {
                failed.append(u.lastPathComponent)
                continue
            }
            var base = u.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            while base.hasPrefix(".") { base.removeFirst() }
            if base.isEmpty { base = "Untitled" }
            let n = Note(name: uniqueName(base), text: text)
            notes.append(n)
            dirty.insert(n.id)
            lastID = n.id
        }
        if let id = lastID { selected = id }
        saveNow()

        if !failed.isEmpty {
            let a = NSAlert()
            a.messageText = "Could not open some files"
            a.informativeText = failed.joined(separator: "\n") + "\n\nOnly plain-text files under 5 MB can be opened."
            a.runModal()
        }
    }

    // MARK: storage folder

    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.allowsMultipleSelection = false
        p.prompt = "Use This Folder"
        p.message = "Choose where your .txt notes are stored. Existing .txt files open as tabs."
        p.directoryURL = folder
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { changeFolder(u) }
    }

    private func changeFolder(_ url: URL) {
        saveNow()
        let hasTxt = ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
            .contains { $0.pathExtension.lowercased() == "txt" }
        let current = notes
        folder = url
        UserDefaults.standard.set(url.path, forKey: defaultsKey)
        if hasTxt {
            // folder already has notes -> open them as tabs
            notes = []
            selected = nil
            load()
        } else {
            // empty folder -> copy current notes into it
            closedNames = []
            for n in current { dirty.insert(n.id) }
            saveNow()
        }
    }
}

// MARK: - Editor (NSTextView: native scrolling and Cmd+Z / Cmd+Shift+Z)

struct EditorView: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat

    static func style(_ tv: NSTextView, size: CGFloat) {
        let font = NSFont(name: "Menlo", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        tv.font = font
        tv.textColor = Theme.nsText
        tv.typingAttributes = [.font: font, .foregroundColor: Theme.nsText]
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.allowsUndo = true
        tv.isRichText = false
        tv.drawsBackground = false
        scroll.drawsBackground = false
        scroll.scrollerKnobStyle = .light
        tv.insertionPointColor = Theme.nsCaret
        tv.selectedTextAttributes = [.backgroundColor: Theme.nsSelection]
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.string = text
        EditorView.style(tv, size: fontSize)
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let tv = scroll.documentView as! NSTextView
        if tv.string != text {
            let sel = tv.selectedRange()
            tv.string = text
            EditorView.style(tv, size: fontSize)
            let loc = min(sel.location, (text as NSString).length)
            tv.setSelectedRange(NSRange(location: loc, length: 0))
        }
        if abs((tv.font?.pointSize ?? 0) - fontSize) > 0.1 {
            EditorView.style(tv, size: fontSize)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EditorView
        init(_ p: EditorView) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

// MARK: - Inline tab rename field

struct RenameField: NSViewRepresentable {
    let initial: String
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField(string: initial)
        f.delegate = context.coordinator
        f.font = NSFont.systemFont(ofSize: 12)
        f.textColor = .white
        f.drawsBackground = true
        f.backgroundColor = NSColor(hex: 0x3C3C3C)
        f.isBordered = false
        f.focusRingType = .none
        DispatchQueue.main.async {
            f.window?.makeFirstResponder(f)
            f.currentEditor()?.selectAll(nil)
        }
        return f
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let parent: RenameField
        var finished = false
        init(_ p: RenameField) { parent = p }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) {
                finished = true
                parent.onCommit(control.stringValue)
                return true
            }
            if sel == #selector(NSResponder.cancelOperation(_:)) {
                finished = true
                parent.onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            if finished { return }
            finished = true
            if let f = obj.object as? NSTextField { parent.onCommit(f.stringValue) }
        }
    }
}

// MARK: - Drag to reorder tabs

struct TabDropDelegate: DropDelegate {
    let target: UUID
    let model: NotesModel

    func dropEntered(info: DropInfo) {
        guard let from = model.draggingID, from != target,
              let fi = model.notes.firstIndex(where: { $0.id == from }),
              let ti = model.notes.firstIndex(where: { $0.id == target }) else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            model.notes.move(fromOffsets: IndexSet(integer: fi), toOffset: ti > fi ? ti + 1 : ti)
        }
        model.scheduleSave()          // order is remembered in the folder
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        model.draggingID = nil
        model.scheduleSave()
        return true
    }
}

// MARK: - UI

struct ContentView: View {
    @ObservedObject var model: NotesModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 1) {
                            ForEach(model.notes) { note in
                                tab(note)
                            }
                        }
                    }
                    .onChange(of: model.selected) { id in
                        if let id = id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                    }
                }
                notesListMenu
                Button { model.add() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.tabText)
                        .frame(width: 28, height: 30)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("t", modifiers: .command)
                .help("New note (⌘T)")

                Button { model.togglePin() } label: {
                    Image(systemName: model.pinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(model.pinned ? Theme.tabTextActive : Theme.tabText)
                        .frame(width: 28, height: 30)
                }
                .buttonStyle(.plain)
                .help(model.pinned ? "Pinned: stays open until you click the menu bar icon" : "Pin open")

                Button { model.toggleSize() } label: {
                    Image(systemName: model.isBig
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.tabText)
                        .frame(width: 28, height: 30)
                }
                .buttonStyle(.plain)
                .help(model.isBig ? "Switch to small window" : "Switch to big window")

                settingsMenu

                Button { model.onHide?() } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(Theme.tabText)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .help("Close window (app keeps running in the menu bar)")
            }
            .frame(height: 30)
            .background(Theme.tabBar)

            Theme.border.frame(height: 1)

            if let id = model.selected, model.notes.contains(where: { $0.id == id }) {
                EditorView(text: model.binding(for: id), fontSize: model.fontSize)
                    .id(id)
            } else {
                Spacer()
            }

            statusBar
        }
        .background(
            Button("") {
                if let id = model.selected { model.closeTab(id) }
            }
            .keyboardShortcut("w", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        )
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    /// Dropdown with every note, so you can jump to any tab even with 20+ notes.
    var notesListMenu: some View {
        Menu {
            ForEach(model.notes) { note in
                Button {
                    model.select(note.id)
                } label: {
                    if note.id == model.selected {
                        Label(note.name, systemImage: "checkmark")
                    } else {
                        Text(note.name)
                    }
                }
            }
            if !model.closedNames.isEmpty {
                Divider()
                Menu("Closed notes") {
                    ForEach(model.closedNames, id: \.self) { n in
                        Button(n) { model.reopenClosed(n) }
                    }
                }
            }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 12))
                .foregroundColor(Theme.tabText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 30, height: 30)
        .help("All notes")
    }

    var settingsMenu: some View {
        Menu {
            Toggle("Launch at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { v in
                    do {
                        if v { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                        model.launchAtLogin = v
                    } catch { NSSound.beep() }
                }))
            Divider()
            Button("Open Text File…") { model.openExternal() }
            Menu("Reopen Closed Note") {
                ForEach(model.closedNames, id: \.self) { n in
                    Button(n) { model.reopenClosed(n) }
                }
            }
            .disabled(model.closedNames.isEmpty)
            Divider()
            Button("Choose Storage Folder…") { model.chooseFolder() }
            Button("Show Folder in Finder") { NSWorkspace.shared.open(model.folder) }
            Button("Reload Folder") { model.reload() }
            Divider()
            Button("Quit Devly") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 12))
                .foregroundColor(Theme.tabText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 30, height: 30)
    }

    var statusBar: some View {
        let chars = model.notes.first(where: { $0.id == model.selected })?.text.count ?? 0
        let path = (model.folder.path as NSString).abbreviatingWithTildeInPath
        return HStack {
            Image(systemName: "folder").font(.system(size: 10))
            Text(path).lineLimit(1).truncationMode(.head)
            Spacer()
            Text("\(Int(model.fontSize)) pt  ·  \(chars) chars")
        }
        .font(.system(size: 11))
        .foregroundColor(.white)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Theme.accent)
    }

    @ViewBuilder
    func tab(_ note: Note) -> some View {
        let isSel = note.id == model.selected
        HStack(spacing: 6) {
            Image(systemName: "doc.text")
                .font(.system(size: 10))
            if model.renamingID == note.id {
                RenameField(initial: note.name,
                            onCommit: { model.rename(note.id, to: $0) },
                            onCancel: { model.renamingID = nil })
                    .frame(width: 110, height: 18)
            } else {
                Text(note.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .frame(maxWidth: 140)
            }
            if model.renamingID != note.id {
                Button { model.closeTab(note.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isSel ? 1 : 0.6)
                .help("Close tab (⌘W)")
            }
        }
        .foregroundColor(isSel ? Theme.tabTextActive : Theme.tabText)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(isSel ? Theme.bg : Theme.tabBar)
        .overlay(alignment: .top) {
            if isSel { Theme.accent.frame(height: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            model.select(note.id)
            model.renamingID = note.id
        }
        .onTapGesture { model.select(note.id) }
        .contextMenu {
            Button("Rename") {
                model.select(note.id)
                model.renamingID = note.id
            }
            Button("Close Tab") { model.closeTab(note.id) }
            Divider()
            Button("Delete Note…") { model.confirmDelete(note.id) }
        }
        .onDrag {
            model.draggingID = note.id
            return NSItemProvider(item: Data(note.id.uuidString.utf8) as NSData,
                                  typeIdentifier: UTType.data.identifier)
        }
        .onDrop(of: [UTType.data], delegate: TabDropDelegate(target: note.id, model: model))
    }
}

// MARK: - App

/// Floating, edge-resizable window that opens under the menu bar icon.
final class ResizablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var statusItem: NSStatusItem!
    var panel: ResizablePanel!
    let model = NotesModel()
    var outsideMonitor: Any?

    var isShown: Bool { panel?.isVisible ?? false }

    private var screenFrame: NSRect {
        (statusItem?.button?.window?.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    func presetSize() -> NSSize {
        let vf = screenFrame
        if model.isBig {
            return NSSize(width: min(820, max(560, vf.width * 0.55)),
                          height: min(vf.height - 20, max(520, vf.height * 0.8)))
        }
        return NSSize(width: min(440, vf.width * 0.5),
                      height: min(vf.height - 20, max(340, vf.height * 0.45)))
    }

    /// Size you last dragged the window to (remembered), else the small/big preset.
    func startSize() -> NSSize {
        let w = UserDefaults.standard.double(forKey: "panelW")
        let h = UserDefaults.standard.double(forKey: "panelH")
        let vf = screenFrame
        if w >= 320, h >= 240 {
            return NSSize(width: min(CGFloat(w), vf.width - 16), height: min(CGFloat(h), vf.height - 16))
        }
        return presetSize()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            let img = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right",
                              accessibilityDescription: "Devly")
            img?.isTemplate = true
            b.image = img
            b.target = self
            b.action = #selector(statusClicked)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let p = ResizablePanel(contentRect: NSRect(origin: .zero, size: startSize()),
                               styleMask: [.titled, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            p.standardWindowButton(b)?.isHidden = true
        }
        p.appearance = NSAppearance(named: .darkAqua)
        p.backgroundColor = Theme.nsBg
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 320, height: 240)
        p.delegate = self
        p.contentView = NSHostingView(rootView: ContentView(model: model))
        panel = p

        model.onHide = { [weak self] in self?.hidePanel() }

        // small / big button
        model.onSizeChange = { [weak self] in
            guard let self = self, self.isShown else { return }
            var f = self.panel.frame
            let top = f.maxY
            f.size = self.presetSize()
            f.origin.y = top - f.height
            let vf = self.screenFrame
            f.origin.x = max(vf.minX + 8, min(f.origin.x, vf.maxX - f.width - 8))
            self.panel.setFrame(f, display: true, animate: true)
        }

        // when not pinned: hide if the user switches to another app
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self = self, !self.model.pinned else { return }
            self.hidePanel()
        }
    }

    // remember the size you dragged to
    func windowDidResize(_ notification: Notification) {
        guard isShown, let size = panel.contentView?.frame.size else { return }
        UserDefaults.standard.set(Double(size.width), forKey: "panelW")
        UserDefaults.standard.set(Double(size.height), forKey: "panelH")
    }

    @objc func statusClicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || (e?.modifierFlags.contains(.control) ?? false) {
            if isShown { hidePanel() }
            let menu = NSMenu()
            let quit = NSMenuItem(title: "Quit Devly", action: #selector(quitApp), keyEquivalent: "q")
            quit.target = self
            menu.addItem(quit)
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            toggle()
        }
    }

    @objc func quitApp() { NSApp.terminate(nil) }

    func toggle() {
        if isShown { hidePanel() } else { showPanel() }
    }

    func showPanel() {
        guard let bw = statusItem.button?.window else { return }
        model.reload()
        panel.setContentSize(startSize())
        let vf = screenFrame
        var f = panel.frame
        let bf = bw.frame
        f.origin.x = max(vf.minX + 8, min(bf.midX - f.width / 2, vf.maxX - f.width - 8))
        f.origin.y = min(bf.minY, vf.maxY) - f.height - 6
        panel.setFrame(f, display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        // when not pinned: hide on clicks anywhere outside
        if let m = outsideMonitor { NSEvent.removeMonitor(m) }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self = self, !self.model.pinned else { return }
            self.hidePanel()
        }
    }

    func hidePanel() {
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
        panel.orderOut(nil)
        model.saveNow()
    }

    func applicationWillTerminate(_ notification: Notification) { model.saveNow() }

    // Edit menu is required so Cmd+Z / Cmd+Shift+Z / copy / paste work in a menu bar app
    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Quit Devly", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let view = NSMenu(title: "View"); viewItem.submenu = view
        let zin = NSMenuItem(title: "Zoom In", action: #selector(zoomIn), keyEquivalent: "=")      // ⌘+
        zin.target = self
        let zin2 = NSMenuItem(title: "Zoom In ", action: #selector(zoomIn), keyEquivalent: "+")    // ⌘⇧=
        zin2.target = self
        let zout = NSMenuItem(title: "Zoom Out", action: #selector(zoomOut), keyEquivalent: "-")   // ⌘-
        zout.target = self
        let zreset = NSMenuItem(title: "Actual Size", action: #selector(zoomReset), keyEquivalent: "0")
        zreset.target = self
        view.addItem(zin); view.addItem(zin2); view.addItem(zout); view.addItem(zreset)
        NSApp.mainMenu = main
    }

    @objc func zoomIn() { model.setFontSize(model.fontSize + 1) }
    @objc func zoomOut() { model.setFontSize(model.fontSize - 1) }
    @objc func zoomReset() { model.setFontSize(13) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
