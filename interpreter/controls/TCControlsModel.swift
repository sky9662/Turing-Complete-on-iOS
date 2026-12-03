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
    @Published var trackpad = true
    @Published var fullScreenTrackpad = false
    @Published var layouts = BCDTouchLayouts()
    @Published var editing = false
    @Published var menu = false
    @Published var help = false
    @Published var cloud = false
    @Published var error: String?
    var keyboard: (() -> Void)?
    private var dragOrigins: [UUID: CGPoint] = [:]
    private var baseline: [BCDTouchItem] = []
    private var profiles: [TCLayoutProfile] = []
    let url: URL

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
             .appendingPathComponent("TCControls/layouts-v1.json")) {
        self.url = url
        items = Self.defaults()
        baseline = items
        layouts.activeID = "builtin.turing"
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let doc = try TCLayoutStore.read(url)
                items = doc.items; profiles = doc.profiles; layouts.activeID = doc.activeID
                visible = doc.visible; opacity = doc.opacity; layoutScale = doc.layoutScale
                sensitivity = doc.sensitivity; trackpad = doc.trackpad; baseline = items
                fullScreenTrackpad = doc.fullScreenTrackpad ?? false
            } catch {
                layouts.readOnly = true
                self.error = "The saved controls could not be read. The original file is preserved; changes cannot be saved."
            }
        }
        refreshLayouts()
    }

    static func defaults() -> [BCDTouchItem] {
        func key(_ action: BCDTouchAction, _ x: Double, _ y: Double, _ scale: Double = 0.8) -> BCDTouchItem {
            BCDTouchItem(id: UUID(), x: x, y: y, scale: scale, action: action)
        }
        return [
            key(.key(0x1B), 0.045, 0.10), key(.key(0x09), 0.045, 0.22),
            key(.key(0x10), 0.045, 0.65), key(.key(0x11), 0.045, 0.78),
            key(.key(0x12), 0.12, 0.78), key(.key(0x20), 0.22, 0.88),
            key(.key(0x0D), 0.93, 0.27), key(.key(0x75), 0.93, 0.40),
            key(.mouseLeft, 0.91, 0.72, 1.2), key(.mouseRight, 0.82, 0.87, 1.1),
            key(.keyboard, 0.93, 0.11), key(.keyStick(.wasd), 0.12, 0.48, 1.2)
        ]
    }
    var editorState: BCDTouchEditorState {
        BCDTouchEditorState(items: items, selected: selected, selectedIDs: selectedIDs, layoutScale: layoutScale,
            layouts: layouts, opacity: opacity, opacityRange: 0.15...1, playSize: layoutScale,
            padLinks: [], changed: items != baseline)
    }
    var menuState: BCDTouchMenuState {
        BCDTouchMenuState(visible: visible, layouts: layouts, opacity: opacity, opacityRange: 0.15...1, layoutScale: layoutScale)
    }
    func send(_ event: BCDTouchEvent) {
        switch event {
        case .key(let key, let down): TCControlKey(key, down ? 1 : 0)
        case .mouse(let flags):
            if flags & 2 != 0 { TCControlMouse(0, 1) }
            if flags & 4 != 0 { TCControlMouse(0, 0) }
            if flags & 8 != 0 { TCControlMouse(1, 1) }
            if flags & 16 != 0 { TCControlMouse(1, 0) }
        case .toggleKeyboard: keyboard?()
        }
    }
    func padSurface(control: UUID, name: String, changed: @escaping (CGSize, Bool) -> Void) -> AnyView { AnyView(EmptyView()) }

    func select(_ id: UUID?) {
        selected = id
        selectedIDs = id.map { [$0] } ?? []
    }
    func selectMany(_ ids: Set<UUID>) {
        selectedIDs = ids.intersection(Set(items.map(\.id)))
        selected = selectedIDs.count == 1 ? selectedIDs.first : nil
    }
    func beginDrag(_ id: UUID) {
        if !(selectedIDs.count > 1 && selectedIDs.contains(id)) { select(id) }
        guard items.first(where: { $0.id == id })?.locked != true else { dragOrigins = [:]; return }
        dragOrigins = Dictionary(uniqueKeysWithValues: items.filter {
            selectedIDs.contains($0.id) && !$0.locked
        }.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
    }
    func drag(_ id: UUID, delta: CGSize, screen: CGSize) {
        guard !dragOrigins.isEmpty, screen.width > 0, screen.height > 0 else { return }
        var minX = -Double.infinity, maxX = Double.infinity
        var minY = -Double.infinity, maxY = Double.infinity
        for p in dragOrigins.values {
            minX = max(minX, BCDTouchGeometry.placeRange.lowerBound - Double(p.x))
            maxX = min(maxX, BCDTouchGeometry.placeRange.upperBound - Double(p.x))
            minY = max(minY, BCDTouchGeometry.placeRange.lowerBound - Double(p.y))
            maxY = min(maxY, BCDTouchGeometry.placeRange.upperBound - Double(p.y))
        }
        let dx = min(max(Double(delta.width / screen.width), minX), maxX)
        let dy = min(max(Double(delta.height / screen.height), minY), maxY)
        for i in items.indices {
            guard let p = dragOrigins[items[i].id] else { continue }
            items[i].x = Double(p.x) + dx
            items[i].y = Double(p.y) + dy
        }
    }
    func endDrag(_ id: UUID, moved: Bool) {
        dragOrigins = [:]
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
        let chosen = items.filter { ids.contains($0.id) && !$0.locked }
        guard !chosen.isEmpty else { return }
        let current = chosen.map(\.scale).reduce(0, +) / Double(chosen.count)
        guard current > 0 else { return }
        for i in items.indices where ids.contains(items[i].id) && !items[i].locked {
            items[i].scale = BCDTouchGeometry.clampScale(items[i].scale * average / current)
        }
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
    func setTrackpad(_ value: Bool) { TCControlReset(); trackpad = value; persist() }
    func setFullScreenTrackpad(_ value: Bool) { TCControlReset(); fullScreenTrackpad = value; persist() }
    func setVisible(_ value: Bool) { TCControlReset(); visible = value; persist() }
    func editControls() { TCControlReset(); menu = false; baseline = items; select(nil); editing = true }
    func done() {
        TCControlReset()
        if let i = profiles.firstIndex(where: { $0.id == layouts.activeID }) { profiles[i].items = items }
        editing = false; select(nil); persist()
    }
    func revert() { TCControlReset(); items = baseline; select(nil); refreshLayouts() }
    func saveAsNewLayout() {
        guard !layouts.readOnly, profiles.count < 32 else { return }
        let id = UUID().uuidString
        profiles.append(TCLayoutProfile(id: id, name: layouts.nextName, items: items))
        layouts.activeID = id; refreshLayouts(); persist()
    }
    func chooseLayout(_ id: String, keepCurrentFirst: Bool) {
        let next = id == "builtin.turing" ? Self.defaults() : profiles.first { $0.id == id }?.items
        guard let next else { return }
        if keepCurrentFirst { saveAsNewLayout() }
        TCControlReset(); items = next; layouts.activeID = id; select(nil); baseline = items; refreshLayouts(); persist()
    }
    func newLayout(keepCurrentFirst: Bool) {
        if keepCurrentFirst { saveAsNewLayout() }
        TCControlReset(); items = []; layouts.activeID = ""; select(nil); baseline = []; editing = true; refreshLayouts(); persist()
    }
    func deleteLayout(_ id: String) {
        guard !layouts.readOnly else { return }
        profiles.removeAll { $0.id == id }
        if layouts.activeID == id { chooseLayout("builtin.turing", keepCurrentFirst: false) }
        refreshLayouts(); persist()
    }
    func refreshLayouts() {
        layouts.entries = [.init(id: "builtin.turing", name: "Turing Complete", builtIn: true)] +
            profiles.map { .init(id: $0.id, name: $0.name, builtIn: false) }
        var count = 1
        while profiles.contains(where: { $0.name == "Custom Layout \(count)" }) { count += 1 }
        layouts.nextName = "Custom Layout \(count)"
        let reference = layouts.activeID == "builtin.turing" ? Self.defaults() : profiles.first { $0.id == layouts.activeID }?.items
        // Built-in UUIDs are fresh; compare their meaningful fields.
        func comparable(_ a: [BCDTouchItem]) -> [BCDTouchItem] {
            a.enumerated().map { n, item in var value = item; value.id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!; return value }
        }
        layouts.unsaved = reference.map { comparable($0) != comparable(items) } ?? true
    }
    func persist() {
        refreshLayouts()
        guard !layouts.readOnly else { return }
        let doc = TCLayoutDocument(items: items, profiles: profiles, activeID: layouts.activeID ?? "",
            visible: visible, opacity: opacity, layoutScale: layoutScale, sensitivity: sensitivity, trackpad: trackpad,
            fullScreenTrackpad: fullScreenTrackpad)
        do { try TCLayoutStore.write(doc, to: url); error = nil }
        catch { self.error = "Controls could not be saved. Your previous configuration is preserved." }
    }
    private func update(_ id: UUID, _ change: (inout BCDTouchItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i]); refreshLayouts()
    }
}
