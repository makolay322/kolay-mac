import Foundation
import KolayKit

let arguments = CommandLine.arguments
if arguments.contains("--devices") { exit(listDevices()) }
if arguments.contains("--self-test") { exit(SelfTest.run()) }

let app = MenuBarApp(symbol: "computermouse", updatePrefix: "mouse")
AppController.shared.attach(to: app)
app.run()
