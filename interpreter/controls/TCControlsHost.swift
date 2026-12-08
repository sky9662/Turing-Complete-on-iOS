// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import SwiftUI
import UIKit
import ObjectiveC

private func tcPadRect(_ screen: CGSize, _ insets: UIEdgeInsets) -> CGRect {
    let width = min(300.0, screen.width * 0.32), height = min(150.0, screen.height * 0.22)
    return CGRect(x: (screen.width - width) / 2, y: screen.height - insets.bottom - height - 12, width: width, height: height)
}

@MainActor private struct TCControlsRoot: View {
    @ObservedObject var model: TCControlsModel
    @State private var showsGestureHint = true
    var body: some View {
        GeometryReader { geometry in
            let screen = geometry.size
            ZStack(alignment: .topLeading) {
                if model.editing && model.gridSnap {
                    Canvas { context, size in
                        var lines = Path()
                        for x in stride(from: 0.0, through: Double(size.width), by: 20) {
                            lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: size.height))
                        }
                        for y in stride(from: 0.0, through: Double(size.height), by: 20) {
                            lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        context.stroke(lines, with: .color(BCDStyle.lavender.opacity(0.18)), lineWidth: 0.5)
                    }.allowsHitTesting(false)
                }
                if model.fullScreenTrackpad && !model.editing && !model.menu && !model.help && !model.cloud {
                    // Below virtual keys and the toolbar, which keep their hit targets.
                    TCTouchpadSurface(sensitivity: model.sensitivity, acceleration: model.acceleration, externalHeld:model.virtualButtonsHeld)
                        .frame(width: screen.width, height: screen.height)
                }
                if (model.visible || model.editing) && !model.menu && !model.help {
                    BCDTouchLayer(items: model.items, screen: screen, layoutScale: model.layoutScale,
                        opacity: model.editing ? 1 : model.opacity, editing: model.editing,
                        selected: model.selected, selectedIDs: model.selectedIDs,
                        alignmentX: model.alignmentX, alignmentY: model.alignmentY, input: model, arranging: model,
                        editorGestureGeneration:model.editorGestureGeneration)
                }
                if model.visible && model.trackpad && !model.fullScreenTrackpad && !model.editing {
                    let pad = tcPadRect(screen, BCDTouchSafeArea.uiInsets())
                    ZStack {
                        RoundedRectangle(cornerRadius: 16).fill(BCDStyle.ground.opacity(model.opacity * 0.8))
                        RoundedRectangle(cornerRadius: 16).stroke(BCDStyle.lavender.opacity(model.opacity), lineWidth: 1)
                        Text("Trackpad").font(BCDStyle.label(12)).foregroundStyle(BCDStyle.textSoft).allowsHitTesting(false)
                        TCTouchpadSurface(sensitivity: model.sensitivity, acceleration: model.acceleration, externalHeld:model.virtualButtonsHeld)
                    }.frame(width: pad.width, height: pad.height).position(x: pad.midX, y: pad.midY)
                }
                if model.editing {
                    BCDTouchEditor(state: model.editorState, screen: screen, insets: BCDTouchSafeArea.insets(), actions: model)
                } else if model.toolbarVisible {
                    VStack {
                        HStack(spacing: 8) {
                            Button { model.setVisible(!model.visible) } label: { Label(model.visible ? "Hide controls" : "Controls", systemImage: "hand.draw") }
                            Button { TCControlReset(); model.menu = false; model.cloud = true } label: { Label("Steam Cloud", systemImage: "icloud") }
                            if model.visible {
                                Button { model.editControls() } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("Edit controls")
                                Button { TCControlReset(); model.menu.toggle() } label: { Image(systemName: "gearshape") }.accessibilityLabel("Control settings")
                            }
                        }.font(BCDStyle.label(14)).foregroundStyle(BCDStyle.text).padding(10)
                            .frame(width: min(screen.width - 16, model.visible ? 350 : 260))
                            .background(BCDStyle.surface.opacity(0.93), in: Capsule())
                        Spacer()
                    }.frame(maxWidth: .infinity).padding(.top, BCDTouchSafeArea.uiInsets().top + 8)
                }
                if let error = model.error, model.editing {
                    VStack { Spacer(); Text(error).font(BCDStyle.body(13)).foregroundStyle(BCDStyle.alert)
                        .padding(10).background(BCDStyle.surface,in:RoundedRectangle(cornerRadius:12)) }
                        .frame(width:screen.width,height:screen.height-18).allowsHitTesting(false)
                }
                if model.menu && !model.editing {
                    Color.black.opacity(0.18).onTapGesture { model.menu = false; model.toolbarVisible = false }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack { Text("Touch controls").font(BCDStyle.heading()); Spacer(); Button("Done") { model.menu = false; model.toolbarVisible = false } }
                            BCDTouchMenuSection(state: model.menuState, actions: model, opened: {})
                            Button("Saved layouts & iCloud") { TCControlReset(); model.layoutSettings = true }
                            Toggle("Small trackpad", isOn: Binding(get: { model.trackpad }, set: { model.setTrackpad($0) })).disabled(model.fullScreenTrackpad)
                            Toggle("Full-screen trackpad", isOn: Binding(get: { model.fullScreenTrackpad }, set: { model.setFullScreenTrackpad($0) }))
                            Text("Full-screen trackpad: swipe anywhere in the game area to move the cursor relatively. Virtual keys and menus stay available. Turn it off to restore direct touch and the small trackpad.")
                                .font(BCDStyle.body(13)).foregroundStyle(BCDStyle.textSoft)
                            BCDTouchSliderRow(title: "Pointer speed", value: model.sensitivity, range: 0.25...3,
                                text: String(format: "%.2f×", model.sensitivity), set: model.setSensitivity)
                            BCDTouchSliderRow(title: "Pointer acceleration", value: model.acceleration, range: 0...1,
                                text: model.acceleration == 0 ? "Off" : String(format:"%.0f%%",model.acceleration*100),set:model.setAcceleration)
                            Text("Slow strokes stay precise; fast strokes move farther. Applies to both trackpad modes.")
                                .font(BCDStyle.body(13)).foregroundStyle(BCDStyle.textSoft)
                            Text("One finger: move · tap: left click\nTwo fingers: scroll · tap: right click\nHold, then move: drag\nYou can also hold a mouse button while moving on the trackpad.")
                                .font(BCDStyle.body(13)).foregroundStyle(BCDStyle.textSoft)
                            Button("Help & licences") { model.help = true }
                            Button("Steam Cloud") { TCControlReset(); model.menu = false; model.cloud = true }
                            Button("Download game from Steam") { TCControlReset();model.menu=false;model.gameDownloads=true }
                            if let error = model.error { Text(error).foregroundStyle(BCDStyle.alert).font(BCDStyle.body(13)) }
                        }.foregroundStyle(BCDStyle.text).padding(18)
                    }.frame(width: min(400, screen.width - 24), height: min(600, screen.height - 110))
                        .background(BCDTouchPanelBackground()).position(x: screen.width / 2, y: screen.height / 2)
                }
                if showsGestureHint && !model.toolbarVisible && !model.editing && !model.menu && !model.cloud {
                    Text("Three-finger tap for controls")
                        .font(BCDStyle.label(13)).foregroundStyle(BCDStyle.textSoft)
                        .padding(8).background(BCDStyle.surface.opacity(0.85), in: Capsule())
                        .frame(maxWidth: .infinity).padding(.top, 12).allowsHitTesting(false)
                        .task { try? await Task.sleep(nanoseconds: 5_000_000_000); showsGestureHint = false }
                }
            }.frame(width: screen.width, height: screen.height).transaction { $0.animation = nil }
                .onAppear { model.editorScreen = screen }
                .onChange(of:screen) { _,size in model.endPinch(cancelled:true); model.editorScreen = size }
        }.ignoresSafeArea().preferredColorScheme(.dark)
        .sheet(isPresented: $model.help, onDismiss: { model.toolbarVisible = false }) { TCControlsLegal() }
        .sheet(isPresented: $model.cloud, onDismiss: { model.toolbarVisible = false }) { TCCloudView() }
        .sheet(isPresented: $model.gameDownloads, onDismiss: { TCControlReset();model.toolbarVisible=false }) { TCGameDownloadsView() }
        .sheet(isPresented: $model.layoutSettings) { TCLayoutSettings(model: model, sync: model.layoutSync) }
        .confirmationDialog("Save changes to \(model.layouts.activeName)?",isPresented:$model.choosingSave,titleVisibility:.visible) {
            Button("Update this saved layout") { model.finishEditing(updateSaved:true) }
            Button("Save as a new layout…") {
                model.choosingSave = false
                DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { model.saveNewAndFinish() }
            }
            Button("Use current controls without replacing a layout") { model.finishEditing(updateSaved:false) }
            Button("Keep editing",role:.cancel) {}
        }
        .alert("Save a new layout",isPresented:$model.namingLayout) {
            TextField("Layout name",text:$model.newLayoutName)
            Button("Save") { model.confirmLayoutName() }.disabled(!model.canSaveNamedLayout)
            Button("Cancel",role:.cancel) {}
        } message: { Text("Choose a unique name. Existing saved layouts are kept.") }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in model.layoutSync.request() }
    }
}

extension BCDTouchSafeArea {
    @MainActor static func uiInsets() -> UIEdgeInsets {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
        return window?.safeAreaInsets ?? .zero
    }
}
private struct TCControlsLegal: View {
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Includes work from BCD by thebcd69 (https://github.com/thebcd69/bcd-games)")
                    Text("Based on BCD touch controls, adapted 2026-12-03 for this game. This is an independent build. Copyright 2026 thebcd69, sky9662 and contributors. GPL-3.0-only; BCD additional terms apply.")
                    Link("Corresponding source & build instructions", destination: URL(string: "https://github.com/sky9662/macos-on-ios-build/tree/main/interpreter/controls")!)
                    ForEach(["LICENSE", "LICENSE-BCD.md", "LICENSE-EXCEPTION.md", "THIRD-PARTY-NOTICES.md", "LICENSES-LIEF.txt", "LICENSE-ImGui.txt"], id: \.self) { name in
                        DisclosureGroup(name) { Text(legal(name)).font(.system(size: 11, design: .monospaced)) }
                    }
                }.padding()
            }.navigationTitle("Controls & licences").toolbar { Button("Done") { dismiss() } }
        }
    }
    private func legal(_ name: String) -> String {
        guard let url = Bundle(for: TCControlsContainer.self).url(forResource: name, withExtension: nil), let text = try? String(contentsOf: url, encoding: .utf8) else { return "See corresponding source." }
        return text
    }
}
private struct TCTouchpadSurface: UIViewRepresentable {
    let sensitivity: Double
    let acceleration: Double
    let externalHeld: Bool
    func makeUIView(context: Context) -> TCTouchpadView { TCTouchpadView() }
    func updateUIView(_ view: TCTouchpadView, context: Context) { view.sensitivity = sensitivity;view.acceleration=acceleration;view.externalMouse(held:externalHeld) }
    static func dismantleUIView(_ view: TCTouchpadView, coordinator: ()) { view.cancel() }
}
private final class TCTouchpadView: UIView {
    var sensitivity = 1.0
    var acceleration = 0.0 { didSet { logic.acceleration=acceleration } }
    private var previousSize=CGSize.zero
    private var fingers: [ObjectIdentifier: CGPoint] = [:]
    private var generation = 0
    private lazy var logic = TCTouchpadLogic { [weak self] event in
        switch event {
        case .move(let x, let y): TCControlMove(x * (self?.sensitivity ?? 1), y * (self?.sensitivity ?? 1))
        case .scroll(let x, let y): TCControlScroll(x, y)
        case .button(let button, let down): TCControlMouse(Int32(button), down ? 1 : 0)
        }
    }
    init() {
        super.init(frame: .zero); isMultipleTouchEnabled = true; backgroundColor = .clear
        accessibilityLabel = "Relative mouse trackpad"
        NotificationCenter.default.addObserver(self, selector: #selector(cancel), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(virtualMouseChanged(_:)), name: TCVirtualMouseButtonsChanged, object:nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != previousSize { cancel();previousSize=bounds.size }
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { fingers[ObjectIdentifier(touch)] = touch.location(in: self) }
        update(); generation += 1; let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
            guard let self, self.generation == token else { return }; self.logic.longPress(time: ProcessInfo.processInfo.systemUptime)
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { fingers[ObjectIdentifier(touch)] = touch.location(in: self) }; update()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { fingers.removeValue(forKey: ObjectIdentifier(touch)) }; generation += 1; update()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancel() }
    private func update() { logic.update(Array(fingers.values), time: ProcessInfo.processInfo.systemUptime) }
    @objc func cancel() { generation += 1; fingers.removeAll(); logic.cancel() }
    func externalMouse(held:Bool) { logic.externalMouseButtons(held:held) }
    @objc private func virtualMouseChanged(_ note:Notification) { externalMouse(held:note.userInfo?["held"] as? Bool ?? false) }
}

// Direct mode passes uncovered regions to the game. Full-screen relative mode
// instead routes them to the trackpad beneath the visible controls and toolbar.
@MainActor final class TCControlsContainer: UIView, UITextFieldDelegate, UIGestureRecognizerDelegate {
    let model = TCControlsModel()
    private var host: UIHostingController<TCControlsRoot>!
    private let keyboardField = UITextField(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    init(root: UIView) {
        super.init(frame: root.bounds); backgroundColor = .clear; autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host = UIHostingController(rootView: TCControlsRoot(model: model)); host.view.backgroundColor = .clear
        var responder: UIResponder? = root
        while let current = responder, !(current is UIViewController) { responder = current.next }
        if let parent = responder as? UIViewController { parent.addChild(host); addSubview(host.view); host.didMove(toParent: parent) }
        else { addSubview(host.view) }
        host.view.frame = bounds; host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        keyboardField.delegate = self; keyboardField.alpha = 0.01; keyboardField.autocorrectionType = .no; keyboardField.spellCheckingType = .no
        keyboardField.autocapitalizationType = .none; keyboardField.text = " "; addSubview(keyboardField)
        model.keyboard = { [weak self] in
            guard let self else { return }
            TCControlReset()
            if self.keyboardField.isFirstResponder { self.keyboardField.resignFirstResponder() } else { self.keyboardField.becomeFirstResponder() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(resign), name: UIApplication.willResignActiveNotification, object: nil)
        let menuTap = UITapGestureRecognizer(target: self, action: #selector(threeFingerTap(_:)))
        menuTap.numberOfTouchesRequired = 3; menuTap.numberOfTapsRequired = 1
        menuTap.delaysTouchesBegan = false; menuTap.delaysTouchesEnded = false
        menuTap.cancelsTouchesInView = true; menuTap.delegate = self
        root.addGestureRecognizer(menuTap)
        let pinch = UIPinchGestureRecognizer(target:self,action:#selector(editorPinch(_:)))
        pinch.delegate = self; pinch.cancelsTouchesInView = true
        addGestureRecognizer(pinch)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func resign() { TCControlReset(); model.endPinch(cancelled:true); model.toolbarVisible = false; model.persist() }
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UIPinchGestureRecognizer {
            guard model.editing, model.items.contains(where:{ model.selectedIDs.contains($0.id) && !$0.locked }) else { return false }
            model.beginPinch(); return model.pinching
        }
        return !model.editing && !model.menu && !model.help && !model.cloud && !keyboardField.isFirstResponder
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // An editor-only recognizer must not delay play-mode key touches while
        // an unrelated finger remains on either trackpad surface.
        !(gestureRecognizer is UIPinchGestureRecognizer) || model.editing
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // A one-finger SwiftUI drag may have begun before the second finger
        // arrives. Let pinch recognize too; model.pinching then suppresses the
        // drag and restores its start positions before applying scale.
        if gestureRecognizer is UIPinchGestureRecognizer || otherGestureRecognizer is UIPinchGestureRecognizer { return model.editing }
        return true
    }
    @objc private func editorPinch(_ gesture: UIPinchGestureRecognizer) {
        handleEditorPinch(gesture.state, scale: Double(gesture.scale))
    }
    func handleEditorPinch(_ state: UIGestureRecognizer.State, scale: Double) {
        switch state {
        case .began: model.beginPinch()
        case .changed: model.magnify(scale)
        case .ended: model.endPinch()
        case .cancelled,.failed: model.endPinch(cancelled:true)
        default: break
        }
    }
    @objc private func threeFingerTap(_ gesture: UITapGestureRecognizer) {
        if gesture.state == .ended { model.toggleToolbar() }
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if model.editing || model.menu || model.help || model.cloud { return true }
        let width = min(bounds.width - 16, model.visible ? 350.0 : 260.0)
        if model.toolbarVisible && CGRect(x: (bounds.width - width)/2, y: BCDTouchSafeArea.uiInsets().top + 8, width: width, height: 46).contains(point) { return true }
        if model.fullScreenTrackpad { return true }
        guard model.visible else { return false }
        if model.trackpad && tcPadRect(bounds.size, BCDTouchSafeArea.uiInsets()).contains(point) { return true }
        for item in model.items.reversed() {
            let diameter = BCDTouchGeometry.diameter(scale: item.scale, layoutScale: model.layoutScale)
            let local = CGPoint(x: point.x - item.x * bounds.width, y: point.y - item.y * bounds.height)
            if BCDTouchGeometry.windowTakes(local, own: item.ownShape, diameter: diameter) { return true }
        }
        return false
    }
    func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        if string.isEmpty { TCControlKey(0x08, 1); TCControlKey(0x08, 0) }
        else if string == "\n" { TCControlKey(0x0d, 1); TCControlKey(0x0d, 0) }
        else { string.withCString { TCControlText($0) } }
        field.text = " "; return false
    }
    func textFieldShouldReturn(_ field: UITextField) -> Bool {
        TCControlKey(0x0d, 1); TCControlKey(0x0d, 0); return false
    }
}
private var tcControlsAssociation: UInt8 = 0
@MainActor private weak var tcActiveControls: TCControlsContainer?
@_cdecl("TCInstallTouchControls")
public func TCInstallTouchControls(_ opaque: UnsafeMutableRawPointer) {
    MainActor.assumeIsolated {
        let root = Unmanaged<UIView>.fromOpaque(opaque).takeUnretainedValue()
        if let view = objc_getAssociatedObject(root, &tcControlsAssociation) as? TCControlsContainer { root.bringSubviewToFront(view); return }
        let view = TCControlsContainer(root: root); view.layer.zPosition = 90002
        tcActiveControls = view
        root.addSubview(view); objc_setAssociatedObject(root, &tcControlsAssociation, view, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
}

// Fixed app-local test actions, reached only by the separately opt-in USB
// harness. These use the same editor/model/input methods as the visible UI.
@_cdecl("TCTouchControlsTestAction")
public func TCTouchControlsTestAction(_ action: Int32, _ x: Double, _ y: Double) -> Int32 {
    guard Thread.isMainThread, x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return 0 }
    return MainActor.assumeIsolated {
        if action == 27 { TCCloudModel.shared.writeTestStatus();return 1 }
        if TCCloudModel.shared.startupBlocked {
            if action == 21 { TCCloudModel.shared.compare();return 1 }
            if action == 26 { return TCCloudModel.shared.testDownload() ? 1 : 0 }
            return 0
        }
        guard let view = tcActiveControls else { return 0 }
        let model = view.model
        switch action {
        case 1: model.setVisible(true)
        case 2: model.setVisible(false)
        case 3: model.editControls()
        case 4: model.done()
        case 5: TCControlReset(); model.menu = true
        case 6:
            let index = Int((x * 63).rounded())
            guard model.editing, model.items.indices.contains(index) else { return 0 }
            model.select(model.items[index].id)
        case 7:
            guard model.editing, let id = model.selected else { return 0 }
            model.move(id, x: min(max(x, 0.03), 0.97), y: min(max(y, 0.03), 0.97))
        case 8: guard model.editing else { return 0 }; model.revert()
        case 9:
            guard model.editing else { return 0 }
            model.saveAsNewLayout(); model.confirmLayoutName()
        case 10: model.send(.key(Int32((x * 255).rounded()), down: y >= 0.5))
        case 11: TCControlMouse(x >= 0.5 ? 1 : 0, y >= 0.5 ? 1 : 0)
        case 12: TCControlMove((x - 0.5) * 400, (y - 0.5) * 400)
        case 13: TCControlScroll((x - 0.5) * 100, (y - 0.5) * 100)
        case 14:
            guard let scalar = UnicodeScalar(Int((x * 0x10ffff).rounded())) else { return 0 }
            String(scalar).withCString { TCControlText($0) }
        case 15:
            guard model.editing, let id = model.selected else { return 0 }
            model.setAction(id, .keyStick(.wasd))
        case 16:
            guard model.editing, let id = model.selected else { return 0 }
            model.setAction(id, .key(Int32((x * 255).rounded())))
        case 17:
            let index = Int((x * 63).rounded())
            guard !model.editing, model.items.indices.contains(index) else { return 0 }
            guard !model.items[index].action.isStick else { return 0 }
            BCDTouchRules.press(model.items[index].action, down: y >= 0.5).forEach(model.send)
        case 18: TCControlReset(); model.menu = false; model.cloud = true
        case 19: TCCloudModel.shared.beginQR()
        case 20: TCCloudModel.shared.cancelSignIn()
        case 21: TCCloudModel.shared.compare()
        case 22: TCWriteCloudCaptureDiagnostic()
        case 23: TCPerformanceBegin()
        case 24: TCPerformanceEnd()
        case 25: TCInputMeasurement.shared.start()
        case 26: guard TCCloudModel.shared.testDownload() else { return 0 }
        case 27: TCCloudModel.shared.writeTestStatus()
        case 38: guard TCCloudModel.shared.testContentDownload() else { return 0 }
        case 39: TCCloudModel.shared.cancelContentProbe()
        case 40: TCControlMouse(2,y >= 0.5 ? 1 : 0)
        case 41: TCControlMouseStatus()
        case 42: guard TCCloudModel.shared.testContentDownload(install:true) else { return 0 }
        case 43: TCControlReset(); model.menu = false; model.layoutSettings = y >= 0.5
        case 44: guard TCConversionProbe.start() else { return 0 }
        case 45:
            if y>=0.5 {
                guard let scene=view.window?.windowScene else { return 0 }
                TCOrientationSupport.request(scene,mode:Int((x*2).rounded()))
            } else { TCWindowGeometryWriteStatus() }
        case 46: TCImGuiWriteStatus()
        case 49: TCRenderWriteStatus()
        case 47:
            guard model.editing,
                  let pinch = view.gestureRecognizers?.first(where: { $0 is UIPinchGestureRecognizer }) as? UIPinchGestureRecognizer,
                  pinch.delegate === view else { return 0 }
            let phase = Int((x*3).rounded())
            if phase == 0 {
                guard view.gestureRecognizerShouldBegin(pinch) else { return 0 }
                view.handleEditorPinch(.began,scale:1)
            } else if phase == 1 { view.handleEditorPinch(.changed,scale:0.25+2.75*y) }
            else if phase == 2 { view.handleEditorPinch(.ended,scale:1) }
            else { view.handleEditorPinch(.cancelled,scale:1) }
        case 48:
            guard model.editing, model.canDuplicate(model.selectedIDs) else { return 0 }
            model.duplicate(model.selectedIDs)
        case 28: model.setFullScreenTrackpad(y >= 0.5)
        case 29:
            guard !TCCloudModel.shared.busy else { return 0 }
            model.cloud = false; model.menu = false; model.layoutSettings = false
        case 30:
            // Read UIKit's real routing without creating a touch or injecting input.
            view.layoutIfNeeded()
            var probes: [String: Bool] = [:]
            var gains:[String:Double]=[:]
            let pad=tcPadRect(view.bounds.size,view.safeAreaInsets)
            for (name, x, y) in [("center", 0.5, 0.4), ("right", 0.7, 0.55), ("left", 0.3, 0.3),
                                  ("small_pad",Double(pad.midX/max(view.bounds.width,1)),Double(pad.midY/max(view.bounds.height,1)))] {
                let point = CGPoint(x: view.bounds.width * x, y: view.bounds.height * y)
                let target=view.hitTest(point,with:nil) as? TCTouchpadView
                probes[name] = target != nil
                if let target { gains[name]=target.acceleration }
            }
            let status: [String: Any] = ["full_screen": model.fullScreenTrackpad, "visible": model.visible,
                "editing": model.editing, "menu": model.menu, "cloud": model.cloud, "trackpad_targets": probes,
                "toolbar_visible": model.toolbarVisible,
                "pointer_speed":model.sensitivity,"pointer_acceleration":model.acceleration,"trackpad_acceleration":gains,
                "editor_grid": model.gridSnap, "editor_selected": model.selectedIDs.count,
                "editor_pinching": model.pinching,
                "editor_selected_ids": model.selectedIDs.map { $0.uuidString }.sorted(),
                "editor_pinch_registered": view.gestureRecognizers?.contains(where: { $0 is UIPinchGestureRecognizer }) ?? false,
                "editor_pinch_delegate_matches": view.gestureRecognizers?.contains(where: { $0 is UIPinchGestureRecognizer && $0.delegate === view }) ?? false,
                "editor_items": model.items.map { ["id": $0.id.uuidString, "x": $0.x, "y": $0.y, "scale": $0.scale, "locked": $0.locked,
                    "action": String(describing:$0.action)] as [String: Any] },
                "three_finger_tap_registered": view.superview?.gestureRecognizers?.contains(where: {
                    guard let tap = $0 as? UITapGestureRecognizer else { return false }
                    return tap.numberOfTouchesRequired == 3 && tap.numberOfTapsRequired == 1
                }) ?? false]
            let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
            let data = try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys])
            try? data?.write(to: URL(fileURLWithPath: home).appendingPathComponent("Documents/TCControls-route.json"), options: .atomic)
        case 31:
            let result = y >= 0.5 ? TCAudioProbeStartCase(Int32((x * 12).rounded())) : TCAudioProbeStart()
            guard result != 0 else { return 0 }
        case 32: guard model.toggleToolbar() else { return 0 }
        case 33: guard model.editing else { return 0 }; model.setGridSnap(y >= 0.5)
        case 34:
            let a = Int((x * 63).rounded()), b = Int((y * 63).rounded())
            guard model.editing, a != b, model.items.indices.contains(a), model.items.indices.contains(b) else { return 0 }
            model.selectMany([model.items[a].id, model.items[b].id])
        case 35:
            guard model.editing, let item = model.items.first(where: { model.selectedIDs.contains($0.id) && !$0.locked }) else { return 0 }
            model.beginDrag(item.id)
            model.drag(item.id, delta: CGSize(width: (x - 0.5) * 200, height: (y - 0.5) * 200), screen: view.bounds.size)
            model.endDrag(item.id, moved: true)
        case 36:
            guard model.editing else { return 0 }
            model.setGroupAverageScale(model.selectedIDs, 0.5 + 2.5 * x)
        case 37: guard TCMemoryProbeWrite() != 0 else { return 0 }
        default: return 0
        }
        return 1
    }
}

// A bounded 60 Hz movement of this app's own virtual mouse. It never creates
// UITouch objects, presses buttons or injects system input. Used to measure the
// exact bridge used by the trackpad without paired-USB per-command latency.
@MainActor private final class TCInputMeasurement: NSObject {
    static let shared = TCInputMeasurement()
    private var link: CADisplayLink?
    private var steps = 0
    private var began = 0.0
    func start() {
        guard link == nil else { return }
        TCControlReset();TCPerformanceBegin();steps=0;began=ProcessInfo.processInfo.systemUptime
        let display=CADisplayLink(target:self,selector:#selector(tick));display.preferredFramesPerSecond=60
        link=display;display.add(to:.main,forMode:.common)
    }
    @objc private func tick() {
        if steps>=120 || ProcessInfo.processInfo.systemUptime-began>=3 {
            if steps % 2 != 0 { TCControlMove(-2,0) }
            link?.invalidate();link=nil;TCPerformanceEnd();return
        }
        TCControlMove(steps % 2 == 0 ? 2 : -2,0);steps+=1
    }
}
