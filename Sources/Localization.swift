import Foundation

/// Text in the language chosen by macOS. The key is the English text; see Resources/*.lproj.
func L(_ key: String, _ args: String...) -> String {
    let s = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    return args.isEmpty ? s : String(format: s, arguments: args)
}

/// Settings and history written by the private versions that came before 1.0.0 are kept.
/// The old files stay where they were.
func migrateLegacyData() {
    let d = UserDefaults.standard, files = FileManager.default, support = URL.applicationSupportDirectory
    let old = ["Alta": "high", "Normal": "normal", "Baixa": "low", "Em pausa": "paused",
               "Utilizar definição do sistema": "system", "Claro": "light", "Escuro": "dark"]
    for k in ["speed", "theme"] {
        if let v = d.string(forKey: k), let new = old[v] { d.set(new, forKey: k) }
    }
    if d.object(forKey: "NSWindow Frame Main") == nil, let frame = d.string(forKey: "NSWindow Frame Principal") {
        d.set(frame, forKey: "NSWindow Frame Main")
    }
    let from = support.appending(path: "Gestor de Tarefas/historico.json"), to = support.appending(path: "Task Manager/history.json")
    if files.fileExists(atPath: from.path), !files.fileExists(atPath: to.path) {
        try? files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.copyItem(at: from, to: to)
    }
}
