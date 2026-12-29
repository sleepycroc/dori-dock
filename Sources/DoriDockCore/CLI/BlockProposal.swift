import Foundation

extension DockRule {
    var summary: String {
        var parts = [name, when.rawValue]
        if let ids = conditions.senders { parts.append("from " + ids.joined(separator: ",")) }
        if let origins = conditions.origins { parts.append("in " + origins.joined(separator: ",")) }
        if let requester = conditions.requester { parts.append("requested by " + requester.rawValue) }
        parts.append("→ \(actionName)/\(placement.rawValue)")
        if !does.isEmpty { parts.append(does) }
        return parts.joined(separator: " ")
    }
}

extension BlockCommand {
    func proposal(_ profile: DoriProfile, _ blocks: DockBlocks) throws -> (BlockDraft.Change, String) {
        guard let op = operation else { throw Self.invalid }
        switch kind {
        case "rule":
            let original = profile.rules.first { $0.id == value("--rule") }
            if op == "add" {
                guard value("--rule") == nil else { throw Self.invalid }
            } else if original == nil { throw Self.invalid }
            let proposed = try rule(op, profile, original)
            let snapshot = DefaultRuleSnapshot(original: original, proposed: proposed, slack: profile.slack)
            return (.rule(original: original, proposed: proposed, snapshot: snapshot),
                    "\(op) rule \((proposed ?? original)?.summary ?? "")")
        case "view":
            var views = blocks.effectiveViews
            let text = try updateViews(op, &views, statuses: blocks.statuses)
            return (.views(original: blocks.effectiveViews, proposed: views), text)
        case "status":
            if op == "add" {
                try only(["--thread", "--name"])
                let status = try CustomStatus(name: require("--name"))
                return (.status(original: nil, proposed: status), "add status \(status.name)")
            }
            guard let old = blocks.statuses.first(where: { $0.id == value("--status") }) else { throw Self.invalid }
            if op == "remove" {
                try only(["--thread", "--status"])
                return (.status(original: old, proposed: nil), "remove status \(old.name)")
            }
            guard op == "rename" else { throw Self.invalid }
            try only(["--thread", "--status", "--name"])
            let new = try CustomStatus(id: old.id, name: require("--name"))
            return (.status(original: old, proposed: new), "rename status \(old.name) to \(new.name)")
        default: throw Self.invalid
        }
    }

    private func rule(_ op: String, _ profile: DoriProfile, _ old: DockRule?) throws -> DockRule? {
        let base = ["--thread", "--rule"]
        if let old, let key = DefaultRule(rawValue: old.id) {
            guard ["edit", "disable", "enable"].contains(op) else { throw Self.invalid }
            try only(op == "edit" ? base + ["--placement", "--action"] : base)
            var preview = profile
            try preview.setDefaultRule(key, enabled: op == "edit" ? nil : op == "enable",
                                       action: value("--action"), placement: try value("--placement").map(parse))
            return preview.defaultRules.first { $0.id == old.id }
        }
        if var old, op != "edit" {
            try only(base)
            switch op {
            case "remove": return nil
            case "enable", "disable": old.enabled = op == "enable"; return old
            default: throw Self.invalid
            }
        }
        try only(base + ["--when", "--name", "--sender", "--origin", "--requester", "--action", "--placement", "--does"])
        let kind: DockEventKind = try parse(value("--when") ?? old?.when.rawValue ?? "")
        let action: DockRuleAction = try parse(value("--action") ?? old?.action.rawValue ?? "")
        var rule = old ?? DockRule(name: kind.rawValue, when: kind, action: action,
                                   placement: kind.rawValue.hasPrefix("github.") ? .newConversation : .slackDori,
                                   createdAt: Date())
        rule.when = kind
        rule.action = action
        if let name = value("--name") { rule.name = name }
        if let does = value("--does") { rule.does = does }
        if let placement = value("--placement") { rule.placement = try parse(placement) }
        if let senders = flags["--sender"] { rule.conditions.senders = senders }
        if let origins = flags["--origin"] { rule.conditions.origins = origins }
        if let requester = value("--requester") { rule.conditions.requester = try parse(requester) }
        return rule
    }

    private func parse<T: RawRepresentable>(_ text: String) throws -> T where T.RawValue == String {
        guard let value = T(rawValue: text) else { throw Self.invalid }
        return value
    }

    private func updateViews(_ op: String, _ views: inout [DockView], statuses: [CustomStatus]) throws -> String {
        let base = ["--thread", "--view"]
        let index: Int
        if op == "add" {
            guard value("--view") == nil else { throw Self.invalid }
            index = views.count
            views.append(try DockView(name: require("--name")))
        } else {
            guard let i = views.firstIndex(where: { $0.id == value("--view") }) else { throw Self.invalid }
            index = i
        }
        let name = views[index].name
        switch op {
        case "remove":
            try only(base)
            views.remove(at: index)
            return "remove view \(name)"
        case "move":
            try only(base + ["--position"])
            guard let position = Int(try require("--position")), (1...views.count).contains(position) else { throw Self.invalid }
            let item = views.remove(at: index)
            views.insert(item, at: position - 1)
            return "move view \(name) to position \(position)"
        case "rename":
            try only(base + ["--name"])
            views[index].name = try require("--name")
            return "rename view \(name) to \(views[index].name)"
        case "add", "edit":
            let options = ["--name","--placement","--status","--source","--label","--days","--group-by"]
            try only(base + options)
            if let name = value("--name") { views[index].name = name }
            if let values = flags["--placement"] { views[index].filter.placements = try values.map(parse) }
            if let values = flags["--source"] { views[index].filter.sources = try values.map(parse) }
            if let values = flags["--status"] {
                let allowed = ThreadStatus.allCases.map(\.rawValue) + statuses.map { "custom:" + $0.id }
                guard values.allSatisfy(allowed.contains) else { throw Self.invalid }
                views[index].filter.statuses = values
            }
            if let values = flags["--label"] { views[index].filter.labels = values }
            if let raw = value("--days") {
                guard let days = Int(raw), days > 0 else { throw Self.invalid }
                views[index].filter.lastDays = days
            }
            if let group = value("--group-by") { views[index].groupByLabelPrefix = group == "none" ? nil : group }
            let fields = options.compactMap { key in flags[key].map { "\(key.dropFirst(2))=\($0.joined(separator: ","))" } }
            return "\(op) view \(name) " + fields.joined(separator: " ")
        default: throw Self.invalid
        }
    }
}
