import Foundation
import KolayKit

let arguments = CommandLine.arguments
if arguments.contains("--devices") { exit(listDevices()) }
if arguments.contains("--self-test") { exit(SelfTest.run()) }
if let index = arguments.firstIndex(of: "--render") { exit(renderPreviews(to: arguments.dropFirst(index + 1).first)) }

let app = PanelApp(symbol: "computermouse", updatePrefix: "mouse", width: 330)
AppController.shared.attach(to: app)
app.run()
