import Foundation

enum Device: String, Codable {
    case phone, watch
}

enum Attention: String, CaseIterable, Codable, Identifiable {
    case onTask, wandered, blank, interrupted, resting, unsure
    var id: String { rawValue }

    var title: String {
        switch self {
        case .onTask: return "在任务上"
        case .wandered: return "刚才走神"
        case .blank: return "脑子空白"
        case .interrupted: return "被打断"
        case .resting: return "在休息"
        case .unsure: return "不确定"
        }
    }
}

struct MotionSummary: Codable {
    let windowStart: Date
    let windowEnd: Date
    let sampleCount: Int
    let coverage: Double
    let meanAccelerationG: Double?
    let activeFraction: Double?
}

struct HealthSample: Codable {
    let start: Date
    let end: Date
    let retrievedAt: Date
    let value: Double
}

struct Probe: Codable, Identifiable {
    let id: UUID
    let offsetSeconds: Int
    var scheduledAt: Date?
    var deliveredAt: Date?
    var withdrawnAt: Date?
    var answeredAt: Date?
    var answer: Attention?
    var unhelpfulInterruption: Bool?
    var motion: MotionSummary?
    var heartRate: [HealthSample]?
    var hrv: [HealthSample]?

    init(offsetSeconds: Int) {
        id = UUID()
        self.offsetSeconds = offsetSeconds
    }

    var notificationID: String {
        let revision = scheduledAt.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
        return "reading.\(id.uuidString).\(revision)"
    }

    func canAnswer(at now: Date) -> Bool {
        guard let deliveredAt, withdrawnAt == nil, answer == nil else { return false }
        return (0...120).contains(now.timeIntervalSince(deliveredAt))
    }
}

struct ReadingSession: Codable, Identifiable {
    let id: UUID
    let device: Device
    let nextStep: String
    let createdAt: Date
    let lengthSeconds: Int
    let smoke: Bool
    let studyMotion: Bool
    let studyHealth: Bool
    var probes: [Probe]
    var carriedSeconds: TimeInterval = 0
    var resumedAt: Date?
    var finishedAt: Date?

    init(device: Device, nextStep: String, now: Date, smoke: Bool, studyMotion: Bool, studyHealth: Bool,
         probeOffsets: [Int]? = nil) {
        id = UUID()
        self.device = device
        self.nextStep = nextStep
        createdAt = now
        lengthSeconds = smoke ? 90 : 25 * 60
        self.smoke = smoke
        self.studyMotion = studyMotion
        self.studyHealth = studyHealth
        let offsets = probeOffsets ?? (smoke ? [12] : [Int.random(in: 360...600), Int.random(in: 960...1260)])
        probes = offsets.map { Probe(offsetSeconds: $0) }
        resumedAt = now
    }

    func elapsed(at now: Date) -> TimeInterval {
        let running = resumedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return min(Double(lengthSeconds), carriedSeconds + running)
    }

    var deadline: Date? {
        resumedAt?.addingTimeInterval(Double(lengthSeconds) - carriedSeconds)
    }

    mutating func pause(at now: Date) {
        carriedSeconds = elapsed(at: now)
        resumedAt = nil
        for index in probes.indices where probes[index].answer == nil && probes[index].withdrawnAt == nil {
            if probes[index].deliveredAt != nil || (probes[index].scheduledAt ?? .distantFuture) <= now {
                probes[index].withdrawnAt = now
            } else {
                probes[index].scheduledAt = nil
            }
        }
    }

    mutating func finish(at now: Date) {
        let end = deadline.map { min($0, now) } ?? now
        pause(at: end)
        finishedAt = end
    }

    mutating func schedule(at now: Date) -> [Probe] {
        guard resumedAt != nil, finishedAt == nil else { return [] }
        let elapsedSeconds = elapsed(at: now)
        for index in probes.indices where probes[index].scheduledAt == nil && probes[index].withdrawnAt == nil {
            let remaining = Double(probes[index].offsetSeconds) - elapsedSeconds
            if remaining > 0 { probes[index].scheduledAt = now.addingTimeInterval(remaining) }
        }
        return probes.filter { $0.withdrawnAt == nil && $0.deliveredAt == nil && ($0.scheduledAt ?? .distantPast) > now }
    }
}

struct SessionArchive: Codable {
    var active: ReadingSession?
    var history: [ReadingSession] = []
    var pendingTransferIDs: [UUID] = []

    @discardableResult
    mutating func add(_ session: ReadingSession) -> Bool {
        guard session.finishedAt != nil else { return false }
        if let index = history.firstIndex(where: { $0.id == session.id }) {
            history[index] = session
            return false
        }
        history.append(session)
        history.sort { $0.createdAt > $1.createdAt }
        return true
    }
}
