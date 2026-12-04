// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 thebcd69 (BCD) and sky9662
// BCD additional terms: see LICENSE-BCD.md.
// Group translation and nearby edge/centre snapping adapted from BCDTouchLive.swift
// at 8c784fe01359ece82158567676948628f5f41099; modified 2026-12-03 for
// independent layout items, optional grid and native geometry tests.
import Foundation
import CoreGraphics

enum TCEditorGeometry {
    struct Movement {
        var items: [BCDTouchItem]
        var alignmentX: CGFloat? = nil
        var alignmentY: CGFloat? = nil
    }
    static func move(_ items: [BCDTouchItem], selected: Set<UUID>, origins inputOrigins: [UUID: CGPoint],
                     anchor: UUID, delta: CGSize, screen: CGSize, layoutScale: Double,
                     grid: Double? = nil) -> Movement {
        let movable = Set(items.filter { selected.contains($0.id) && !$0.locked }.map(\.id))
        let origins = inputOrigins.filter { movable.contains($0.key) }
        guard !origins.isEmpty, let origin = origins[anchor], screen.width.isFinite, screen.height.isFinite,
              screen.width > 0, screen.height > 0, origins.values.allSatisfy({ $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) }),
              delta.width.isFinite, delta.height.isFinite else { return Movement(items: items) }
        var minDX = -Double.infinity, maxDX = Double.infinity
        var minDY = -Double.infinity, maxDY = Double.infinity
        for p in origins.values {
            minDX = max(minDX, BCDTouchGeometry.placeRange.lowerBound - Double(p.x))
            maxDX = min(maxDX, BCDTouchGeometry.placeRange.upperBound - Double(p.x))
            minDY = max(minDY, BCDTouchGeometry.placeRange.lowerBound - Double(p.y))
            maxDY = min(maxDY, BCDTouchGeometry.placeRange.upperBound - Double(p.y))
        }
        // Legacy layouts can span the full width/height. Preserve their spacing
        // when the group cannot fit inside the preferred 3%-97% inset.
        if minDX > maxDX {
            minDX = -origins.values.map { Double($0.x) }.min()!
            maxDX = 1 - origins.values.map { Double($0.x) }.max()!
        }
        if minDY > maxDY {
            minDY = -origins.values.map { Double($0.y) }.min()!
            maxDY = 1 - origins.values.map { Double($0.y) }.max()!
        }
        var dx = Double(delta.width / screen.width), dy = Double(delta.height / screen.height)
        if let grid, grid.isFinite, grid > 0 {
            dx = ((Double(origin.x) * Double(screen.width) + Double(delta.width)) / grid).rounded() * grid / Double(screen.width) - Double(origin.x)
            dy = ((Double(origin.y) * Double(screen.height) + Double(delta.height)) / grid).rounded() * grid / Double(screen.height) - Double(origin.y)
        }
        dx = min(max(dx, minDX), maxDX); dy = min(max(dy, minDY), maxDY)
        let x = snap(items, selected: selected, origins: origins, axisX: true, dx: dx, dy: dy,
                     bounds: minDX...maxDX, screen: screen, layoutScale: layoutScale)
        if let x { dx += x.offset }
        let y = snap(items, selected: selected, origins: origins, axisX: false, dx: dx, dy: dy,
                     bounds: minDY...maxDY, screen: screen, layoutScale: layoutScale)
        if let y { dy += y.offset }
        var updated = items
        for i in updated.indices {
            guard let p = origins[updated[i].id] else { continue }
            updated[i].x = Double(p.x) + dx; updated[i].y = Double(p.y) + dy
        }
        return Movement(items: updated, alignmentX: x?.line, alignmentY: y?.line)
    }
    private static func snap(_ items: [BCDTouchItem], selected: Set<UUID>, origins: [UUID: CGPoint],
                             axisX: Bool, dx: Double, dy: Double, bounds: ClosedRange<Double>,
                             screen: CGSize, layoutScale: Double) -> (offset: Double, line: CGFloat)? {
        let length = Double(axisX ? screen.width : screen.height)
        let crossLength = Double(axisX ? screen.height : screen.width)
        var bestDistance = 7.0
        var best: (offset: Double, line: CGFloat)?
        for m in items where origins[m.id] != nil {
            guard let origin = origins[m.id] else { continue }
            let size = BCDTouchGeometry.size(m.shape, diameter: BCDTouchGeometry.diameter(scale: m.scale, layoutScale: layoutScale))
            let center = axisX ? (Double(origin.x) + dx) * length : (Double(origin.y) + dy) * length
            let crossCenter = axisX ? (Double(origin.y) + dy) * crossLength : (Double(origin.x) + dx) * crossLength
            let half = Double(axisX ? size.width : size.height) / 2
            let crossHalf = Double(axisX ? size.height : size.width) / 2
            for target in items where !selected.contains(target.id) {
                let fixedSize = BCDTouchGeometry.size(target.shape, diameter: BCDTouchGeometry.diameter(scale: target.scale, layoutScale: layoutScale))
                let fixedCenter = (axisX ? target.x : target.y) * length
                let fixedCrossCenter = (axisX ? target.y : target.x) * crossLength
                let fixedHalf = Double(axisX ? fixedSize.width : fixedSize.height) / 2
                let fixedCrossHalf = Double(axisX ? fixedSize.height : fixedSize.width) / 2
                guard abs(crossCenter - fixedCrossCenter) - crossHalf - fixedCrossHalf <= 80 else { continue }
                for source in [center - half, center, center + half] {
                    for destination in [fixedCenter - fixedHalf, fixedCenter, fixedCenter + fixedHalf] {
                        let distance = destination - source, normalized = distance / length
                        if abs(distance) <= bestDistance, bounds.contains((axisX ? dx : dy) + normalized) {
                            bestDistance = abs(distance); best = (normalized, CGFloat(destination))
                        }
                    }
                }
            }
        }
        return best
    }
    static func resize(_ items: [BCDTouchItem], selected: Set<UUID>, average: Double) -> [BCDTouchItem] {
        let editable = items.filter { selected.contains($0.id) && !$0.locked }
        guard !editable.isEmpty, average.isFinite, average > 0 else { return items }
        let current = editable.map(\.scale).reduce(0, +) / Double(editable.count)
        guard current > 0 else { return items }
        var updated = items
        for i in updated.indices where selected.contains(updated[i].id) && !updated[i].locked {
            updated[i].scale = BCDTouchGeometry.clampScale(updated[i].scale * average / current)
        }
        return updated
    }
    static func magnify(_ items: [BCDTouchItem], originals: [UUID:Double], factor: Double) -> [BCDTouchItem] {
        guard factor.isFinite, factor > 0, !originals.isEmpty,
              originals.values.allSatisfy({ $0.isFinite && $0 > 0 }) else { return items }
        let range = BCDTouchGeometry.scaleRange
        let minimum = originals.values.map { range.lowerBound / $0 }.max()!
        let maximum = originals.values.map { range.upperBound / $0 }.min()!
        let ratio = min(max(factor,minimum),maximum)
        var result = items
        for i in result.indices where !result[i].locked {
            if let original = originals[result[i].id] { result[i].scale = original * ratio }
        }
        return result
    }
    struct Copies { let items: [BCDTouchItem]; let selected: Set<UUID> }
    static func duplicate(_ items: [BCDTouchItem], selected: Set<UUID>, screen: CGSize, layoutScale: Double, grid: Bool) -> Copies? {
        let chosen = items.filter { selected.contains($0.id) }
        guard !chosen.isEmpty, items.count + chosen.count <= 64, screen.width.isFinite, screen.height.isFinite, screen.width > 0, screen.height > 0 else { return nil }
        var ids = Set(items.map(\.id)), copied: [BCDTouchItem] = []
        for original in chosen {
            var item = original
            repeat { item.id = UUID() } while ids.contains(item.id)
            ids.insert(item.id); item.locked = false; copied.append(item)
        }
        let selected = Set(copied.map(\.id)), origins = Dictionary(uniqueKeysWithValues:copied.map { ($0.id,CGPoint(x:$0.x,y:$0.y)) })
        let dx: CGFloat = chosen.map(\.x).max()! > 0.9 ? -20 : 20
        let dy: CGFloat = chosen.map(\.y).max()! > 0.9 ? -20 : 20
        let result = move(items+copied,selected:selected,origins:origins,anchor:copied[0].id,
            delta:CGSize(width:dx,height:dy),screen:screen,layoutScale:layoutScale,grid:grid ? 20 : nil)
        return Copies(items:result.items,selected:selected)
    }
}
