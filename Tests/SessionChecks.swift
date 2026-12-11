import Foundation

@main
struct SessionChecks {
    static func main() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
        var reading = ReadingSession(device: .watch, nextStep: "读完第三节", now: start, smoke: false,
                                     studyMotion: true, studyHealth: false, probeOffsets: [420, 1000])
        let schedule = reading.schedule(at: start)
        precondition(schedule.map(\.scheduledAt) == [at(420), at(1000)])
        reading.pause(at: at(300))
        precondition(reading.elapsed(at: at(700)) == 300)
        precondition(reading.schedule(at: at(400)).isEmpty)
        reading.resumedAt = at(600)
        let resumed = reading.schedule(at: at(600))
        precondition(resumed.map(\.scheduledAt) == [at(720), at(1300)])
        precondition(resumed.first?.notificationID != schedule.first?.notificationID)
        precondition(reading.schedule(at: at(601)).map(\.notificationID) == resumed.map(\.notificationID))

        var pausedAfterFirstProbe = reading
        pausedAfterFirstProbe.probes[0].deliveredAt = at(720)
        precondition(pausedAfterFirstProbe.probes[0].canAnswer(at: at(722)))
        pausedAfterFirstProbe.pause(at: at(725))
        pausedAfterFirstProbe.resumedAt = at(730)
        precondition(pausedAfterFirstProbe.probes[0].withdrawnAt == at(725))
        precondition(!pausedAfterFirstProbe.probes[0].canAnswer(at: at(731)))
        precondition(pausedAfterFirstProbe.schedule(at: at(730)).map(\.offsetSeconds) == [1000])

        var delayedDelivery = reading
        delayedDelivery.pause(at: at(725))
        delayedDelivery.resumedAt = at(730)
        delayedDelivery.probes[0].deliveredAt = at(721)
        precondition(!delayedDelivery.probes[0].canAnswer(at: at(731)))

        reading.probes[0].deliveredAt = at(720)
        reading.probes[0].answer = .wandered
        reading.finish(at: at(900))
        precondition(reading.probes[1].scheduledAt == nil && reading.probes[1].answer == nil)
        precondition(reading.elapsed(at: at(1400)) == 600)

        var archive = SessionArchive()
        precondition(archive.add(reading))
        precondition(!archive.add(reading) && archive.history.count == 1)
        let roundTrip = try JSONDecoder().decode(SessionArchive.self, from: JSONEncoder().encode(archive))
        precondition(roundTrip.history.first?.probes.first?.answer == .wandered)
        for _ in 0..<100 {
            let random = ReadingSession(device: .phone, nextStep: "read", now: start, smoke: false,
                                        studyMotion: false, studyHealth: false)
            let offsets = random.probes.map(\.offsetSeconds)
            precondition(offsets.count == 2 && (360...600).contains(offsets[0]) && (960...1260).contains(offsets[1]))
        }
        var smoke = ReadingSession(device: .watch, nextStep: "test", now: start, smoke: true,
                                   studyMotion: false, studyHealth: false)
        precondition(smoke.schedule(at: start).map(\.scheduledAt) == [at(12)])
        smoke.finish(at: at(1000))
        precondition(smoke.finishedAt == at(90))
        print("Timer, rescheduling, missing replies, and archive checks passed.")
    }
}
