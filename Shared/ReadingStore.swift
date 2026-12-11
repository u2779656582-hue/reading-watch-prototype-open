import Foundation
import Observation

@MainActor @Observable
final class ReadingStore {
    private(set) var archive = SessionArchive()
    private(set) var isStarting = false
    private(set) var isFinishing = false
    private(set) var paired = false
    private(set) var notificationsAllowed = true
    var status: String?
    var selectedProbe: Probe?
    var recoveryStep: String?
    var motionEnabled = false
    var healthEnabled = false

    let device: Device
    let smoke: Bool
    private let file: URL
    private let notifications = ReadingNotifications.shared
    private let connection = Connectivity.shared
    private let sensors = StudySensors()
    private var foreground = false
    private var storageReadable = true

    var current: ReadingSession? { archive.active }
    var sentOrReceivedCount: Int { archive.history.filter { $0.device != device }.count }

    init(device: Device, smoke: Bool) {
        self.device = device
        self.smoke = smoke
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        file = support.appendingPathComponent("Reading/archive.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do { archive = try JSONDecoder().decode(SessionArchive.self, from: Data(contentsOf: file)) }
            catch { storageReadable = false; status = "无法读取本地记录。请保留现有数据。" }
        }
        notifications.detected = { [weak self] in self?.observe($0, at: $1, opened: $2) }
        notifications.activate()
        connection.received = { [weak self] in self?.receive($0) }
        connection.changed = { [weak self] in self?.flushTransfers() }
        connection.acknowledged = { [weak self] in self?.acknowledge($0) }
        connection.activate()
    }

    func activateScene(_ active: Bool) async {
        foreground = active
        updateMotion()
        guard active else { return }
        let allowed = await notifications.isAuthorized()
        guard foreground, !Task.isCancelled else { return }
        notificationsAllowed = allowed
        await recoverDeliveries()
        await checkDeadline()
        if current?.resumedAt != nil { await schedule() }
        flushTransfers()
    }

    func start(_ text: String) async {
        let step = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard storageReadable, current == nil, !step.isEmpty, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        notificationsAllowed = await notifications.authorize()
        let reading = ReadingSession(device: device, nextStep: String(step.prefix(180)), now: Date(), smoke: smoke,
                                     studyMotion: motionEnabled && device == .watch, studyHealth: healthEnabled)
        var next = archive
        next.active = reading
        guard save(next) else { return }
        recoveryStep = nil
        sensors.reset()
        updateMotion()
        await schedule()
    }

    func togglePause() async {
        guard var reading = current, !isFinishing else { return }
        if reading.resumedAt != nil {
            let ids = reading.probes.map(\.notificationID)
            reading.pause(at: Date())
            var next = archive
            next.active = reading
            guard save(next) else { return }
            notifications.cancel(ids)
            selectedProbe = nil
            updateMotion()
        } else {
            reading.resumedAt = Date()
            var next = archive
            next.active = reading
            guard save(next) else { return }
            updateMotion()
            await schedule()
        }
    }

    func checkDeadline() async {
        if let end = current?.deadline, end <= Date() { await finish() }
    }

    func finish() async {
        guard current != nil, !isFinishing else { return }
        isFinishing = true
        defer { isFinishing = false }
        await recoverDeliveries()
        guard var reading = current else { return }
        notifications.cancel(reading.probes.map(\.notificationID))
        reading.finish(at: Date())
        sensors.setMotionRunning(false)
        selectedProbe = nil
        #if HEALTH_STUDY
        if reading.studyHealth {
            for index in reading.probes.indices {
                guard let end = reading.probes[index].deliveredAt else { continue }
                let result = await sensors.readHealth(for: reading, before: end)
                let merged = sensors.healthAtProbe(result, end: end)
                reading.probes[index].heartRate = merged.0
                reading.probes[index].hrv = merged.1
            }
        }
        #endif
        var next = archive
        next.active = nil
        next.add(reading)
        if !next.pendingTransferIDs.contains(reading.id) { next.pendingTransferIDs.append(reading.id) }
        guard save(next) else { return }
        flushTransfers()
    }

    func latestProbe(now: Date = Date()) -> Probe? {
        current?.probes.last(where: { $0.canAnswer(at: now) })
    }

    func answer(_ probe: Probe, as value: Attention, unhelpful: Bool?) {
        guard var reading = current, reading.resumedAt != nil, !isFinishing,
              let index = reading.probes.firstIndex(where: { $0.id == probe.id }),
              reading.probes[index].canAnswer(at: Date()) else {
            selectedProbe = nil
            return
        }
        reading.probes[index].answer = value
        reading.probes[index].answeredAt = Date()
        reading.probes[index].unhelpfulInterruption = unhelpful
        var next = archive
        next.active = reading
        guard save(next) else { return }
        notifications.cancel([probe.notificationID])
        selectedProbe = nil
        if value == .wandered { recoveryStep = reading.nextStep }
    }

    func export() -> URL? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reading-\(UUID().uuidString).json")
        do {
            try encoder.encode(Export(sessions: archive.history.filter { !$0.smoke })).write(to: url, options: .atomic)
            return url
        } catch { status = "暂时无法导出记录。"; return nil }
    }

    #if HEALTH_STUDY
    func pollHealth() async {
        guard let reading = current, reading.studyHealth, reading.resumedAt != nil else { return }
        while !Task.isCancelled && current?.id == reading.id && current?.resumedAt != nil && !isFinishing {
            let samples = await sensors.readHealth(for: reading, before: Date())
            guard !Task.isCancelled, current?.id == reading.id, !isFinishing else { return }
            sensors.cacheHealth(samples)
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }

    func enableHealth() async {
        do { try await sensors.requestHealthAccess(); healthEnabled = true }
        catch { status = "无法请求健康权限。阅读与反馈仍可使用。" }
    }
    #endif

    private struct Export: Encodable {
        let schemaVersion = 1
        let sessions: [ReadingSession]
    }

    private func observe(_ identifier: String, at delivered: Date, opened: Bool) {
        guard var reading = current, let index = reading.probes.firstIndex(where: { $0.notificationID == identifier }),
              let expected = reading.probes[index].scheduledAt, delivered >= expected.addingTimeInterval(-2),
              delivered <= (reading.deadline ?? reading.createdAt.addingTimeInterval(Double(reading.lengthSeconds))) else { return }
        if reading.probes[index].deliveredAt == nil {
            reading.probes[index].deliveredAt = delivered
            if reading.studyMotion { reading.probes[index].motion = sensors.motionSummary(before: delivered) }
            var next = archive
            next.active = reading
            guard save(next) else { return }
        }
        if opened && reading.resumedAt != nil && reading.probes[index].canAnswer(at: Date()) {
            selectedProbe = reading.probes[index]
        }
    }

    private func recoverDeliveries() async {
        for (id, when) in await notifications.delivered() { observe(id, at: when, opened: false) }
    }

    private func schedule() async {
        guard var reading = current, reading.resumedAt != nil, notificationsAllowed, !isFinishing else { return }
        let probes = reading.schedule(at: Date())
        var next = archive
        next.active = reading
        guard save(next) else { return }
        for probe in probes {
            guard isStillScheduled(probe) else { continue }
            do {
                try await notifications.add(probe)
                if !isStillScheduled(probe) { notifications.cancel([probe.notificationID]) }
            } catch { status = "有一条提醒没有安排成功。" }
        }
    }

    private func isStillScheduled(_ probe: Probe) -> Bool {
        guard let reading = current, reading.resumedAt != nil, !isFinishing else { return false }
        return reading.probes.contains {
            $0.notificationID == probe.notificationID && $0.withdrawnAt == nil && $0.deliveredAt == nil
        }
    }

    private func updateMotion() {
        sensors.setMotionRunning(foreground && current?.studyMotion == true && current?.resumedAt != nil)
    }

    private func flushTransfers() {
        paired = connection.isReady
        guard paired else { return }
        for reading in archive.history where archive.pendingTransferIDs.contains(reading.id) { connection.enqueue(reading) }
    }

    private func receive(_ reading: ReadingSession) {
        guard reading.device != device, reading.finishedAt != nil,
              !archive.history.contains(where: { $0.id == reading.id }) else { return }
        var next = archive
        next.add(reading)
        _ = save(next)
    }

    private func acknowledge(_ id: UUID) {
        guard archive.pendingTransferIDs.contains(id) else { return }
        var next = archive
        next.pendingTransferIDs.removeAll { $0 == id }
        _ = save(next)
    }

    @discardableResult
    private func save(_ value: SessionArchive) -> Bool {
        guard storageReadable else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
            archive = value
            return true
        } catch { status = "无法保存记录，请检查剩余储存空间。"; return false }
    }
}
