import SwiftUI
import UIKit

struct RouteCandidateSheetView: View {
    var viewModel: SmartRouteViewModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if viewModel.isLoading {
                statusBanner(text: "リアルタイム在庫と最適ルートを計算中...", isError: false)
            } else if let error = viewModel.errorMessage {
                statusBanner(text: error, isError: true)
            } else if !viewModel.recommendations.isEmpty {
                recommendationCarousel
            }
        }
        .padding(.bottom, 8)
    }

    private var recommendationCarousel: some View {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(viewModel.recommendations.enumerated()), id: \.element.id) { index, item in
                            candidateCard(rank: index + 1, item: item)
                                .frame(width: 320)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
        }

    private func candidateCard(rank: Int, item: RouteRecommendation) -> some View {
        let isSelected = item.id == viewModel.selectedRecommendationID

        return VStack(alignment: .leading, spacing: 10) {
            // 上段：順位・合計時間・予想料金
            HStack(alignment: .firstTextBaseline) {
                Text("推奨 \(rank)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppColors.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppColors.brandAccentBg, in: Capsule())

                Text("合計 \(item.totalDurationMinutes)分")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(AppColors.textPrimary)

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("¥\(item.fareEstimate.estimatedYen)")
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(
                            item.fareEstimate.isNearNextTier ? AppColors.stockWarning : AppColors.routeCycling
                        )
                    if item.fareEstimate.isNearNextTier, let nextYen = item.fareEstimate.nextTierYen {
                        Text("信号待ちで¥\(nextYen)の可能性")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppColors.stockWarning)
                    }
                }
            }

            // 中段：三段式所要時間の内訳
            HStack(spacing: 6) {
                legPill(icon: "figure.walk", minutes: minutes(item.walkToPickupSeconds), isRide: false)
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(AppColors.textMuted)
                legPill(icon: "bicycle", minutes: minutes(item.rideSeconds), isRide: true)
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(AppColors.textMuted)
                legPill(icon: "figure.walk", minutes: minutes(item.walkFromDropoffSeconds), isRide: false)
                Spacer()
                Text("+借返2分")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AppColors.textMuted)
            }

            Divider().background(AppColors.borderSubtle)

            // 下段：借出・返却ポート名と在庫バッジ
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("借: \(item.pickupStation.name)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    StockBadgeView(
                        role: .rent(
                            count: item.pickupStation.bikesAvailable,
                            health: item.pickupStation.rentStockHealth
                        )
                    )
                }

                HStack {
                    Text("返: \(item.dropoffStation.name)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    StockBadgeView(
                        role: .dropoff(
                            count: item.dropoffStation.docksAvailable,
                            health: item.dropoffStation.returnStockHealth
                        )
                    )
                }
            }

            if isSelected, let deepLink = item.pickupStation.iosDeepLink {
                Button {
                    openURL(deepLink)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.forward.app.fill")
                        Text("公式アプリで貸出ポートを開く")
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppColors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(AppColors.brandAccent, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(12)
        .background(AppColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    isSelected ? AppColors.borderSelected : AppColors.borderSubtle,
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .shadow(color: .black.opacity(isSelected ? 0.12 : 0.06), radius: 8, y: 3)
        .onTapGesture {
            Task { await viewModel.selectRecommendation(item) }
        }
    }

    private func legPill(icon: String, minutes: Int, isRide: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text("\(minutes)分")
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(isRide ? AppColors.routeCycling : AppColors.textSecondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(AppColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 6))
    }

    private func statusBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            if !isError {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(AppColors.stockWarning)
            }
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isError ? AppColors.stockWarning : AppColors.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isError ? AppColors.stockWarningBg : AppColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(AppColors.borderSubtle, lineWidth: 1))
        .padding(.horizontal, 14)
    }

    private func minutes(_ seconds: TimeInterval) -> Int {
        max(1, Int(ceil(seconds / 60.0)))
    }
}
