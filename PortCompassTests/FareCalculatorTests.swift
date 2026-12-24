import Testing
@testable import PortCompass

@Suite("料金計算ロジック検証")
struct FareCalculatorTests {
    private let calculator = FareCalculator(policy: .tokyoStandard)

    @Test("0秒以下の場合は0円となる")
    func zeroDuration() {
        let result = calculator.estimate(rideDurationSeconds: 0)
        #expect(result.estimatedYen == 0)
        #expect(result.isNearNextTier == false)
        #expect(result.nextTierYen == nil)
    }

    @Test("30分以内は基本料金160円、28分以降は次段階の警告が有効となる")
    func baseTierAndNearThreshold() {
        let safeRide = calculator.estimate(rideDurationSeconds: 20 * 60)
        #expect(safeRide.estimatedYen == 160)
        #expect(safeRide.isNearNextTier == false)

        let nearThresholdRide = calculator.estimate(rideDurationSeconds: 28 * 60)
        #expect(nearThresholdRide.estimatedYen == 160)
        #expect(nearThresholdRide.isNearNextTier == true)
        #expect(nearThresholdRide.nextTierYen == 320)

        let exactBoundary = calculator.estimate(rideDurationSeconds: 30 * 60)
        #expect(exactBoundary.estimatedYen == 160)
        #expect(exactBoundary.isNearNextTier == true)
    }

    @Test("30分超過後は15分ごとに160円加算される")
    func extensionTiers() {
        #expect(calculator.estimate(rideDurationSeconds: 31 * 60).estimatedYen == 320)
        #expect(calculator.estimate(rideDurationSeconds: 45 * 60).estimatedYen == 320)
        #expect(calculator.estimate(rideDurationSeconds: 46 * 60).estimatedYen == 480)
    }

    @Test("12時間上限2500円および12時間超過時の次サイクル加算")
    func twelveHourCap() {
        let capped = calculator.estimate(rideDurationSeconds: 5 * 60 * 60)
        #expect(capped.estimatedYen == 2500)
        #expect(capped.isNearNextTier == false)
        #expect(capped.nextTierYen == nil)

        let exact12Hours = calculator.estimate(rideDurationSeconds: 12 * 60 * 60)
        #expect(exact12Hours.estimatedYen == 2500)

        let over12Hours = calculator.estimate(rideDurationSeconds: (12 * 60 + 1) * 60)
        #expect(over12Hours.estimatedYen == 2660)
    }
}
