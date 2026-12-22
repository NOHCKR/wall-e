import Foundation

struct WallpaperEngineProject {
    let title: String?
    let description: String?
    let rawType: String
    let file: String?
    let preview: String?
    let properties: [WallpaperPropertyDefinition]
}

enum ProjectJSONParser {
    /// Parses a Wallpaper Engine `project.json` file if present inside `folderURL`.
    static func parse(in folderURL: URL) -> WallpaperEngineProject? {
        let projectFile = folderURL.appendingPathComponent("project.json")
        guard FileManager.default.fileExists(atPath: projectFile.path),
              let data = try? Data(contentsOf: projectFile),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let title = (root["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = (root["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawType = ((root["type"] as? String) ?? "web").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let file = (root["file"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = (root["preview"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        var parsedProperties: [WallpaperPropertyDefinition] = []
        if let general = root["general"] as? [String: Any],
           let propsDict = general["properties"] as? [String: Any] {
            for (key, rawVal) in propsDict {
                guard let dict = rawVal as? [String: Any],
                      let def = parseProperty(key: key, dict: dict) else {
                    continue
                }
                parsedProperties.append(def)
            }
        }

        parsedProperties.sort {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending
        }

        return WallpaperEngineProject(
            title: title?.isEmpty == false ? title : nil,
            description: description?.isEmpty == false ? description : nil,
            rawType: rawType,
            file: file?.isEmpty == false ? file : nil,
            preview: preview?.isEmpty == false ? preview : nil,
            properties: parsedProperties
        )
    }

    private static func parseProperty(key: String, dict: [String: Any]) -> WallpaperPropertyDefinition? {
        let rawKind = ((dict["type"] as? String) ?? "").lowercased()
        let kind: WallpaperPropertyKind
        switch rawKind {
        case "slider": kind = .slider
        case "bool", "boolean": kind = .bool
        case "color": kind = .color
        case "combo", "select": kind = .combo
        case "textinput", "string": kind = .textinput
        case "file", "directory": kind = .file
        case "text": kind = .text
        default:
            // Skip unsupported or empty metadata-only entries
            return nil
        }

        let order = parseInt(dict["order"]) ?? 999
        let rawText = (dict["text"] as? String) ?? key
        let cleanLabel = formatLabel(rawText, fallbackKey: key)
        let condition = (dict["condition"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        switch kind {
        case .slider:
            let minVal = parseDouble(dict["min"]) ?? 0.0
            let maxVal = parseDouble(dict["max"]) ?? 100.0
            let defVal = parseDouble(dict["value"]) ?? minVal
            let isFraction = (dict["fraction"] as? Bool) ?? false
            let precision = parseInt(dict["precision"]) ?? (isFraction ? 2 : 0)
            let explicitStep = parseDouble(dict["step"])
            let computedStep: Double
            if let explicitStep, explicitStep > 0 {
                computedStep = explicitStep
            } else if isFraction || precision > 0 || (maxVal - minVal) <= 5.0 {
                computedStep = pow(10.0, -Double(max(precision, 1)))
            } else {
                computedStep = 1.0
            }

            return WallpaperPropertyDefinition(
                key: key,
                label: cleanLabel,
                kind: .slider,
                order: order,
                defaultValue: .number(defVal),
                min: minVal,
                max: max(maxVal, minVal + computedStep),
                step: computedStep,
                precision: precision,
                options: [],
                condition: condition
            )

        case .bool:
            let defBool = parseBool(dict["value"]) ?? false
            return WallpaperPropertyDefinition(
                key: key,
                label: cleanLabel,
                kind: .bool,
                order: order,
                defaultValue: .bool(defBool),
                min: nil,
                max: nil,
                step: nil,
                precision: nil,
                options: [],
                condition: condition
            )

        case .color:
            let defColor = (dict["value"] as? String) ?? "0.3 0.55 1.0"
            return WallpaperPropertyDefinition(
                key: key,
                label: cleanLabel,
                kind: .color,
                order: order,
                defaultValue: .string(defColor),
                min: nil,
                max: nil,
                step: nil,
                precision: nil,
                options: [],
                condition: condition
            )

        case .combo:
            var options: [WallpaperComboOption] = []
            if let rawOptions = dict["options"] as? [[String: Any]] {
                for opt in rawOptions {
                    let rawOptVal = stringify(opt["value"]) ?? ""
                    let rawOptLabel = (opt["label"] as? String) ?? rawOptVal
                    options.append(WallpaperComboOption(
                        label: stripHTML(rawOptLabel),
                        value: rawOptVal
                    ))
                }
            }
            let defStr = stringify(dict["value"]) ?? options.first?.value ?? ""
            return WallpaperPropertyDefinition(
                key: key,
                label: cleanLabel,
                kind: .combo,
                order: order,
                defaultValue: .string(defStr),
                min: nil,
                max: nil,
                step: nil,
                precision: nil,
                options: options,
                condition: condition
            )

        case .textinput:
            let defStr = stringify(dict["value"]) ?? ""
            return WallpaperPropertyDefinition(
                key: key,
                label: cleanLabel,
                kind: .textinput,
                order: order,
                defaultValue: .string(defStr),
                min: nil,
                max: nil,
                step: nil,
                precision: nil,
                options: [],
                condition: condition
            )

        case .file:
            let defStr = stringify(dict["value"]) ?? ""
            return WallpaperPropertyDefinition(
                key: key,
                label: cleanLabel,
                kind: .file,
                order: order,
                defaultValue: .string(defStr),
                min: nil,
                max: nil,
                step: nil,
                precision: nil,
                options: [],
                condition: condition
            )

        case .text:
            return WallpaperPropertyDefinition(
                key: key,
                label: cleanLabel,
                kind: .text,
                order: order,
                defaultValue: .string(cleanLabel),
                min: nil,
                max: nil,
                step: nil,
                precision: nil,
                options: [],
                condition: condition
            )
        }
    }

    // MARK: - Condition Evaluator (e.g. "enableglow.value == true", "mode.value != 'off'")

    static func isPropertyVisible(
        _ prop: WallpaperPropertyDefinition,
        item: WallpaperItem
    ) -> Bool {
        guard let condition = prop.condition?.trimmingCharacters(in: .whitespacesAndNewlines),
              !condition.isEmpty else {
            return true
        }

        // Split OR clauses (||)
        let orParts = condition.components(separatedBy: "||")
        for orPart in orParts {
            // Split AND clauses (&&)
            let andParts = orPart.components(separatedBy: "&&")
            let allTrue = andParts.allSatisfy { clause in
                evaluateSimpleClause(clause.trimmingCharacters(in: .whitespacesAndNewlines), item: item)
            }
            if allTrue { return true }
        }
        return false
    }

    private static func evaluateSimpleClause(_ rawClause: String, item: WallpaperItem) -> Bool {
        var clause = rawClause
        while clause.hasPrefix("(") && clause.hasSuffix(")") {
            clause = String(clause.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let operators = ["===", "!==", "==", "!=", ">=", "<=", ">", "<"]
        for op in operators {
            if let range = clause.range(of: op) {
                let lhsRaw = String(clause[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let rhsRaw = String(clause[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

                guard let lhsValue = resolveOperandValue(lhsRaw, item: item) else { return true }
                let rhsClean = rhsRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))

                switch op {
                case "==", "===":
                    return matchesEquality(lhs: lhsValue, rhsString: rhsClean)
                case "!=", "!==":
                    return !matchesEquality(lhs: lhsValue, rhsString: rhsClean)
                case ">=":
                    return lhsValue.numberValue >= (Double(rhsClean) ?? 0)
                case "<=":
                    return lhsValue.numberValue <= (Double(rhsClean) ?? 0)
                case ">":
                    return lhsValue.numberValue > (Double(rhsClean) ?? 0)
                case "<":
                    return lhsValue.numberValue < (Double(rhsClean) ?? 0)
                default:
                    return true
                }
            }
        }

        // Unary boolean expression: "foo.value" or "!foo.value"
        let negated = clause.hasPrefix("!")
        let expr = negated ? String(clause.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : clause
        if let val = resolveOperandValue(expr, item: item) {
            return negated ? !val.boolValue : val.boolValue
        }

        // Default visible if expression uses exotic syntax
        return true
    }

    private static func resolveOperandValue(_ expr: String, item: WallpaperItem) -> WallpaperPropertyValue? {
        let key: String
        if expr.hasSuffix(".value") {
            key = String(expr.dropLast(".value".count))
        } else {
            key = expr
        }
        guard let prop = item.properties.first(where: { $0.key == key }) else { return nil }
        return item.effectiveValue(for: prop)
    }

    private static func matchesEquality(lhs: WallpaperPropertyValue, rhsString: String) -> Bool {
        let lowered = rhsString.lowercased()
        if lowered == "true" || lowered == "false" {
            return lhs.boolValue == (lowered == "true")
        }
        if let num = Double(rhsString) {
            if case .number(let n) = lhs {
                return abs(n - num) < 0.0001
            }
        }
        return lhs.stringValue.caseInsensitiveCompare(rhsString) == .orderedSame
    }

    // MARK: - Formatting & Type Coercion Helpers

    private static func formatLabel(_ raw: String, fallbackKey: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "ui_browse_properties_scheme_color" {
            return "Scheme Color"
        }
        let cleaned = stripHTML(trimmed)
        if cleaned.isEmpty {
            return fallbackKey
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
        return cleaned
    }

    private static func stripHTML(_ input: String) -> String {
        var out = input.replacingOccurrences(of: "<br\\s*/?>", with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "&nbsp;", with: " ")
        out = out.replacingOccurrences(of: "&amp;", with: "&")
        out = out.replacingOccurrences(of: "&lt;", with: "<")
        out = out.replacingOccurrences(of: "&gt;", with: ">")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseInt(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d) }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let i = value as? Int { return i != 0 }
        if let s = value as? String {
            let l = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if l == "true" || l == "1" { return true }
            if l == "false" || l == "0" { return false }
        }
        return nil
    }

    private static func stringify(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let b = value as? Bool { return b ? "true" : "false" }
        if let i = value as? Int { return String(i) }
        if let d = value as? Double {
            return d.rounded() == d ? String(Int(d)) : String(d)
        }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
}
