import Foundation

struct FarePolicy: Sendable, Equatable {
    let baseMinutes: Int
    let baseYen: Int
    let extensionUnitMinutes: Int
    let extensionUnitYen: Int
    let max12HourYen: Int
    /// 次段階の課金境界までこの秒数以内であれば注意喚起を行う
    let nearTierThresholdSeconds: TimeInterval

    /// 東京都内の標準電動アシスト自転車料金体系
    static let tokyoStandard = FarePolicy(
        baseMinutes: 30,
        baseYen: 160,
        extensionUnitMinutes: 15,
        extensionUnitYen: 160,
        max12HourYen: 2500,
        nearTierThresholdSeconds: 180
    )
}

struct FareCalculator: Sendable {
    let policy: FarePolicy

    init(policy: FarePolicy = .tokyoStandard) {
        self.policy = policy
    }

    func estimate(rideDurationSeconds: TimeInterval) -> FareEstimate {
        guard rideDurationSeconds > 0 else {
            return FareEstimate(estimatedYen: 0, isNearNextTier: false, nextTierYen: nil)
        }

        let blockMinutes = 12 * 60
        let totalMinutes = Int(ceil(rideDurationSeconds / 60.0))
        let completedBlocks = (totalMinutes - 1) / blockMinutes
        let minutesInCurrentBlock = totalMinutes - completedBlocks * blockMinutes

        let (currentBlockRawYen, currentTierEndMinutesInBlock) = calculateBlockFare(
            minutes: minutesInCurrentBlock,
            isFirstBlock: completedBlocks == 0
        )

        let currentBlockYen = min(currentBlockRawYen, policy.max12HourYen)
        let totalYen = completedBlocks * policy.max12HourYen + currentBlockYen

        // 上限到達済みの場合は次段階への警告を出さない
        guard currentBlockYen < policy.max12HourYen else {
            return FareEstimate(estimatedYen: totalYen, isNearNextTier: false, nextTierYen: nil)
        }

        let tierEndTotalSeconds = TimeInterval((completedBlocks * blockMinutes + currentTierEndMinutesInBlock) * 60)
        let remainingSeconds = tierEndTotalSeconds - rideDurationSeconds

        if remainingSeconds <= policy.nearTierThresholdSeconds {
            let nextBlockYen = min(currentBlockRawYen + policy.extensionUnitYen, policy.max12HourYen)
            let nextTotalYen = completedBlocks * policy.max12HourYen + nextBlockYen
            return FareEstimate(estimatedYen: totalYen, isNearNextTier: true, nextTierYen: nextTotalYen)
        }

        return FareEstimate(estimatedYen: totalYen, isNearNextTier: false, nextTierYen: nil)
    }

    private func calculateBlockFare(minutes: Int, isFirstBlock: Bool) -> (rawYen: Int, tierEndMinutes: Int) {
        if isFirstBlock {
            if minutes <= policy.baseMinutes {
                return (policy.baseYen, policy.baseMinutes)
            }
            let extraMinutes = minutes - policy.baseMinutes
            let units = Int(ceil(Double(extraMinutes) / Double(policy.extensionUnitMinutes)))
            let rawYen = policy.baseYen + units * policy.extensionUnitYen
            let tierEnd = policy.baseMinutes + units * policy.extensionUnitMinutes
            return (rawYen, tierEnd)
        } else {
            let units = Int(ceil(Double(minutes) / Double(policy.extensionUnitMinutes)))
            let rawYen = units * policy.extensionUnitYen
            let tierEnd = units * policy.extensionUnitMinutes
            return (rawYen, tierEnd)
        }
    }
}
