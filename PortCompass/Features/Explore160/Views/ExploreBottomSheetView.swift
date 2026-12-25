import CoreLocation
import SwiftUI

struct ExploreBottomSheetView: View {
    @Bindable var viewModel: ExploreViewModel
    let currentCameraCenter: () -> CLLocationCoordinate2D
    @Environment(\.openURL) private var openURL
    @FocusState private var isBaseSearchFocused: Bool

    var body: some View {
        if viewModel.isSelectingBaseStation {
            baseStationPickerContent
        } else {
            spotExplorationContent
        }
    }

    // MARK: - 1. 拠点変更モード時の全国ポート検索・エリア切替パネル

    private var baseStationPickerContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.textMuted)

                TextField(
                    "全国のポート名・住所・駅名で検索（例：竹芝、浅草、横浜）",
                    text: Binding(
                        get: { viewModel.baseSearchText },
                        set: { newValue in
                            let center = currentCameraCenter()
                            Task { await viewModel.updateBaseSearchQuery(newValue, cameraCenter: center) }
                        }
                    )
                )
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.textPrimary)
                .focused($isBaseSearchFocused)
                .submitLabel(.search)
                .onSubmit {
                    Task { await viewModel.submitBaseAreaJump() }
                }

                if !viewModel.baseSearchText.isEmpty {
                    Button {
                        let center = currentCameraCenter()
                        Task { await viewModel.updateBaseSearchQuery("", cameraCenter: center) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(AppColors.textMuted)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(AppColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(AppColors.borderSubtle, lineWidth: 1)
            )
            .padding(.horizontal, 14)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    Text("エリア移動:")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppColors.textMuted)

                    ForEach(BaseAreaPreset.presets) { preset in
                        Button {
                            isBaseSearchFocused = false
                            Task { await viewModel.selectAreaPreset(preset) }
                        } label: {
                            Text(preset.title)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(AppColors.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(AppColors.surfacePrimary, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppColors.borderSubtle, lineWidth: 1))
                        }
                    }
                }
                .padding(.horizontal, 14)
            }

            if viewModel.basePickerListStations.isEmpty {
                Text("該当する貸出可能ポートが見つかりません。駅名を入力してEnterで地図移動できます。")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.textMuted)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.basePickerListStations) { station in
                            baseCandidateRow(station)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private func baseCandidateRow(_ station: Station) -> some View {
        let isCurrent = station.id == viewModel.baseStation?.id

        return Button {
            isBaseSearchFocused = false
            Task { await viewModel.setBaseStation(station) }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(station.name)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)

                        if isCurrent {
                            Text("選択中")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(AppColors.routeCycling)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppColors.surfaceSecondary, in: Capsule())
                        }
                    }

                    if let address = station.address, !address.isEmpty {
                        Text(address)
                            .font(.system(size: 11))
                            .foregroundStyle(AppColors.textMuted)
                            .lineLimit(1)
                    }
                }

                Spacer()

                StockBadgeView(
                    role: .rent(
                        count: station.bikesAvailable,
                        health: station.rentStockHealth
                    )
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(AppColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(
                        isCurrent ? AppColors.borderSelected : AppColors.borderSubtle,
                        lineWidth: isCurrent ? 1.5 : 1
                    )
            )
        }
    }

    // MARK: - 2. 通常時の160円探索スポット一覧

    private var spotExplorationContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            categoryTabs

            if viewModel.selectedCategories.isEmpty {
                Text("上のカテゴリを選択してください（複数選択可）")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else if viewModel.isLoading && viewModel.spots.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("22分圏内かつ返却ポートがあるスポットを抽出中...")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
            } else if let error = viewModel.errorMessage {
                Text(error)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.stockWarning)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
            } else if viewModel.spots.isEmpty {
                Text("選択中のカテゴリで返却枠のあるスポットが見つかりませんでした。")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 10) {
                            ForEach(viewModel.spots) { spot in
                                spotCard(spot)
                                    .id(spot.id)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 20)
                    }
                    .onChange(of: viewModel.listScrollRevision) { _, _ in
                        guard let targetID = viewModel.selectedSpotID else { return }
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(targetID, anchor: .top)
                        }
                    }
                }
            }
        }
    }

    private var categoryTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ExploreCategory.allCases) { category in
                    let isSelected = viewModel.selectedCategories.contains(category)
                    let themeColor = AppColors.categoryColor(category)

                    Button {
                        Task { await viewModel.toggleCategory(category) }
                    } label: {
                        HStack(spacing: 5) {
                            ExploreCategoryIconView(category: category, size: 12)
                                .foregroundStyle(isSelected ? AppColors.surfacePrimary : themeColor)

                            Text(category.title)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(isSelected ? AppColors.surfacePrimary : AppColors.textPrimary)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? themeColor : AppColors.surfacePrimary,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isSelected ? themeColor : AppColors.borderSubtle,
                                    lineWidth: 1
                                )
                        )
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func spotCard(_ spot: ExploreSpot) -> some View {
        let isSelected = spot.id == viewModel.selectedSpotID
        let categoryColor = AppColors.categoryColor(spot.category)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 7) {
                        Circle()
                            .fill(categoryColor)
                            .frame(width: 8, height: 8)

                        Text(spot.name)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                    }

                    if spot.qualificationTag != nil || spot.source.disclosureBadgeText != nil {
                        HStack(spacing: 6) {
                            if let qualification = spot.qualificationTag {
                                Text(qualification)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(AppColors.textMuted)
                                    .lineLimit(1)
                            }

                            if let badge = spot.source.disclosureBadgeText {
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(AppColors.routeCycling)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AppColors.surfaceSecondary, in: Capsule())
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Label("自転車 約\(spot.estimatedRideMinutes)分", systemImage: "bicycle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.routeCycling)

                        Label("ポートから徒歩\(Int(spot.walkToStationMeters))m", systemImage: "figure.walk")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppColors.textSecondary)
                    }
                }

                Spacer(minLength: 4)

                Text("¥160")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(AppColors.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppColors.brandAccentBg, in: Capsule())
            }

            Rectangle()
                .fill(AppColors.borderSubtle)
                .frame(height: 1)

            HStack(spacing: 8) {
                Image(systemName: "parkingsign.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.routeCycling)

                Text(spot.nearestReturnStation.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)

                Spacer()

                StockBadgeView(
                    role: .dropoff(
                        count: spot.nearestReturnStation.docksAvailable,
                        health: spot.nearestReturnStation.returnStockHealth
                    )
                )
            }

            if isSelected, let deepLink = viewModel.baseStation?.iosDeepLink {
                Button {
                    openURL(deepLink)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.forward.app.fill")
                        Text("公式アプリで拠点ポートを開く")
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppColors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(AppColors.brandAccent, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(12)
        .background(AppColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isSelected ? categoryColor : AppColors.borderSubtle,
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectSpot(spot)
        }
    }
}

private struct ExploreCategoryIconView: View {
    let category: ExploreCategory
    let size: CGFloat

    var body: some View {
        if category.usesFilledToriiSilhouette {
            FilledToriiShape()
                .frame(width: size, height: size)
        } else {
            Image(systemName: category.iconName)
                .font(.system(size: size - 1, weight: .bold))
        }
    }
}

private struct FilledToriiShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()

        p.addRoundedRect(
            in: CGRect(x: w * 0.05, y: h * 0.12, width: w * 0.90, height: h * 0.15),
            cornerSize: CGSize(width: w * 0.05, height: h * 0.05)
        )
        p.addRoundedRect(
            in: CGRect(x: w * 0.14, y: h * 0.39, width: w * 0.72, height: h * 0.12),
            cornerSize: CGSize(width: w * 0.04, height: h * 0.04)
        )
        p.addRect(CGRect(x: w * 0.44, y: h * 0.24, width: w * 0.12, height: h * 0.18))
        p.addRoundedRect(
            in: CGRect(x: w * 0.22, y: h * 0.24, width: w * 0.14, height: h * 0.68),
            cornerSize: CGSize(width: w * 0.03, height: h * 0.03)
        )
        p.addRoundedRect(
            in: CGRect(x: w * 0.64, y: h * 0.24, width: w * 0.14, height: h * 0.68),
            cornerSize: CGSize(width: w * 0.03, height: h * 0.03)
        )
        return p
    }
}
