import Foundation
#if os(watchOS)
import CoreMotion
#endif
#if HEALTH_STUDY
import HealthKit
#endif

@MainActor
final class StudySensors {
    #if os(watchOS)
    private let motion = CMMotionManager()
    private var samples: [(date: Date, magnitude: Double)] = []
    #endif
    #if HEALTH_STUDY
    private let health = HKHealthStore()
    private var observedHeart: [HealthSample] = []
    private var observedHRV: [HealthSample] = []
    #endif

    func reset() {
        #if os(watchOS)
        samples.removeAll(keepingCapacity: true)
        #endif
        #if HEALTH_STUDY
        observedHeart.removeAll(keepingCapacity: true)
        observedHRV.removeAll(keepingCapacity: true)
        #endif
    }

    func setMotionRunning(_ enabled: Bool) {
        #if os(watchOS)
        if !enabled {
            motion.stopDeviceMotionUpdates()
            return
        }
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.2
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let a = data.userAcceleration
            let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            let time = Date(timeIntervalSinceNow: data.timestamp - ProcessInfo.processInfo.systemUptime)
            MainActor.assumeIsolated { self?.samples.append((time, magnitude)) }
        }
        #endif
    }

    func motionSummary(before end: Date) -> MotionSummary? {
        #if os(watchOS)
        let start = end.addingTimeInterval(-60)
        let window = samples.filter { $0.date >= start && $0.date < end }
        let seconds = Set(window.map { Int($0.date.timeIntervalSince(start)) }).count
        let coverage = Double(seconds) / 60
        let count = window.count
        let mean = count == 0 ? nil : window.reduce(0.0) { $0 + $1.magnitude } / Double(count)
        let fraction = count == 0 ? nil : Double(window.filter { $0.magnitude >= 0.12 }.count) / Double(count)
        return MotionSummary(windowStart: start, windowEnd: end, sampleCount: count, coverage: coverage,
                             meanAccelerationG: mean, activeFraction: fraction)
        #else
        return nil
        #endif
    }

    #if HEALTH_STUDY
    func requestHealthAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let types: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.heartRateVariabilitySDNN)]
        try await health.requestAuthorization(toShare: [], read: types)
    }

    func readHealth(for reading: ReadingSession, before end: Date) async -> ([HealthSample]?, [HealthSample]?) {
        guard HKHealthStore.isHealthDataAvailable() else { return (nil, nil) }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let milliseconds = HKUnit.secondUnit(with: .milli)
        let heart = await samples(for: .heartRate, unit: bpm, start: max(reading.createdAt, end.addingTimeInterval(-60)), end: end)
        let hrv = await samples(for: .heartRateVariabilitySDNN, unit: milliseconds,
                                start: max(reading.createdAt, end.addingTimeInterval(-300)), end: end)
        return (heart, hrv)
    }

    func cacheHealth(_ samples: ([HealthSample]?, [HealthSample]?)) {
        for sample in samples.0 ?? [] where !observedHeart.contains(where: { sameSample($0, sample) }) {
            observedHeart.append(sample)
        }
        for sample in samples.1 ?? [] where !observedHRV.contains(where: { sameSample($0, sample) }) {
            observedHRV.append(sample)
        }
    }

    func healthAtProbe(_ additional: ([HealthSample]?, [HealthSample]?), end: Date) -> ([HealthSample]?, [HealthSample]?) {
        let heart = merge(observedHeart, with: additional.0, end: end, window: 60)
        let hrv = merge(observedHRV, with: additional.1, end: end, window: 300)
        return (heart, hrv)
    }

    private func merge(_ cached: [HealthSample], with later: [HealthSample]?, end: Date, window: TimeInterval) -> [HealthSample]? {
        var result = cached.filter { $0.end <= end && $0.start >= end.addingTimeInterval(-window) }
        if result.isEmpty, later == nil { return nil }
        for sample in later ?? [] where !result.contains(where: { sameSample($0, sample) }) { result.append(sample) }
        return result.sorted { $0.end < $1.end }
    }

    private func sameSample(_ a: HealthSample, _ b: HealthSample) -> Bool {
        a.start == b.start && a.end == b.end && a.value == b.value
    }

    private func samples(for identifier: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date) async -> [HealthSample]? {
        let type = HKQuantityType(identifier)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [.strictStartDate, .strictEndDate])
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 100, sortDescriptors: nil) { _, results, error in
                guard error == nil, let results = results as? [HKQuantitySample] else {
                    continuation.resume(returning: nil)
                    return
                }
                let receivedAt = Date()
                continuation.resume(returning: results.filter { $0.endDate <= end }.map {
                    HealthSample(start: $0.startDate, end: $0.endDate, retrievedAt: receivedAt, value: $0.quantity.doubleValue(for: unit))
                })
            }
            health.execute(query)
        }
    }
    #endif
}
