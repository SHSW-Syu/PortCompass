import SwiftUI

enum StockBadgeRole {
    case rent(count: Int, health: StockHealth)
    case dropoff(count: Int, health: StockHealth)
}

struct StockBadgeView: View {
    let role: StockBadgeRole

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.system(size: 11, weight: .semibold))
            Text(labelText)
                .font(.system(size: 11, weight: .bold))
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(backgroundColor, in: Capsule())
    }

    private var health: StockHealth {
        switch role {
        case .rent(_, let h), .dropoff(_, let h):
            return h
        }
    }

    private var iconName: String {
        if health == .criticalLow {
            return "exclamationmark.triangle.fill"
        }
        switch role {
        case .rent: return "bicycle"
        case .dropoff: return "parkingsign.circle.fill"
        }
    }

    private var labelText: String {
        switch role {
        case .rent(let count, let h):
            return h == .criticalLow ? "貸出 残り1台" : "貸出可 \(count)台"
        case .dropoff(let count, let h):
            return h == .criticalLow ? "返却 残り1枠" : "返却可 \(count)枠"
        }
    }

    private var foregroundColor: Color {
        switch health {
        case .sufficient: return AppColors.stockSafe
        case .criticalLow: return AppColors.stockWarning
        case .unavailable: return AppColors.stockUnavailable
        }
    }

    private var backgroundColor: Color {
        switch health {
        case .sufficient: return AppColors.stockSafeBg
        case .criticalLow: return AppColors.stockWarningBg
        case .unavailable: return AppColors.stockUnavailableBg
        }
    }
}
