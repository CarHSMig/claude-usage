import Foundation

/// Branch atual da pasta, lida direto do arquivo HEAD do git (sem rodar processo: o hook precisa ser rápido).
/// Worktrees (`.git` é um arquivo `gitdir: …`) são seguidas; HEAD destacado vira os 7 primeiros caracteres.
public func readGitBranch(cwd: String) -> String? {
    let fm = FileManager.default
    var dir = URL(fileURLWithPath: cwd).standardizedFileURL
    while true {
        let dotGit = dir.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: dotGit.path, isDirectory: &isDir) {
            let gitDir: URL
            if isDir.boolValue {
                gitDir = dotGit
            } else {
                guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
                      let line = text.split(separator: "\n").first, line.hasPrefix("gitdir:") else { return nil }
                let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                gitDir = path.hasPrefix("/") ? URL(fileURLWithPath: path) : dir.appendingPathComponent(path).standardizedFileURL
            }
            guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
            let value = head.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("ref:") {
                let ref = value.dropFirst("ref:".count).trimmingCharacters(in: .whitespaces)
                return ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            }
            return value.isEmpty ? nil : String(value.prefix(7))
        }
        let parent = dir.deletingLastPathComponent()
        if parent.path == dir.path { return nil }
        dir = parent
    }
}
