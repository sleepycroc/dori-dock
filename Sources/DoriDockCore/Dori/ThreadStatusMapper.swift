public enum ThreadStatusMapper {
    public static func status(
        laneStatus: LaneRecord.Status?,
        lastReportKind: LaneReport.Kind?,
        lastMessageRole: MessageRole? = nil
    ) -> ThreadStatus {
        switch laneStatus {
        case nil:
            return lastMessageRole == .dori ? .waiting : .working
        case .closed, .verifiedDone:
            return .done
        case .working, .paused, .doneClaimed, .notDone:
            switch lastReportKind {
            case .done: return .done
            case .blocker, .question, .halted: return .waiting
            case .milestone, nil: return .working
            }
        }
    }
}
