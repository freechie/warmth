import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(menu: WarmthClient()?.menuFacade(notify: { RampNotifier.shared.post($0) }))
app.delegate = delegate
app.run()
