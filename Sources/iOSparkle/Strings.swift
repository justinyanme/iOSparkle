import Foundation

struct Strings {
    enum Language: String, CaseIterable {
        case en
        case zhHans = "zh-Hans"
        case zhHant = "zh-Hant"
    }

    enum Key: CaseIterable {
        case updateAvailable, later, update, reinstall, checkNow, checking, checkingDescription
        case updateDescription, upToDate, upToDateDescription, incompatibleOS, requiresOS
        case simulator, simulatorDescription, unavailable, unavailableDescription, idleDescription
        case developerUpdates, localBuild, channelFeed, version, build, bundleID, installedBuild
        case publishedAt, minimumOS, downloadSize, commit, copyFullCommit, copyShortCommit, copied
        case openChannelPage, channelOpenFailed, dismissedBuild, resetDismissedUpdate, none, unknown
    }

    let language: Language

    init(language: Language = resolveLanguage(
        bundleLocalizations: Bundle.main.preferredLocalizations,
        preferredLanguages: Locale.preferredLanguages
    )) {
        self.language = language
    }

    static func resolveLanguage(bundleLocalizations: [String], preferredLanguages: [String]) -> Language {
        bundleLocalizations.lazy.compactMap(match).first
            ?? preferredLanguages.lazy.compactMap(match).first
            ?? .en
    }

    private static func match(_ identifier: String) -> Language? {
        let subtags = identifier.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-")
        switch subtags.first {
        case "en": return .en
        case "zh":
            let languageTags = subtags.dropFirst().prefix { $0.count > 1 }
            if languageTags.contains("hant") { return .zhHant }
            if languageTags.contains("hans") { return .zhHans }
            let traditionalRegions: Set<Substring> = ["tw", "hk", "mo"]
            return languageTags.contains(where: traditionalRegions.contains) ? .zhHant : .zhHans
        default: return nil
        }
    }

    subscript(key: Key) -> String {
        guard let translation = Self.translations[key] else {
            preconditionFailure("Missing iOSparkle translation for \(key)")
        }
        switch language {
        case .en: return translation.en
        case .zhHans: return translation.zhHans
        case .zhHant: return translation.zhHant
        }
    }

    func requiresOS(_ version: String) -> String {
        String(format: self[.requiresOS], version)
    }

    func installedBuild(_ build: String) -> String {
        String(format: self[.installedBuild], build)
    }

    private static let translations: [Key: (en: String, zhHans: String, zhHant: String)] = [
        .updateAvailable: ("Update Available", "发现新版本", "有可用更新"),
        .later: ("Later", "稍后", "稍後"),
        .update: ("Update", "更新", "更新"),
        .reinstall: ("Reinstall", "重新安装", "重新安裝"),
        .checkNow: ("Check Now", "立即检查", "立即檢查"),
        .checking: ("Checking…", "正在检查…", "正在檢查…"),
        .checkingDescription: ("Checking the Channel Feed…", "正在检查频道更新…", "正在檢查頻道更新…"),
        .updateDescription: ("A newer build is ready to install.", "较新的构建已可安装。", "較新的組建已可安裝。"),
        .upToDate: ("Up to Date", "已是最新版本", "已是最新版本"),
        .upToDateDescription: ("You can reinstall the build from this Channel.", "你可以重新安装此频道提供的构建。", "你可以重新安裝此頻道提供的組建。"),
        .incompatibleOS: ("Incompatible OS", "系统版本不兼容", "系統版本不相容"),
        .requiresOS: ("Requires iOS %@ or later", "需要 iOS %@ 或更高版本", "需要 iOS %@ 或更新版本"),
        .simulator: ("Simulator", "模拟器", "模擬器"),
        .simulatorDescription: ("The Simulator can’t install builds wirelessly.", "模拟器不支持无线安装。", "模擬器不支援無線安裝。"),
        .unavailable: ("Unavailable", "暂不可用", "暫時無法使用"),
        .unavailableDescription: ("The Channel Feed is unavailable. Try checking again.", "频道更新列表暂不可用，请重试。", "頻道更新清單暫時無法使用，請再試一次。"),
        .idleDescription: ("The Channel Feed hasn’t been loaded yet.", "尚未加载频道更新列表。", "尚未載入頻道更新清單。"),
        .developerUpdates: ("Developer Updates", "开发版更新", "開發版更新"),
        .localBuild: ("Installed Build", "已安装构建", "已安裝組建"),
        .channelFeed: ("Channel Feed", "频道更新列表", "頻道更新清單"),
        .version: ("Version", "版本", "版本"),
        .build: ("Build", "构建编号", "組建編號"),
        .bundleID: ("Bundle ID", "Bundle ID", "Bundle ID"),
        .installedBuild: ("Installed: %@", "已安装：%@", "已安裝：%@"),
        .publishedAt: ("Published", "发布时间", "發佈時間"),
        .minimumOS: ("Minimum iOS", "最低 iOS 版本", "最低 iOS 版本"),
        .downloadSize: ("Download Size", "下载大小", "下載大小"),
        .commit: ("Commit", "提交", "提交"),
        .copyFullCommit: ("Copy Full Commit", "复制完整提交哈希", "複製完整提交雜湊"),
        .copyShortCommit: ("Copy Short Commit", "复制短提交哈希", "複製簡短提交雜湊"),
        .copied: ("Copied", "已复制", "已複製"),
        .openChannelPage: ("Open Channel Page", "打开频道页面", "開啟頻道頁面"),
        .channelOpenFailed: ("Couldn’t open the Channel page.", "无法打开频道页面。", "無法開啟頻道頁面。"),
        .dismissedBuild: ("Dismissed Build", "已忽略构建", "已略過組建"),
        .resetDismissedUpdate: ("Reset Dismissed Update", "重置已忽略更新", "重設已略過的更新"),
        .none: ("None", "无", "無"),
        .unknown: ("Unknown", "未知", "未知"),
    ]
}
