import AppKit
import Darwin
let app = NSApplication.shared
app.setActivationPolicy(.regular)

signal(SIGUSR1, SIG_IGN)
let roleChange = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
roleChange.setEventHandler { _ = app.setActivationPolicy(.accessory) }
roleChange.resume()

signal(SIGUSR2, SIG_IGN)
let returnToDock = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
returnToDock.setEventHandler { _ = app.setActivationPolicy(.regular) }
returnToDock.resume()
app.run()
