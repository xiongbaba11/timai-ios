import Foundation

public enum AppGroupConstants {
    public static let appGroupID = "group.io.xiongbaba.timai"
    public static let bundleID = "io.xiongbaba.timai"
    public static let screenExtensionBundleID = "io.xiongbaba.timai.screen"
    public static let intentExtensionBundleID = "io.xiongbaba.timai.intent"

    public static let databaseFileName = "timai.sqlite"
    public static let latestFrameFileName = "latest_frame.jpg"
    public static let backupFileExtension = "timaibak"

    public static let localSocketHost = "127.0.0.1"
    public static let localSocketPort: UInt16 = 49281

    // Darwin notifications for lightweight cross-process signaling
    public static let darwinFrameReady = "io.xiongbaba.timai.frameReady"
    public static let darwinQuickResultReady = "io.xiongbaba.timai.quickResultReady"
    public static let darwinBroadcastStopped = "io.xiongbaba.timai.broadcastStopped"

    public static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    public static var databaseURL: URL {
        if let container = sharedContainerURL {
            return container.appendingPathComponent(databaseFileName)
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent(databaseFileName)
    }

    public static var latestFrameURL: URL {
        let base = sharedContainerURL ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent(latestFrameFileName)
    }

    public enum DefaultsKey {
        public static let examQuestionCount = "tm.examQuestionCount"
        public static let scanResultCount = "tm.scanResultCount"
        public static let perfLevel = "tm.perfLevel"
        public static let outputMode = "tm.outputMode"
        public static let selectedBankIDs = "tm.selectedBankIDs"
        public static let autoShowAnswerInPractice = "tm.autoShowAnswerInPractice"
        public static let cameraLockEnabled = "tm.cameraLockEnabled"

        // PiP styling
        public static let pipBackgroundHex = "tm.pip.bgHex"
        public static let pipQuestionHex = "tm.pip.qHex"
        public static let pipAnswerHex = "tm.pip.aHex"
        public static let pipQuestionMaxLines = "tm.pip.qMaxLines"
        public static let pipAnswerMaxLines = "tm.pip.aMaxLines"
        public static let pipAnswerFontRatio = "tm.pip.ansFontRatio"

        // Cross-process quick search snapshot
        public static let latestQuickQuestion = "tm.quick.latestQuestion"
        public static let latestQuickAnswer = "tm.quick.latestAnswer"
        public static let latestQuickTimestamp = "tm.quick.latestTimestamp"

        // Optional BYOK AI settings (disabled by default -> zero network calls)
        public static let aiEnabled = "tm.ai.enabled"
        public static let aiBaseURL = "tm.ai.baseURL"
        public static let aiModel = "tm.ai.model"

        // Broadcast status heartbeat
        public static let broadcastLastActive = "tm.broadcast.lastActive"
    }

    public static func postDarwinNotification(_ name: String) {
        let cfName = CFNotificationName(name as CFString)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            cfName,
            nil,
            nil,
            true
        )
    }
}
