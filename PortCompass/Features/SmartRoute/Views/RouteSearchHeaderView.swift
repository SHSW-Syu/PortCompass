import SwiftUI

struct RouteSearchHeaderView: View {
    @Bindable var viewModel: SmartRouteViewModel
    @FocusState private var focusedField: SearchFieldFocus?

    private let rowHeight: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(spacing: 0) {
                    searchRow(
                        icon: "circle.fill",
                        iconColor: AppColors.routeWalking,
                        placeholder: "出発地を入力（例：大塚駅）",
                        text: Binding(
                            get: { viewModel.originText },
                            set: { viewModel.onQueryChanged(text: $0, field: .origin) }
                        ),
                        field: .origin
                    )

                    Rectangle()
                        .fill(AppColors.borderSubtle)
                        .frame(height: 1)

                    searchRow(
                        icon: "mappin.circle.fill",
                        iconColor: AppColors.routeCycling,
                        placeholder: "目的地を入力（例：池袋駅東口）",
                        text: Binding(
                            get: { viewModel.destinationText },
                            set: { viewModel.onQueryChanged(text: $0, field: .destination) }
                        ),
                        field: .destination
                    )
                }

                VStack(spacing: 1) {
                    Button {
                        Task { await viewModel.swapEndpoints() }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppColors.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(AppColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .frame(width: 36, height: rowHeight)

                    Button {
                        focusedField = nil
                        Task { await viewModel.submitManualSearch(forceRefresh: true) }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(AppColors.textPrimary)
                            .frame(width: 34, height: 34)
                            .background(AppColors.brandAccent, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .frame(width: 36, height: rowHeight)
                }
            }
            .padding(.horizontal, 12)
            .background(AppColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(AppColors.borderSubtle, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.08), radius: 10, y: 4)

            // クイック検証用プリセット
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text("クイック試算:")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppColors.textSecondary)

                    ForEach(DemoRoutePreset.presets) { preset in
                        Button {
                            focusedField = nil
                            Task { await viewModel.applyPreset(preset) }
                        } label: {
                            Text(preset.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppColors.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(AppColors.surfacePrimary, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppColors.borderSubtle, lineWidth: 1))
                        }
                    }
                }
            }

            if !viewModel.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(viewModel.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                        Button {
                            focusedField = nil
                            Task { await viewModel.selectSuggestion(suggestion) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AppColors.textPrimary)
                                if !suggestion.subtitle.isEmpty {
                                    Text(suggestion.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundStyle(AppColors.textMuted)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                        }

                        if index < viewModel.suggestions.count - 1 {
                            Rectangle()
                                .fill(AppColors.borderSubtle)
                                .frame(height: 1)
                        }
                    }
                }
                .background(AppColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppColors.borderSubtle, lineWidth: 1))
                .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .onChange(of: focusedField) { _, newValue in
            if let newValue {
                viewModel.activeField = newValue
            }
        }
        .onChange(of: viewModel.activeField) { _, newValue in
            if newValue == nil {
                focusedField = nil
            }
        }
    }

    private func searchRow(
        icon: String,
        iconColor: Color,
        placeholder: String,
        text: Binding<String>,
        field: SearchFieldFocus
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 18, height: 18)
                .onTapGesture {
                    focusedField = field
                }

            TextField(placeholder, text: text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AppColors.textPrimary)
                .focused($focusedField, equals: field)
                .submitLabel(.search)
                .onSubmit {
                    focusedField = nil
                    Task { await viewModel.submitManualSearch() }
                }

            if !text.wrappedValue.isEmpty {
                Button {
                    viewModel.onQueryChanged(text: "", field: field)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(AppColors.textMuted)
                        .frame(width: 20, height: 20)
                }
            }
        }
        .frame(height: rowHeight)
        .contentShape(Rectangle())
    }
}
