import Foundation

/// 界面语言：默认英文，可在工具栏切换为中文。视频只有中文版。
enum Lang {
    static let key = "appLanguage"
    static var isEN: Bool { (UserDefaults.standard.string(forKey: key) ?? "en") == "en" }
}

/// 按当前界面语言取文案
func tr(_ zh: String, _ en: String) -> String { Lang.isEN ? en : zh }
