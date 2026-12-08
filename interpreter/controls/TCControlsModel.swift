// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 thebcd69 (BCD)
// BCD Material: additional terms under GPL-3.0 section 7 apply; see LICENSE-BCD.md.
// Portions copyright 2026 sky9662: multiselect and alignment guides in the touch-control editor, from thebcd69/bcd-games pull request #69
// Modified 2026-12-03: real keyboard/mouse delivery and independent persistent layouts; no preview inputs.
import SwiftUI
import Foundation

@MainActor final class TCControlsModel: ObservableObject, BCDTouchInput, BCDTouchEditorActions, BCDTouchMenuActions {
    @Published var items: [BCDTouchItem] { didSet { refreshLayouts() } }
    @Published var selected: UUID?
    @Published var selectedIDs: Set<UUID> = []
    @Published var visible = false
    @Published var opacity = 0.7
    @Published var layoutScale = 1.0
    @Published var sensitivity = 1.0
    @Published var acceleration = 0.0
    @Published var trackpad = true
    @Published var fullScreenTrackpad = false
    @Published private(set) var virtualButtonsHeld = false
    private var virtualMouseHolds = 0
    @Published var toolbarVisible = false
    @Published var gridSnap = false
    @Published var alignmentX: CGFloat?
    @Published var alignmentY: CGFloat?
    @Published var layouts = BCDTouchLayouts()
    @Published var editing = false
    @Published var menu = false
    @Published var help = false
    @Published var cloud = false
    @Published var gameDownloads = false
    @Published var layoutSettings = false
    @Published var namingLayout = false
    @Published var newLayoutName = ""
    @Published var choosingSave = false
    @Published var pinching = false
    @Published var editorGestureGeneration = 0
    var editorScreen = CGSize(width:1024,height:768)
    private var pinchScales: [UUID:Double] = [:]
    private enum SaveIntent { case stay, finish, choose(String), empty }
    private var saveIntent = SaveIntent.stay
    @Published var error: String?
    var keyboard: (() -> Void)?
    private var dragOrigins: [UUID: CGPoint] = [:]
    private var baseline: [BCDTouchItem] = []
    private var profiles: [TCLayoutProfile] = []
    let url: URL
    lazy var layoutSync = TCLayoutSync(directory: url.deletingLastPathComponent())

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
             .appendingPathComponent("TCControls/layouts-v1.json")) {
        self.url = url
        items = Self.defaults()
        baseline = items
        layouts.activeID = TCBuiltInLayouts.primary
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let doc = try TCLayoutStore.read(url)
                items = doc.items; profiles = doc.profiles; layouts.activeID = doc.activeID
                visible = doc.visible; opacity = doc.opacity; layoutScale = doc.layoutScale
                sensitivity = doc.sensitivity; trackpad = doc.trackpad; baseline = items
                acceleration = doc.acceleration ?? 0
                fullScreenTrackpad = doc.fullScreenTrackpad ?? false; gridSnap = doc.gridSnap ?? false
            } catch {
                layouts.readOnly = true
                self.error = "The saved controls could not be read. The original file is preserved; changes cannot be saved."
            }
        }
        refreshLayouts()
        layoutSync.library = { [weak self] in TCLayoutLibrary(profiles: self?.profiles ?? []) }
        layoutSync.canApply = { [weak self] in
            guard let self else { return false }; return !self.editing && !self.layouts.readOnly
        }
        layoutSync.apply = { [weak self] incoming in
            guard let self, self.profiles != incoming.profiles else { return }
            let active = self.layouts.activeID ?? ""
            if self.profiles.first(where: { $0.id == active }) != incoming.profiles.first(where: { $0.id == active }) {
                // Preserve on-screen controls when another device edits/deletes
                // that profile. The incoming saved version is still selectable.
                self.layouts.activeID = ""
            }
            self.profiles = incoming.profiles; self.persist()
            if self.error != nil { throw TCLayoutSyncStore.Invalid.coordination }
        }
        layoutSync.restore()
    }

    static func defaults() -> [BCDTouchItem] {
        TCBuiltInLayouts.items(TCBuiltInLayouts.primary)!
    }
    var editorState: BCDTouchEditorState {
        BCDTouchEditorState(items: items, selected: selected, selectedIDs: selectedIDs, layoutScale: layoutScale,
            layouts: layouts, opacity: opacity, opacityRange: 0.15...1, playSize: layoutScale,
            padLinks: [], changed: items != baseline, gridSnap: gridSnap)
    }
    var menuState: BCDTouchMenuState {
        BCDTouchMenuState(visible: visible, layouts: layouts, opacity: opacity, opacityRange: 0.15...1, layoutScale: layoutScale)
    }
    func send(_ event: BCDTouchEvent) {
        switch event {
        case .key(let key, let down): TCControlKey(key, down ? 1 : 0)
        case .mouse(let flags):
            if flags & (BCDTouchEvent.leftDown|BCDTouchEvent.rightDown|BCDTouchEvent.middleDown) != 0 { virtualMouseHolds += 1 }
            if flags & (BCDTouchEvent.leftUp|BCDTouchEvent.rightUp|BCDTouchEvent.middleUp) != 0 { virtualMouseHolds=max(0,virtualMouseHolds-1) }
            virtualButtonsHeld=virtualMouseHolds>0
            // Release any trackpad-generated hold before posting this key's
            // own edge, otherwise reference counting defers its up until lift.
            NotificationCenter.default.post(name:TCVirtualMouseButtonsChanged,object:nil,userInfo:["held":virtualButtonsHeld])
            if flags & 2 != 0 { TCControlMouse(0, 1) }
            if flags & 4 != 0 { TCControlMouse(0, 0) }
            if flags & 8 != 0 { TCControlMouse(1, 1) }
            if flags & 16 != 0 { TCControlMouse(1, 0) }
            if flags & 32 != 0 { TCControlMouse(2, 1) }
            if flags & 64 != 0 { TCControlMouse(2, 0) }
        case .toggleKeyboard: keyboard?()
        }
    }
    func padSurface(control: UUID, name: String, changed: @escaping (CGSize, Bool) -> Void) -> AnyView { AnyView(EmptyView()) }

    func select(_ id: UUID?) {
        guard !pinching else { return }
        selected = id
        selectedIDs = id.map { [$0] } ?? []
    }
    func selectMany(_ ids: Set<UUID>) {
        guard !pinching else { return }
        selectedIDs = ids.intersection(Set(items.map(\.id)))
        selected = selectedIDs.count == 1 ? selectedIDs.first : nil
    }
    func beginDrag(_ id: UUID) {
        guard !pinching else { return }
        if !(selectedIDs.count > 1 && selectedIDs.contains(id)) { select(id) }
        guard items.first(where: { $0.id == id })?.locked != true else { dragOrigins = [:]; return }
        dragOrigins = Dictionary(uniqueKeysWithValues: items.filter {
            selectedIDs.contains($0.id) && !$0.locked
        }.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
    }
    func drag(_ id: UUID, delta: CGSize, screen: CGSize) {
        guard !pinching, !dragOrigins.isEmpty, screen.width > 0, screen.height > 0 else { return }
        let result = TCEditorGeometry.move(items, selected: selectedIDs, origins: dragOrigins, anchor: id,
            delta: delta, screen: screen, layoutScale: layoutScale, grid: gridSnap ? 20 : nil)
        if alignmentX != result.alignmentX { alignmentX = result.alignmentX }
        if alignmentY != result.alignmentY { alignmentY = result.alignmentY }
        if items != result.items { items = result.items }
    }
    func endDrag(_ id: UUID, moved: Bool) {
        guard !pinching else { return }
        dragOrigins = [:]; alignmentX = nil; alignmentY = nil
        if !moved { select(id) }
    }
    func move(_ id: UUID, x: Double, y: Double) { update(id) { if !$0.locked { $0.x = x; $0.y = y } } }
    func add() {
        guard items.count < 64 else { return }
        let p = BCDTouchGeometry.addPosition(count: items.count)
        let item = BCDTouchItem(id: UUID(), x: p.x, y: p.y, scale: 1, action: .mouseLeft)
        items.append(item)
        select(item.id)
    }
    func remove(_ id: UUID) {
        if items.first(where: { $0.id == id })?.locked == true { return }
        items.removeAll { $0.id == id }; select(nil)
    }
    func setAction(_ id: UUID, _ action: BCDTouchAction) { guard !action.isPad else { return }; update(id) { $0.action = action } }
    func setScale(_ id: UUID, _ scale: Double) { update(id) { if !$0.locked { $0.scale = BCDTouchGeometry.clampScale(scale) } } }
    func setGroupAverageScale(_ ids: Set<UUID>, _ average: Double) {
        let updated = TCEditorGeometry.resize(items, selected: ids, average: average)
        if items != updated { items = updated }
    }
    func setLocked(_ id: UUID, _ locked: Bool) { update(id) { $0.locked = locked } }
    func setLatch(_ id: UUID, _ on: Bool) { update(id) { $0.latch = on } }
    func bringToFront(_ id: UUID) { items = BCDTouchLayering.moved(items, id, toFront: true) }
    func sendToBack(_ id: UUID) { items = BCDTouchLayering.moved(items, id, toFront: false) }
    func setPadLink(_ id: UUID, _ name: String?) {}
    func setCustomShape(_ id: UUID, _ shape: BCDTouchCustomShape?) { update(id) { if !$0.locked { $0.customShape = shape } } }
    func setCustomText(_ id: UUID, _ text: String?) { update(id) { $0.customText = BCDTouchText.clean(text) } }

    func setOpacity(_ value: Double) { opacity = min(max(value, 0.15), 1); persist() }
    func setLayoutScale(_ value: Double) { TCControlReset(); layoutScale = min(max(value, 0.5), 2); persist() }
    func setSensitivity(_ value: Double) { sensitivity = min(max(value, 0.25), 3); persist() }
    func setAcceleration(_ value: Double) { guard value.isFinite else { return };acceleration=min(max(value,0),1);persist() }
    func setGridSnap(_ value: Bool) { gridSnap = value; if !editing { persist() } }
    @discardableResult func toggleToolbar() -> Bool {
        guard !editing, !menu, !help, !cloud, !layoutSettings, !gameDownloads else { return false }
        TCControlReset(); toolbarVisible.toggle(); return true
    }
    func setTrackpad(_ value: Bool) { TCControlReset(); trackpad = value; persist() }
    func setFullScreenTrackpad(_ value: Bool) { TCControlReset(); fullScreenTrackpad = value; persist() }
    func setVisible(_ value: Bool) { TCControlReset(); visible = value; persist() }
    func editControls() { TCControlReset(); menu = false; baseline = items; select(nil); editing = true }
    func done() {
        TCControlReset()
        if items != baseline, profiles.contains(where: { $0.id == layouts.activeID && $0.items != items }) {
            choosingSave = true; return
        }
        finishEditing(updateSaved:false)
    }
    func finishEditing(updateSaved: Bool) {
        let previous = profiles
        if updateSaved, let i = profiles.firstIndex(where:{ $0.id == layouts.activeID }) { profiles[i].items = items }
        // A failed write must keep the editor and its unsaved controls visible,
        // including when the player is not replacing a named layout.
        if !persist() { profiles = previous; refreshLayouts(); return }
        editing = false; toolbarVisible = false; select(nil); baseline = items; choosingSave = false
    }
    func revert() { TCControlReset(); items = baseline; select(nil); refreshLayouts() }
    func saveAsNewLayout() { requestLayoutName(.stay) }
    func saveNewAndFinish() { requestLayoutName(.finish) }
    private func requestLayoutName(_ intent: SaveIntent) {
        guard !layouts.readOnly, profiles.count < 32 else { error = "Remove an unused layout before saving another."; return }
        saveIntent = intent; newLayoutName = layouts.nextName; namingLayout = true
    }
    var canSaveNamedLayout: Bool {
        let name = newLayoutName.trimmingCharacters(in:.whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 80 && !layouts.entries.contains { $0.name.compare(name,options:[.caseInsensitive,.diacriticInsensitive]) == .orderedSame }
    }
    func confirmLayoutName() {
        guard canSaveNamedLayout, !layouts.readOnly, profiles.count < 32 else { return }
        let previous = profiles, active = layouts.activeID
        let id = UUID().uuidString
        profiles.append(TCLayoutProfile(id:id,name:newLayoutName.trimmingCharacters(in:.whitespacesAndNewlines),items:items))
        layouts.activeID = id
        guard persist() else { profiles = previous; layouts.activeID = active; refreshLayouts(); return }
        namingLayout = false
        switch saveIntent {
        case .stay: break
        case .finish: finishEditing(updateSaved:false)
        case .choose(let id): chooseLayout(id,keepCurrentFirst:false)
        case .empty: newLayout(keepCurrentFirst:false)
        }
    }
    func duplicate(_ ids: Set<UUID>) {
        guard editing, let result = TCEditorGeometry.duplicate(items,selected:ids,screen:editorScreen,layoutScale:layoutScale,grid:gridSnap) else { return }
        items = result.items; selectMany(result.selected)
    }
    func canDuplicate(_ ids: Set<UUID>) -> Bool { !ids.isEmpty && items.count + items.filter { ids.contains($0.id) }.count <= 64 }
    func beginPinch() {
        guard editing, !pinching else { return }
        for i in items.indices { if let point = dragOrigins[items[i].id] { items[i].x = Double(point.x); items[i].y = Double(point.y) } }
        dragOrigins = [:]; alignmentX = nil; alignmentY = nil
        pinchScales = Dictionary(uniqueKeysWithValues:items.filter { selectedIDs.contains($0.id) && !$0.locked }.map { ($0.id,$0.scale) })
        guard !pinchScales.isEmpty else { return }
        pinching = true; editorGestureGeneration += 1
    }
    func magnify(_ factor: Double) { if pinching { items = TCEditorGeometry.magnify(items,originals:pinchScales,factor:factor) } }
    func endPinch(cancelled: Bool = false) {
        if cancelled { magnify(1) }
        pinchScales = [:]; pinching = false; editorGestureGeneration += 1
    }
    func chooseLayout(_ id: String, keepCurrentFirst: Bool) {
        let next = TCBuiltInLayouts.items(id) ?? profiles.first { $0.id == id }?.items
        guard let next else { return }
        if keepCurrentFirst {
            guard !layouts.readOnly, profiles.count < 32 else {
                error = "Keep your current controls: a new layout cannot be saved. Remove an unused layout or finish editing first."; return
            }
            requestLayoutName(.choose(id)); return
        }
        TCControlReset(); items = next; layouts.activeID = id; select(nil); baseline = items; refreshLayouts(); persist()
    }
    func newLayout(keepCurrentFirst: Bool) {
        if keepCurrentFirst {
            guard !layouts.readOnly, profiles.count < 32 else {
                error = "Keep your current controls: a new layout cannot be saved. Remove an unused layout or finish editing first."; return
            }
            requestLayoutName(.empty); return
        }
        TCControlReset(); items = []; layouts.activeID = ""; select(nil); baseline = []; editing = true; refreshLayouts(); persist()
    }
    func deleteLayout(_ id: String) {
        guard !layouts.readOnly else { return }
        profiles.removeAll { $0.id == id }
        if layouts.activeID == id { chooseLayout("builtin.turing", keepCurrentFirst: false) }
        refreshLayouts(); persist()
    }
    func renameLayout(_ id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !layouts.readOnly, !trimmed.isEmpty, trimmed.count <= 80,
              let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = trimmed; refreshLayouts(); persist()
    }
    func refreshLayouts() {
        layouts.entries = [.init(id: TCBuiltInLayouts.primary, name: "Default 1 · Landscape", builtIn: true),
            .init(id: TCBuiltInLayouts.legacy, name: "Default 2 · Original", builtIn: true)] +
            profiles.map { .init(id: $0.id, name: $0.name, builtIn: false) }
        var count = 1
        while profiles.contains(where: { $0.name == "Custom Layout \(count)" }) { count += 1 }
        layouts.nextName = "Custom Layout \(count)"
        let reference = TCBuiltInLayouts.items(layouts.activeID ?? "") ?? profiles.first { $0.id == layouts.activeID }?.items
        // Built-in UUIDs are fresh; compare their meaningful fields.
        func comparable(_ a: [BCDTouchItem]) -> [BCDTouchItem] {
            a.enumerated().map { n, item in var value = item; value.id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!; return value }
        }
        layouts.unsaved = reference.map { comparable($0) != comparable(items) } ?? true
    }
    @discardableResult func persist() -> Bool {
        refreshLayouts()
        guard !layouts.readOnly else { return false }
        let doc = TCLayoutDocument(items: items, profiles: profiles, activeID: layouts.activeID ?? "",
            visible: visible, opacity: opacity, layoutScale: layoutScale, sensitivity: sensitivity, trackpad: trackpad,
            fullScreenTrackpad: fullScreenTrackpad, gridSnap: gridSnap, acceleration: acceleration)
        do { try TCLayoutStore.write(doc, to: url); error = nil; layoutSync.request(); return true }
        catch { self.error = "Controls could not be saved. Your previous configuration is preserved."; return false }
    }
    private func update(_ id: UUID, _ change: (inout BCDTouchItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i]); refreshLayouts()
    }
}
