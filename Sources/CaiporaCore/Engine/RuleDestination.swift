import Foundation

extension RuleEngine {
    /// Exclude outputs before the first action, including a rename that
    /// precedes a move. Another rule can still process the same destination.
    static func isOwnDestination(_ rule: Rule, path: String, depth: Int, root: String?) -> Bool {
        let source = (path as NSString).standardizingPath
        let watched = ((root ?? inferredRoot(path: path, depth: depth)) as NSString).standardizingPath
        func overlaps(_ output: String) -> Bool {
            guard output != watched, pathDepth(root: watched, path: output) != nil else { return false }
            // A rename of the output's parent would move the destination too.
            return pathDepth(root: output, path: source) != nil || pathDepth(root: source, path: output) != nil
        }
        for action in rule.actions {
            let relative = action.kind == .sortIntoSubfolder
            let supportsTokens = relative || action.kind == .moveToFolder || action.kind == .copyToFolder
            let oneWay = action.kind == .syncFolders && ActionExecutor.syncDirection(action) != .twoWay
            guard supportsTokens || oneWay || action.kind == .syncToFolder || action.kind == .makeAlias else { continue }
            let key = relative ? ActionParam.subfolder : (action.kind == .makeAlias ? ActionParam.aliasDestination : ActionParam.destination)
            guard let raw = action.params[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
            var target = (raw as NSString).standardizingPath
            if supportsTokens && target.contains("{") {
                // A fixed output tree stays excluded when its variable tail
                // changes (for example Archive/{year} on New Year's Day).
                let prefix = ((String(target.prefix { $0 != "{" }) + "_") as NSString).deletingLastPathComponent
                if !prefix.isEmpty, prefix != watched, relative || pathDepth(root: watched, path: prefix) != nil {
                    target = prefix
                } else {
                    if !relative, pathDepth(root: watched, path: target) == nil { continue }
                    let captures = TokenExpander.captureReferences(in: target).isEmpty ? [:] : namedCaptures(rule, path: path)
                    guard let expanded = try? TokenExpander.$captures.withValue(captures, operation: {
                        try TokenExpander.expand(target, path: path)
                    }) else { continue }
                    target = (expanded as NSString).standardizingPath
                }
            }
            if relative {
                // Sort is relative to each input's parent, at any depth.
                var parent = (source as NSString).deletingLastPathComponent
                while pathDepth(root: watched, path: parent) != nil {
                    let output = (parent as NSString).appendingPathComponent(target)
                    if overlaps(output) { return true }
                    if parent == watched { break }
                    parent = (parent as NSString).deletingLastPathComponent
                }
            } else if overlaps(target) {
                return true
            }
        }
        return false
    }
}
