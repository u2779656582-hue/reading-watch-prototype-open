import Foundation
import WatchConnectivity

final class Connectivity: NSObject, WCSessionDelegate {
    static let shared = Connectivity()
    var changed: (@MainActor () -> Void)?
    var received: (@MainActor (ReadingSession) -> Void)?
    var acknowledged: (@MainActor (UUID) -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor var isReady: Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return false }
        #if os(iOS)
        return WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
        #else
        return WCSession.default.isCompanionAppInstalled
        #endif
    }

    @MainActor func enqueue(_ reading: ReadingSession) {
        guard isReady, let data = try? JSONEncoder().encode(reading) else { return }
        let session = WCSession.default
        let id = reading.id.uuidString
        guard !session.outstandingUserInfoTransfers.contains(where: { $0.userInfo["id"] as? String == id }) else { return }
        session.transferUserInfo(["record": data, "id": id])
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in changed?() }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in changed?() }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let data = userInfo["record"] as? Data,
              let record = try? JSONDecoder().decode(ReadingSession.self, from: data) else { return }
        Task { @MainActor in received?(record) }
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard error == nil, let rawID = userInfoTransfer.userInfo["id"] as? String,
              let id = UUID(uuidString: rawID) else { return }
        Task { @MainActor in acknowledged?(id) }
    }

    #if os(iOS)
    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in changed?() }
    }
    func sessionDidBecomeInactive(_ session: WCSession) { }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #else
    func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        Task { @MainActor in changed?() }
    }
    #endif
}
