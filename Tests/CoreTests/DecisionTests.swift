import Foundation
import Testing

@testable import Core

@Test func decisionMenuDoesNotDependOnSceneOrRequest() throws {
    let menu = ToolSpec.standard.map(\.name)
    #expect(menu.count == 20)
    #expect(Set(menu).count == menu.count)
    for w in [world([], menus: false), world()] {
        for query in ["press F", "搜索天气", "别调了"] {
            let input = Scene(w, query: query).decisionInput(query, apps: [])
            #expect(input["actions"] as? [String] == menu)
            #expect(input["words"] as? String == query)
            #expect(JSONSerialization.isValidJSONObject(input))
        }
    }
}

@Test func decisionArgumentsPreserveLiteralKeysAndText() {
    let scene = Scene(world())
    #expect(scene.decisionInput("press F", apps: [])["literal"] as? String == "f")
    #expect(scene.decisionInput("搜索天气", apps: [])["search"] as? String == "天气")
    #expect(scene.decisionInput("音量调到百分之五十", apps: [])["volume"] as? Int == 50)
    #expect(scene.decisionInput("声音大一点", apps: [])["volume"] == nil)
}
