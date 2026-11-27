import AppKit

let app = NSApplication.shared
#if DEBUG
if let index = CommandLine.arguments.firstIndex(of: "--demo-shots"), index + 1 < CommandLine.arguments.count {
    // Prévia com dados de demonstração (ver DemoShots): não cria o AppDelegate nem toca nas contas reais.
    app.setActivationPolicy(.accessory)
    MainActor.assumeIsolated { DemoShots.run(output: URL(fileURLWithPath: CommandLine.arguments[index + 1])) }
    app.run()
    exit(0)
}
#endif
let delegate = AppDelegate()
app.delegate = delegate
// App comum: aparece no Dock e no Command-Tab.
app.setActivationPolicy(.regular)
app.run()
