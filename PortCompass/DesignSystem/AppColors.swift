import SwiftUI
import UIKit

/// 低彩度ベースと高視認性セマンティックカラーを分離した実色カラーパレット
enum AppColors {
    // MARK: - Surface & Border (Solid Neutral Scale)
    static let surfacePrimaryUI = UIColor(hex: 0xFFFFFF)
    static let surfaceSecondaryUI = UIColor(hex: 0xF4F6F9)
    static let borderSubtleUI = UIColor(hex: 0xDCE2EA)
    static let borderSelectedUI = UIColor(hex: 0x0F6CBD)

    static let surfacePrimary = Color(uiColor: surfacePrimaryUI)
    static let surfaceSecondary = Color(uiColor: surfaceSecondaryUI)
    static let borderSubtle = Color(uiColor: borderSubtleUI)
    static let borderSelected = Color(uiColor: borderSelectedUI)

    // MARK: - Typography
    static let textPrimaryUI = UIColor(hex: 0x182230)
    static let textSecondaryUI = UIColor(hex: 0x475467)
    static let textMutedUI = UIColor(hex: 0x667085)

    static let textPrimary = Color(uiColor: textPrimaryUI)
    static let textSecondary = Color(uiColor: textSecondaryUI)
    static let textMuted = Color(uiColor: textMutedUI)

    // MARK: - Brand & Route Accent
    static let brandAccentUI = UIColor(hex: 0xF5A623)
    static let brandAccentBgUI = UIColor(hex: 0xFFF4DC)
    static let routeCyclingUI = UIColor(hex: 0x0F6CBD)
    static let routeWalkingUI = UIColor(hex: 0x526071)

    static let brandAccent = Color(uiColor: brandAccentUI)
    static let brandAccentBg = Color(uiColor: brandAccentBgUI)
    static let routeCycling = Color(uiColor: routeCyclingUI)
    static let routeWalking = Color(uiColor: routeWalkingUI)

    // MARK: - Stock & Fare Semantic Colors
    static let stockSafeUI = UIColor(hex: 0x15803D)
    static let stockSafeBgUI = UIColor(hex: 0xDCFCE7)

    static let stockWarningUI = UIColor(hex: 0xB45309)
    static let stockWarningBgUI = UIColor(hex: 0xFEF3C7)

    static let stockUnavailableUI = UIColor(hex: 0x94A3B8)
    static let stockUnavailableBgUI = UIColor(hex: 0xF1F5F9)

    static let stockSafe = Color(uiColor: stockSafeUI)
    static let stockSafeBg = Color(uiColor: stockSafeBgUI)
    static let stockWarning = Color(uiColor: stockWarningUI)
    static let stockWarningBg = Color(uiColor: stockWarningBgUI)
    static let stockUnavailable = Color(uiColor: stockUnavailableUI)
    static let stockUnavailableBg = Color(uiColor: stockUnavailableBgUI)

    // MARK: - Explore 4-Category Deep Tone Palette
    static let categoryParkUI = UIColor(hex: 0x0F766E)
    static let categoryShoppingUI = UIColor(hex: 0xC2410C)
    static let categoryLeisureUI = UIColor(hex: 0x6D28D9)
    static let categorySightseeingUI = UIColor(hex: 0xBE123C)

    static func categoryUIColor(_ category: ExploreCategory) -> UIColor {
        switch category {
        case .park: return categoryParkUI
        case .shopping: return categoryShoppingUI
        case .leisure: return categoryLeisureUI
        case .sightseeing: return categorySightseeingUI
        }
    }

    static func categoryColor(_ category: ExploreCategory) -> Color {
        Color(uiColor: categoryUIColor(category))
    }

    // MARK: - Map Polygon Overlay
    static let mapOuterMaskUI = UIColor(red: 0.12, green: 0.16, blue: 0.22, alpha: 0.32)
    static let isochroneStrokeUI = UIColor(hex: 0x0F6CBD)
}

private extension UIColor {
    convenience init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}
