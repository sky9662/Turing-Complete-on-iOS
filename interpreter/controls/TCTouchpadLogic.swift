// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation
import CoreGraphics
let TCVirtualMouseButtonsChanged=Notification.Name("TCVirtualMouseButtonsChanged")

enum TCPadEvent: Equatable {
    case move(Double, Double), scroll(Double, Double), button(Int, Bool)
}
// Finger-count changes rebase the centroid, avoiding jumps when a second finger
// lands or lifts. A cancelled gesture never clicks, and always ends its drag.
final class TCTouchpadLogic {
    var send: (TCPadEvent) -> Void
    var acceleration = 0.0
    private(set) var count = 0
    private var peak = 0
    private var last = CGPoint.zero
    private var began = 0.0
    private var travel = 0.0
    private var lastTime = 0.0
    private var externalHeld = false
    private var suppressClick = false
    private(set) var dragging = false
    init(send: @escaping (TCPadEvent) -> Void) { self.send = send }
    func update(_ points: [CGPoint], time: Double, cancelled: Bool = false) {
        if cancelled { cancel(); return }
        let next = points.count
        if next == 0 {
            if dragging { send(.button(0, false)) }
            else if !suppressClick, count > 0, travel < 8, time - began < 0.35, peak <= 2 {
                let button = peak == 2 ? 1 : 0
                send(.button(button, true)); send(.button(button, false))
            }
            count = 0; peak = 0; dragging = false; lastTime = 0; return
        }
        let center = CGPoint(x: points.map(\.x).reduce(0,+) / CGFloat(next), y: points.map(\.y).reduce(0,+) / CGFloat(next))
        if count == 0 { began = time; travel = 0; peak = next; suppressClick=externalHeld }
        if next == count {
            let dx = Double(center.x - last.x), dy = Double(center.y - last.y)
            travel += hypot(dx, dy)
            if next == 1 {
                let dt = time-lastTime
                var gain = 1.0
                if acceleration.isFinite, acceleration > 0, dt.isFinite, dt > 0, dt <= 0.1 {
                    let speed = hypot(dx,dy)/max(dt,1.0/240)
                    gain += min(acceleration,1)*min(max((speed-120)/800,0),2)
                }
                // Tap/hold thresholds above use raw finger travel. Scroll and
                // absolute touch coordinates never pass through this gain.
                send(.move(dx*gain,dy*gain))
            }
            else if next == 2 { send(.scroll(dx, dy)) }
        } else if dragging, next != 1 { send(.button(0, false)); dragging = false }
        count = next; peak = max(peak, next); last = center; lastTime = time
    }
    func longPress(time: Double) {
        guard !suppressClick, count == 1, peak == 1, travel < 8, !dragging, time - began >= 0.35 else { return }
        dragging = true; send(.button(0, true))
    }
    func cancel() {
        if dragging { send(.button(0, false)) }
        count = 0; peak = 0; dragging = false; lastTime = 0
    }
    func externalMouseButtons(held:Bool) {
        externalHeld=held
        if held {
            suppressClick=true
            if dragging { send(.button(0,false));dragging=false }
        }
        // Keep the centroid and movement alive. Suppression lasts until this
        // stroke ends, so lifting a virtual button cannot create a late click.
    }
}
