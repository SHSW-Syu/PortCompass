import SwiftUI

struct BaseStationBannerView: View {
    var viewModel: ExploreViewModel
    let onToggleBaseSelection: () -> Void

    var body: some View {
        HStack {
            if viewModel.isSelectingBaseStation {
                selectingModeBar
            } else if viewModel.isBannerExpanded {
                expandedDetailCard
            } else {
                collapsedCompactPill
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: viewModel.isBannerExpanded)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: viewModel.isSelectingBaseStation)
    }

    // MARK: - 1. 通常時：地図視界を妨げないコンパクトピル

    private var collapsedCompactPill: some View {
        Button {
            viewModel.toggleBannerExpanded()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "house.and.flag.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppColors.stockWarning)

                Text("160円圏・22分")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppColors.routeCycling)

                Rectangle()
                    .fill(AppColors.borderSubtle)
                    .frame(width: 1, height: 13)

                Text(viewModel.baseStation?.name ?? "拠点読込中...")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AppColors.textMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(AppColors.surfacePrimary, in: Capsule())
            .overlay(Capsule().strokeBorder(AppColors.borderSubtle, lineWidth: 1))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        }
    }

    // MARK: - 2. 展開時：拠点詳細・リアルタイム貸出在庫・拠点変更ボタン

    private var expandedDetailCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(AppColors.brandAccentBg)
                        .frame(width: 34, height: 34)
                    Image(systemName: "house.and.flag.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AppColors.stockWarning)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("出発拠点（片道22分・160円安心圏）")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AppColors.routeCycling)

                        if viewModel.isochrone?.isFallbackSample == true {
                            Text("サンプル形状")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(AppColors.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppColors.surfaceSecondary, in: Capsule())
                        }
                    }

                    Text(viewModel.baseStation?.name ?? "拠点ポートを読み込み中...")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AppColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Button {
                    viewModel.toggleBannerExpanded()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppColors.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(AppColors.surfaceSecondary, in: Circle())
                }
            }

            Rectangle()
                .fill(AppColors.borderSubtle)
                .frame(height: 1)

            HStack {
                if let base = viewModel.baseStation {
                    StockBadgeView(
                        role: .rent(
                            count: base.bikesAvailable,
                            health: base.rentStockHealth
                        )
                    )
                    if let address = base.address, !address.isEmpty {
                        Text(address)
                            .font(.system(size: 11))
                            .foregroundStyle(AppColors.textMuted)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button(action: onToggleBaseSelection) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .bold))
                        Text("拠点を変更")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(AppColors.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(AppColors.brandAccent, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(AppColors.borderSubtle, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
    }

    // MARK: - 3. 拠点変更モード時のガイドバー

    private var selectingModeBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.tap.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.surfacePrimary)

            Text("地図上のポートをタップして拠点を選択")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(AppColors.surfacePrimary)
                .lineLimit(1)

            Spacer()

            Button(action: onToggleBaseSelection) {
                Text("キャンセル")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppColors.routeCycling)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AppColors.surfacePrimary, in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(AppColors.routeCycling, in: Capsule())
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }
}
