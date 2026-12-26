import Foundation
import CoreLocation
#if os(iOS)
import CoreMotion
import Combine
#endif

enum WalkMode: String, CaseIterable {
    case route = "沿路线"
    case free = "自由方向"
}

enum WalkEnd: String, CaseIterable {
    case bounce = "往返"
    case loop = "循环"
    case stop = "停止"
}

enum WalkWriteResult {
    case committed
    case busy
    case failed
}

/// Precision Mainland China GCJ-02 <-> WGS-84 converter.
/// Apple Maps (GaoDe) in Mainland China displays/picks GCJ-02 coordinates, while Apple's
/// developer location simulation (`locationd`) expects WGS-84. Converting GCJ-02 -> WGS-84
/// right before writing aligns the simulated system dot with the map pin (< 1 cm inverse error).
enum ChinaCoordTransform {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    static func isInMainlandChina(_ c: CLLocationCoordinate2D) -> Bool {
        guard CLLocationCoordinate2DIsValid(c) else { return false }
        let lat = c.latitude
        let lng = c.longitude
        guard lat >= 0.8293 && lat <= 55.8271 && lng >= 72.004 && lng <= 137.8347 else {
            return false
        }
        // Exclude Taiwan, Hong Kong (main island/Kowloon/Lantau), and Macau (WGS-84 map data)
        if lat >= 21.8 && lat <= 25.4 && lng >= 119.3 && lng <= 122.1 { return false }
        if lat >= 22.13 && lat <= 22.42 && lng >= 113.83 && lng <= 114.44 { return false }
        if lat >= 22.10 && lat <= 22.22 && lng >= 113.52 && lng <= 113.60 { return false }
        return true
    }

    static func wgs84ToGcj02(_ wgs: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        guard isInMainlandChina(wgs) else { return wgs }
        let d = offset(lat: wgs.latitude, lng: wgs.longitude)
        return CLLocationCoordinate2D(latitude: wgs.latitude + d.dLat, longitude: wgs.longitude + d.dLng)
    }

    static func gcj02ToWgs84(_ gcj: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        guard isInMainlandChina(gcj) else { return gcj }
        var wgs = gcj
        for _ in 0..<6 {
            let mapped = wgs84ToGcj02(wgs)
            let errLat = mapped.latitude - gcj.latitude
            let errLng = mapped.longitude - gcj.longitude
            wgs = CLLocationCoordinate2D(latitude: wgs.latitude - errLat, longitude: wgs.longitude - errLng)
            if abs(errLat) < 1e-10 && abs(errLng) < 1e-10 { break }
        }
        return wgs
    }

    private static func offset(lat: Double, lng: Double) -> (dLat: Double, dLng: Double) {
        let x = lng - 105.0
        let y = lat - 35.0
        var dLat = transformLat(x: x, y: y)
        var dLng = transformLng(x: x, y: y)
        let radLat = lat / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1.0 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1.0 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLng = (dLng * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)
        return (dLat, dLng)
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLng(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}

/// Parses freeform coordinate strings like "27.7382, 109.2057" or "27.7382，109.2057" or "27.7382 109.2057".
enum CoordinateParser {
    static func parse(_ raw: String) -> CLLocationCoordinate2D? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .replacingOccurrences(of: "；", with: ",")
        let parts: [String]
        if cleaned.contains(",") {
            parts = cleaned.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            parts = cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        }
        guard parts.count == 2,
              let lat = Double(parts[0]),
              let lng = Double(parts[1]),
              lat.isFinite, lng.isFinite,
              (-90...90).contains(lat),
              (-180...180).contains(lng) else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
}

// Value types below are also compiled into the macOS replay tests.
enum WalkGeo {
    static func wrap(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    static func filtered(_ old: Double?, _ sample: Double, dt: Double) -> Double {
        guard let old else { return wrap(sample) }
        let delta = wrap(sample - old + 180) - 180
        return wrap(old + delta * (1 - exp(-dt / 0.75)))
    }

    static func advance(_ point: CLLocationCoordinate2D, meters: Double, heading: Double) -> CLLocationCoordinate2D {
        let rad = Double.pi / 180
        let phi = point.latitude * rad
        let theta = heading * rad
        let arc = meters / 6_371_008.8
        let sine = sin(phi) * cos(arc) + cos(phi) * sin(arc) * cos(theta)
        let next = asin(min(1, max(-1, sine)))
        let delta = atan2(sin(theta) * sin(arc) * cos(phi), cos(arc) - sin(phi) * sin(next))
        return .init(latitude: next / rad, longitude: wrap(point.longitude + delta / rad + 180) - 180)
    }
}

struct WalkRoute {
    let points: [CLLocationCoordinate2D]
    private let lengths: [Double]
    let length: Double
    let end: WalkEnd
    private(set) var progress = 0.0
    private(set) var reversed = false
    var finished: Bool { end == .stop && progress >= length }

    init?(_ path: [CLLocationCoordinate2D], end: WalkEnd) {
        guard let first = path.first, path.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { return nil }
        var vertices = [first]
        var distances = [0.0]
        var total = 0.0
        var previous = CLLocation(latitude: first.latitude, longitude: first.longitude)
        // Close an open circuit with a visible segment, never teleport to the start.
        var verticesToAdd = Array(path.dropFirst())
        if end == .loop { verticesToAdd.append(first) }
        for point in verticesToAdd {
            let next = CLLocation(latitude: point.latitude, longitude: point.longitude)
            let meters = next.distance(from: previous)
            guard meters.isFinite else { return nil }
            guard meters > 0.001 else { continue }
            total += meters
            distances.append(total)
            vertices.append(point)
            previous = next
        }
        guard total > 0.01 else { return nil }
        self.points = vertices
        self.lengths = distances
        self.length = total
        self.end = end
    }

    mutating func advance(_ meters: Double) -> CLLocationCoordinate2D {
        switch end {
        case .stop:
            progress = min(length, progress + meters)
        case .loop:
            progress = (progress + meters).truncatingRemainder(dividingBy: length)
        case .bounce:
            let phase = reversed ? 2 * length - progress : progress
            let next = (phase + meters).truncatingRemainder(dividingBy: 2 * length)
            reversed = next >= length
            progress = reversed ? 2 * length - next : next
        }
        if progress <= 0 { return points[0] }
        if progress >= length { return points[points.count - 1] }
        var low = 0
        var high = lengths.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if lengths[mid] <= progress { low = mid } else { high = mid }
        }
        let t = (progress - lengths[low]) / (lengths[high] - lengths[low])
        let a = points[low], b = points[high]
        let delta = WalkGeo.wrap(b.longitude - a.longitude + 180) - 180
        return .init(latitude: a.latitude + (b.latitude - a.latitude) * t,
                     longitude: WalkGeo.wrap(a.longitude + delta * t + 180) - 180)
    }
}

struct WalkTickPlan {
    let revision: UInt64
    let plannedPendingAtStart: Double
    let movement: Double
    let nextSpeed: Double
    let nextEstimatedSpeed: Double
    let clearStaleTail: Bool

    func clamped(to actualMovement: Double) -> WalkTickPlan {
        WalkTickPlan(
            revision: revision,
            plannedPendingAtStart: plannedPendingAtStart,
            movement: actualMovement,
            nextSpeed: nextSpeed,
            nextEstimatedSpeed: nextEstimatedSpeed,
            clearStaleTail: clearStaleTail
        )
    }
}

struct WalkBuffer {
    private(set) var steps = 0
    private(set) var pendingDistanceMeters = 0.0
    private(set) var estimatedSpeedMps = 0.0
    private(set) var speed = 0.0
    private(set) var usedStride = false
    private(set) var lastStep: Double?
    private(set) var needsRebaseline = false
    private(set) var motionRevision: UInt64 = 0

    private var rawSteps = 0
    private var lastDistance: Double? = 0
    private var sampleTime = 0.0
    private var stepTime = 0.0
    private var recoveryCutoffElapsed: Double?
    private var candidate: (meters: Double, steps: Int, time: Double)?

    static let idle = 4.2
    static let maxSpeedMps = 5.5
    static let recoveryLagTolerance = 1.0

    mutating func beginRecovery(atElapsed elapsedCutoff: Double) {
        discardMotion()
        needsRebaseline = true
        if elapsedCutoff.isFinite {
            recoveryCutoffElapsed = max(recoveryCutoffElapsed ?? 0, max(0, elapsedCutoff))
        }
    }

    // CMPedometer reports cumulative totals since startUpdates, including after suspension.
    // Never use a distance correction alone as evidence of new steps.
    mutating func receive(steps count: Int, distance: Double?, elapsed: Double,
                          now: Double, stride: Double) {
        guard elapsed.isFinite, elapsed >= sampleTime else { return }
        if elapsed == sampleTime && count <= rawSteps { return }

        let validDistance: Double? = distance.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }

        // Guard against counter regression (e.g. device/sensor reset).
        if count < rawSteps {
            rawSteps = count
            lastDistance = validDistance
            sampleTime = elapsed
            stepTime = elapsed
            discardMotion()
            return
        }

        // Soft recovery: absorb pre-wakeup and first post-wakeup cumulative baseline without teleporting.
        if needsRebaseline {
            rawSteps = count
            lastDistance = validDistance
            sampleTime = elapsed
            stepTime = elapsed
            discardMotion()
            if let cutoff = recoveryCutoffElapsed, elapsed < cutoff - Self.recoveryLagTolerance {
                return
            }
            needsRebaseline = false
            recoveryCutoffElapsed = nil
            return
        }

        let delta = count - rawSteps
        let prior = lastDistance
        sampleTime = elapsed
        rawSteps = count
        lastDistance = validDistance
        guard delta > 0 else { return }

        let interval = max(0.25, elapsed - stepTime)
        stepTime = elapsed
        let measured = (validDistance ?? 0) - (prior ?? 0)
        let perStep = measured / Double(delta)
        usedStride = prior == nil || validDistance == nil || !(0.15...1.8).contains(perStep)
        var meters = usedStride ? Double(delta) * stride : measured
        var confirmedSteps = delta
        let resting = lastStep.map { now - $0 > Self.idle } ?? true
        defer { lastStep = now }

        // Require a second step after rest. Include the first if confirmed promptly.
        if resting {
            candidate = nil
            estimatedSpeedMps = 0
            if delta == 1 {
                candidate = (meters, 1, now)
                return
            }
        }
        // An interval after a long rest includes the time spent standing still.
        let batchSpeed = min(Self.maxSpeedMps, meters / min(interval, Self.idle))
        if let first = candidate, now - first.time <= Self.idle {
            meters += first.meters
            confirmedSteps += first.steps
        }
        candidate = nil
        steps += confirmedSteps
        // Bound queued time after delayed deliveries or sensor corrections.
        pendingDistanceMeters = min(Self.maxSpeedMps * Self.idle, pendingDistanceMeters + meters)
        estimatedSpeedMps = estimatedSpeedMps < 0.05 ? batchSpeed : estimatedSpeedMps * 0.45 + batchSpeed * 0.55
    }

    mutating func discardMotion() {
        motionRevision &+= 1
        speed = 0
        estimatedSpeedMps = 0
        pendingDistanceMeters = 0
        candidate = nil
        lastStep = nil
    }

    /// Computes this frame's smooth advance without mutating state so async single-flight
    /// writers never clobber CMPedometer batches arriving while an FFI write is in flight.
    func planTick(now: Double, dt seconds: Double) -> WalkTickPlan {
        guard let lastStep, seconds > 0 else {
            return WalkTickPlan(
                revision: motionRevision,
                plannedPendingAtStart: pendingDistanceMeters,
                movement: 0,
                nextSpeed: 0,
                nextEstimatedSpeed: estimatedSpeedMps,
                clearStaleTail: false
            )
        }
        let dt = min(seconds, 0.25)
        let age = max(0, now - lastStep)
        var nextEst = estimatedSpeedMps
        let catchUp = pendingDistanceMeters / 2.2
        var target = min(Self.maxSpeedMps, max(catchUp, min(nextEst * 1.15, catchUp * 1.6 + 0.15)))
        if age > Self.idle {
            nextEst *= exp(-dt / 0.8)
            target = min(target, speed * exp(-dt / 0.35))
        }
        let nextSpeed = speed + (target - speed) * (1 - exp(-dt / 0.35))
        let movement = min(pendingDistanceMeters, max(0, nextSpeed * dt))
        let remaining = pendingDistanceMeters - movement
        let clearStaleTail = remaining < 0.001 || (age > Self.idle && nextSpeed < 0.025)
        return WalkTickPlan(
            revision: motionRevision,
            plannedPendingAtStart: pendingDistanceMeters,
            movement: movement,
            nextSpeed: clearStaleTail ? 0 : nextSpeed,
            nextEstimatedSpeed: nextEst,
            clearStaleTail: clearStaleTail
        )
    }

    /// Commits a previously planned movement after the coordinate write succeeds.
    /// Rejects stale plans if `discardMotion()` / `beginRecovery()` ran while the write was in flight,
    /// and preserves any new distance added by CMPedometer during the same revision.
    @discardableResult
    mutating func commitTick(_ plan: WalkTickPlan) -> Bool {
        guard plan.revision == motionRevision else { return false }
        let hadNewArrivals = pendingDistanceMeters > plan.plannedPendingAtStart + 1e-6
        estimatedSpeedMps = hadNewArrivals ? max(estimatedSpeedMps, plan.nextEstimatedSpeed) : plan.nextEstimatedSpeed
        pendingDistanceMeters = max(0, pendingDistanceMeters - plan.movement)
        if !hadNewArrivals && plan.clearStaleTail {
            pendingDistanceMeters = 0
            speed = 0
        } else if pendingDistanceMeters < 0.001 {
            pendingDistanceMeters = 0
            speed = 0
        } else {
            speed = plan.nextSpeed
        }
        return true
    }

    mutating func tick(now: Double, dt seconds: Double) -> Double {
        let plan = planTick(now: now, dt: seconds)
        _ = commitTick(plan)
        return plan.movement
    }
}

#if os(iOS)
@MainActor
final class PedometerDriveEngine: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var status = "室内测试 · 未开始"
    @Published private(set) var steps = 0
    @Published private(set) var speed = 0.0
    @Published private(set) var traveled = 0.0
    @Published private(set) var heading: Double?
    @Published private(set) var locked = false
    @Published private(set) var mode: WalkMode = .route
    @Published private(set) var usedStride = false
    @Published private(set) var route: WalkRoute?

    private let pedometer = CMPedometer()
    private let motion = CMMotionManager()
    private var timer: Timer?
    private var generation = UUID()
    private var buffer = WalkBuffer()
    private var position = CLLocationCoordinate2D()
    private var stride = 0.72
    private var startDate = Date()
    private var lastTick = 0.0
    private var lastAliveWall = Date()
    private var lastAliveUptime = 0.0
    private var anchored = false
    private var writeInFlight = false
    private var writePoint: (@MainActor (CLLocationCoordinate2D, Bool) async -> WalkWriteResult)?
    private var uptime: Double { ProcessInfo.processInfo.systemUptime }

    static var supportsCompass: Bool {
        CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical)
    }

    func start(route path: WalkRoute?, origin: CLLocationCoordinate2D, stride: Double,
               fixedHeading: Double?, write: @escaping @MainActor (CLLocationCoordinate2D, Bool) async -> WalkWriteResult) {
        stop()
        guard CMPedometer.isStepCountingAvailable() else { status = "设备不支持计步"; return }
        guard CLLocationCoordinate2DIsValid(origin) else { status = "起点无效"; return }
        guard !accessDenied else { status = Self.permissionTip; return }
        if path == nil && fixedHeading == nil && !Self.supportsCompass {
            status = "磁北不可用，请先锁定方向"
            return
        }
        buffer = WalkBuffer()
        mode = path == nil ? .free : .route
        route = path
        position = origin
        self.stride = min(1.2, max(0.3, stride))
        writePoint = write
        heading = fixedHeading.map(WalkGeo.wrap)
        locked = heading != nil
        anchored = false
        writeInFlight = false
        steps = 0
        traveled = 0
        speed = 0
        usedStride = false
        running = true
        status = "等待运动权限"
        let token = UUID()
        generation = token
        let start = Date()
        startDate = start
        lastAliveWall = start
        lastAliveUptime = uptime
        lastTick = lastAliveUptime

        pedometer.startUpdates(from: start) { [weak self] data, error in
            let message = error?.localizedDescription
            let count = data?.numberOfSteps.intValue
            let distance = data?.distance?.doubleValue
            let elapsed = data?.endDate.timeIntervalSince(start)
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                if let message {
                    self.stop(self.accessDenied ? Self.permissionTip : "计步中断 · \(message)")
                    return
                }
                guard let count, let elapsed else { return }
                let nowUptime = self.uptime
                let nowDate = Date()
                // Run suspension detection even before anchoring so slow initial tunnel connects
                // cannot queue suspended steps.
                _ = self.recoverIfNeeded(nowUptime: nowUptime, nowDate: nowDate)
                self.buffer.receive(steps: count, distance: distance, elapsed: elapsed,
                                    now: nowUptime, stride: self.stride)
                self.steps = self.buffer.steps
                self.usedStride = self.buffer.usedStride
            }
        }
        let clock = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.tick()
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private static let permissionTip = "请在「设置 → 隐私与安全性 → 运动与健身」允许 Locus 计步"

    private var accessDenied: Bool {
        let authorization = CMPedometer.authorizationStatus()
        return authorization == .denied || authorization == .restricted
    }

    func setLocked(_ value: Bool) {
        guard running, mode == .free, value != locked else { return }
        if value {
            guard heading != nil else { return }
            motion.stopDeviceMotionUpdates()
        } else {
            guard Self.supportsCompass else { return }
            heading = nil
            if anchored { startCompass() }
        }
        locked = value
    }

    private func startCompass() {
        motion.deviceMotionUpdateInterval = 0.1
        motion.showsDeviceMovementDisplay = true
        motion.startDeviceMotionUpdates(using: .xMagneticNorthZVertical)
    }

    func stop(_ message: String = "已结束计步") {
        guard running else { return }
        generation = UUID()
        timer?.invalidate()
        timer = nil
        pedometer.stopUpdates()
        motion.stopDeviceMotionUpdates()
        writePoint = nil
        writeInFlight = false
        running = false
        speed = 0
        status = message
    }

    /// Detects real background suspension or long timer coalesce from BOTH tick() and
    /// CMPedometer callbacks so callback-first wakeups can never replay suspended steps.
    @discardableResult
    private func recoverIfNeeded(nowUptime: Double, nowDate: Date) -> Bool {
        let wallGap = nowDate.timeIntervalSince(lastAliveWall)
        let uptimeGap = nowUptime - lastAliveUptime
        lastAliveWall = nowDate
        lastAliveUptime = nowUptime
        guard wallGap > WalkBuffer.idle || uptimeGap > WalkBuffer.idle else {
            return false
        }
        let elapsedNow = max(0, nowDate.timeIntervalSince(startDate))
        buffer.beginRecovery(atElapsed: elapsedNow)
        lastTick = nowUptime
        speed = 0
        status = "后台恢复 · 等待脚步"
        return true
    }

    private func tick() {
        let now = uptime
        let dt = now - lastTick
        let wall = Date()
        lastTick = now
        if accessDenied { stop(Self.permissionTip); return }
        guard CMPedometer.authorizationStatus() == .authorized else {
            // Keep liveness timestamps fresh while waiting on the first-run system permission alert.
            lastAliveWall = wall
            lastAliveUptime = now
            return
        }

        // Always detect suspension BEFORE anchoring or advancing.
        let recovered = recoverIfNeeded(nowUptime: now, nowDate: wall)
        if !anchored {
            guard !writeInFlight, let write = writePoint else { return }
            let origin = position
            let token = generation
            writeInFlight = true
            Task { @MainActor [weak self] in
                let outcome = await write(origin, true)
                guard let self, self.generation == token else { return }
                self.writeInFlight = false
                switch outcome {
                case .busy:
                    return
                case .failed:
                    self.stop("起点写入失败，请检查连接")
                    return
                case .committed:
                    break
                }
                self.anchored = true
                if self.mode == .free && !self.locked { self.startCompass() }
                let nowAfter = self.uptime
                let wallAfter = Date()
                if !self.recoverIfNeeded(nowUptime: nowAfter, nowDate: wallAfter) {
                    self.lastTick = nowAfter
                    self.status = self.buffer.needsRebaseline ? "后台恢复 · 等待脚步" : "等待脚步"
                }
            }
            return
        }

        if recovered {
            return
        }

        if mode == .free && !locked {
            guard let sample = motion.deviceMotion, (0...360).contains(sample.heading),
                  now - sample.timestamp < 1.5 else {
                if heading != nil { heading = nil }
                if speed != 0 { speed = 0 }
                if status != "等待磁北 · 请平放手机校准" { status = "等待磁北 · 请平放手机校准" }
                buffer.discardMotion()
                return
            }
            heading = WalkGeo.filtered(heading, sample.heading, dt: dt)
        }

        // Single-flight: never stack overlapping LocationEngine writes if tunnel stalls.
        guard !writeInFlight else { return }

        let plan = buffer.planTick(now: now, dt: dt)
        guard plan.movement > 0 else {
            _ = buffer.commitTick(plan)
            if speed != buffer.speed { speed = buffer.speed }
            let waiting = buffer.lastStep.map { now - $0 <= WalkBuffer.idle } ?? false
            let label: String
            if buffer.needsRebaseline {
                label = "后台恢复 · 等待脚步"
            } else if steps == 0 {
                label = "等待脚步"
            } else {
                label = waiting ? "等待下一批步数" : "已停步"
            }
            if status != label { status = label }
            return
        }

        var meters = plan.movement
        let next: CLLocationCoordinate2D
        var updatedRoute = route
        if var path = updatedRoute {
            if path.end == .stop { meters = min(meters, path.length - path.progress) }
            guard meters > 0 else {
                buffer.discardMotion()
                stop("已到终点 · 保持定位")
                return
            }
            next = path.advance(meters)
            updatedRoute = path
        } else if let heading {
            next = WalkGeo.advance(position, meters: meters, heading: heading)
        } else {
            return
        }

        guard let write = writePoint else { return }
        let token = generation
        let actualMeters = meters
        let commitPlan = plan.clamped(to: actualMeters)
        writeInFlight = true
        Task { @MainActor [weak self] in
            let outcome = await write(next, false)
            guard let self, self.generation == token else { return }
            self.writeInFlight = false
            switch outcome {
            case .busy:
                // Another tunnel operation (e.g. 8s heartbeat) is running; retry cleanly on next tick.
                return
            case .failed:
                self.stop("连接中断，已停止计步")
                return
            case .committed:
                break
            }
            // Always commit the coordinate that actually succeeded on device.
            if let updatedRoute { self.route = updatedRoute }
            self.traveled += actualMeters
            self.position = next
            // Only consume buffered distance & update walking speed if no recovery cleared the buffer.
            let committedMotion = self.buffer.commitTick(commitPlan)
            if self.route?.finished == true {
                self.buffer.discardMotion()
                self.stop("已到终点 · 保持定位")
                return
            }
            if committedMotion {
                if self.speed != self.buffer.speed { self.speed = self.buffer.speed }
                self.status = self.buffer.lastStep.map { self.uptime - $0 > WalkBuffer.idle } == true ? "减速中" : "行走中"
            } else {
                if self.speed != 0 { self.speed = 0 }
                if self.buffer.needsRebaseline { self.status = "后台恢复 · 等待脚步" }
            }
        }
    }
}
#endif
