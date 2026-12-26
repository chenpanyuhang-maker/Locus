import Foundation
import CoreLocation

// Compiled with -O alongside the actual engine source (no duplicated algorithm code).
@main
struct WalkReplay {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fatalError("WalkReplay FAILED: \(message)")
        }
    }

    static func near(_ value: Double, _ expected: Double, _ label: String = "", tolerance: Double = 1e-6) {
        expect(abs(value - expected) <= tolerance, "\(label): \(value) != \(expected) (tol \(tolerance))")
    }

    static func main() {
        // 1. Route geometry: duplicates, invalid coords, bounce, loop, stop, multi-segment corners
        let a = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let b = CLLocationCoordinate2D(latitude: 0, longitude: 0.001)
        expect(WalkRoute([a, a], end: .bounce) == nil, "duplicate-only route must be nil")
        expect(WalkRoute([a, .init(latitude: 95, longitude: 0)], end: .stop) == nil, "invalid coord must be nil")

        var bounce = WalkRoute([a, a, b], end: .bounce)!
        let length = bounce.length
        near(bounce.advance(length * 0.5).longitude, 0.0005, "bounce midpoint")
        _ = bounce.advance(length * 4.75)
        near(bounce.progress, length * 0.75, "bounce multi-wrap progress")
        expect(bounce.reversed, "bounce should be reversed")

        var loop = WalkRoute([a, b], end: .loop)!
        near(loop.length, 2 * length, "loop closes circuit")
        near(loop.advance(length * 2.25).longitude, 0.00025, "loop wrap")

        var stop = WalkRoute([a, b], end: .stop)!
        near(stop.advance(1000).longitude, 0.001, "stop clamps at end")
        expect(stop.finished, "stop sets finished")

        let c = CLLocationCoordinate2D(latitude: 0.001, longitude: 0.001)
        var corner = WalkRoute([a, b, c], end: .stop)!
        let mid = corner.advance(length + (corner.length - length) / 2)
        near(mid.latitude, 0.0005, "corner multi-segment lat")
        near(mid.longitude, b.longitude, "corner multi-segment lon")

        // 2. Heading filter wrap-around & spherical advance across antimeridian
        near(WalkGeo.filtered(359, 1, dt: 0.25), 359 + 2 * (1 - exp(-0.25 / 0.75)), "heading wrap +")
        expect(WalkGeo.filtered(1, 359, dt: 0.25) < 1, "heading wrap -")
        let north = WalkGeo.advance(a, meters: 100, heading: 0)
        expect(north.latitude > 0, "advance north increases lat")
        near(north.longitude, 0, "advance north keeps lon")
        let east = WalkGeo.advance(.init(latitude: 0, longitude: 179.99999), meters: 10, heading: 90)
        expect(east.longitude < -179.99 && CLLocationCoordinate2DIsValid(east), "antimeridian wrap valid")

        // 3. Normal continuous walk, duplicate/out-of-order ignore, smooth drain to rest
        var motion = WalkBuffer()
        motion.receive(steps: 5, distance: 3.6, elapsed: 3, now: 3, stride: 0.72)
        motion.receive(steps: 5, distance: 3.6, elapsed: 4, now: 4, stride: 0.72)
        motion.receive(steps: 4, distance: 2.8, elapsed: 2, now: 4, stride: 0.72) // out-of-order elapsed
        near(motion.pendingDistanceMeters, 3.6, "initial batch queued")
        near(motion.estimatedSpeedMps, 1.2, "initial batch speed")
        near(motion.lastStep!, 3, "lastStep preserved")
        expect(motion.steps == 5, "steps counted")

        var traveled = 0.0
        for i in 1...40 {
            let delta = motion.tick(now: 3 + Double(i) * 0.25, dt: 0.25)
            if i == 1 { expect(delta > 0 && delta < 0.5, "first tick smooth, no teleport") }
            expect(delta >= 0 && delta <= 5.5 * 0.25, "speed capped")
            traveled += delta
        }
        near(traveled, 3.6, "drained full batch distance", tolerance: 0.05)
        near(motion.speed, 0, "speed returns to 0 after idle")
        near(motion.tick(now: 65, dt: 0.25), 0, "60s idle remains 0")

        // 4. Normal 60s idle followed by 2 steps must NOT be swallowed
        motion.receive(steps: 7, distance: 5.0, elapsed: 66, now: 66, stride: 0.72)
        near(motion.pendingDistanceMeters, 1.4, "2 steps after 60s idle work immediately", tolerance: 1e-4)
        expect(motion.steps == 7, "steps updated after idle")

        // 5. Indoor single-step debounce & distance == nil -> valid transition (no double-count)
        var indoor = WalkBuffer()
        indoor.receive(steps: 1, distance: nil, elapsed: 1, now: 1, stride: 0.7)
        near(indoor.tick(now: 1.25, dt: 0.25), 0, "single isolated step held")
        indoor.receive(steps: 2, distance: nil, elapsed: 8, now: 8, stride: 0.7) // > 4.2s later -> still isolated
        near(indoor.pendingDistanceMeters, 0, "expired first step discarded")
        indoor.receive(steps: 3, distance: nil, elapsed: 9, now: 9, stride: 0.7) // 2nd step within 4.2s -> confirms both
        near(indoor.pendingDistanceMeters, 1.4, "confirmed 2 indoor steps")
        indoor.receive(steps: 5, distance: 3.5, elapsed: 10, now: 10, stride: 0.7) // prior was nil -> uses stride, not 3.5
        near(indoor.pendingDistanceMeters, 2.8, "nil->valid uses stride to avoid double count")
        indoor.receive(steps: 7, distance: 3.5, elapsed: 11, now: 11, stride: 0.7) // zero measured delta -> stride
        near(indoor.pendingDistanceMeters, 4.2, "zero distance delta falls back to stride")
        expect(indoor.usedStride, "usedStride true")
        indoor.receive(steps: 9, distance: 5.1, elapsed: 12, now: 12, stride: 0.7) // valid delta 1.6m
        near(indoor.pendingDistanceMeters, 5.8, "valid consecutive distance used")
        expect(!indoor.usedStride, "usedStride false")

        // 6. Soft recovery: 30s suspension with 40-step burst + stale pre-cutoff batches
        var rec = WalkBuffer()
        rec.receive(steps: 10, distance: 7.0, elapsed: 5, now: 5, stride: 0.7)
        expect(rec.steps == 10, "pre-suspend steps")
        rec.beginRecovery(atElapsed: 35.0)
        expect(rec.needsRebaseline, "recovery sets needsRebaseline")
        near(rec.pendingDistanceMeters, 0, "recovery clears pending")
        // Stale batch from during suspension (elapsed=20 < 35-1) -> absorbed, stays in needsRebaseline
        rec.receive(steps: 30, distance: 21.0, elapsed: 20.0, now: 35.01, stride: 0.7)
        near(rec.pendingDistanceMeters, 0, "stale pre-cutoff batch emits 0")
        expect(rec.needsRebaseline, "stale pre-cutoff batch does not clear rebaseline")
        // Wakeup-moment batch (elapsed=34.5 >= 35-1) -> sets baseline and exits rebaseline with 0 movement
        rec.receive(steps: 50, distance: 35.0, elapsed: 34.5, now: 35.02, stride: 0.7)
        near(rec.pendingDistanceMeters, 0, "wakeup baseline emits 0")
        expect(!rec.needsRebaseline, "wakeup baseline clears rebaseline")
        expect(rec.steps == 10, "suspended steps did not inflate active walked steps")
        // Next real post-wakeup walk (2 steps) advances immediately
        rec.receive(steps: 52, distance: 36.4, elapsed: 37.5, now: 37.5, stride: 0.7)
        near(rec.pendingDistanceMeters, 1.4, "post-recovery steps advance immediately", tolerance: 1e-4)
        expect(rec.steps == 12, "post-recovery steps added cleanly")

        // 7. Double consecutive background suspension
        rec.beginRecovery(atElapsed: 90.0)
        rec.receive(steps: 80, distance: 56.0, elapsed: 90.2, now: 90.2, stride: 0.7)
        near(rec.pendingDistanceMeters, 0, "second recovery rebaselines cleanly")
        rec.receive(steps: 83, distance: 58.1, elapsed: 93.0, now: 93.0, stride: 0.7)
        near(rec.pendingDistanceMeters, 2.1, "steps after second recovery work", tolerance: 1e-4)

        // 8. Counter regression (negative delta) produces zero negative movement
        rec.receive(steps: 5, distance: 3.5, elapsed: 95.0, now: 95.0, stride: 0.7)
        near(rec.pendingDistanceMeters, 0, "regression resets motion safely")

        // 9. Async single-flight non-clobber: new CMPedometer batch arrives WHILE write is in flight
        var sf = WalkBuffer()
        sf.receive(steps: 2, distance: 1.4, elapsed: 2, now: 2, stride: 0.7)
        let plan = sf.planTick(now: 2.25, dt: 0.25)
        expect(plan.movement > 0, "planned movement > 0")
        // Simulate new batch arriving before commitTick runs
        sf.receive(steps: 6, distance: 4.2, elapsed: 2.30, now: 2.30, stride: 0.7)
        expect(sf.commitTick(plan), "same-revision commitTick succeeds")
        near(sf.pendingDistanceMeters, 1.4 + 2.8 - plan.movement, "commitTick preserves in-flight arrivals", tolerance: 1e-5)

        // 10. Backlog speed cap & idle tail cleanup
        var backlog = WalkBuffer()
        backlog.receive(steps: 200, distance: 140, elapsed: 3, now: 3, stride: 0.7)
        for frame in 1...60 {
            let delta = backlog.tick(now: 3 + Double(frame) * 0.25, dt: frame == 1 ? 20 : 0.25)
            expect(delta <= 1.375 && delta >= 0, "backlog delta within speed cap")
        }
        near(backlog.speed, 0, "backlog speed settles to 0")
        near(backlog.pendingDistanceMeters, 0, "backlog tail cleared")

        // 11. Recovery while an async write is in flight must reject stale commitTick
        var interrupted = WalkBuffer()
        interrupted.receive(steps: 10, distance: 7.0, elapsed: 5, now: 5, stride: 0.7)
        let oldPlan = interrupted.planTick(now: 5.25, dt: 0.25)
        expect(oldPlan.movement > 0, "old write planned")
        interrupted.beginRecovery(atElapsed: 35.0)
        interrupted.receive(steps: 50, distance: 35.0, elapsed: 35.0, now: 35.0, stride: 0.7)
        interrupted.receive(steps: 52, distance: 36.4, elapsed: 37.0, now: 37.0, stride: 0.7)
        near(interrupted.pendingDistanceMeters, 1.4, "fresh distance after recovery", tolerance: 1e-4)
        expect(!interrupted.commitTick(oldPlan), "stale revision commitTick must be rejected")
        near(interrupted.pendingDistanceMeters, 1.4, "old commit must not consume recovered distance", tolerance: 1e-4)

        // 12. China GCJ-02 <-> WGS-84 exact roundtrip & overseas passthrough + CoordinateParser
        let tongrenGcj = CLLocationCoordinate2D(latitude: 27.7382, longitude: 109.2057)
        let tongrenWgs = ChinaCoordTransform.gcj02ToWgs84(tongrenGcj)
        expect(tongrenWgs.longitude < tongrenGcj.longitude - 0.002, "China WGS-84 shifts west of GCJ-02")
        let tongrenBack = ChinaCoordTransform.wgs84ToGcj02(tongrenWgs)
        near(tongrenBack.latitude, tongrenGcj.latitude, "GCJ->WGS->GCJ lat exact", tolerance: 1e-7)
        near(tongrenBack.longitude, tongrenGcj.longitude, "GCJ->WGS->GCJ lng exact", tolerance: 1e-7)

        let tokyo = CLLocationCoordinate2D(latitude: 35.6595, longitude: 139.7005)
        let tokyoOut = ChinaCoordTransform.gcj02ToWgs84(tokyo)
        near(tokyoOut.latitude, tokyo.latitude, "overseas untouched lat", tolerance: 1e-9)
        near(tokyoOut.longitude, tokyo.longitude, "overseas untouched lng", tolerance: 1e-9)

        let parsedCn = CoordinateParser.parse("27.7382，109.2057")
        expect(parsedCn != nil, "parses Chinese comma coordinate")
        near(parsedCn!.latitude, 27.7382, "parsed lat")
        near(parsedCn!.longitude, 109.2057, "parsed lng")
        expect(CoordinateParser.parse("95, 109") == nil, "rejects out-of-range lat")

        print("Walk replay passed (all 12 groups / 22+ edge cases verified under -O)")
    }
}
