import CoreGraphics
import Foundation
import Testing
@testable import Core

@Test func correction() throws {
    for late in [true,false] {
        var gate=Gate(), commits=[Int]()
        let s=Scene(50,seed:42).snapshot
        for _ in 0..<7 {gate.revoke(.planning)}
        let a=Local.decide("点右边的收藏",s),b=Local.decide("点左边的收藏",s)
        gate.revoke(.planning)
        for epoch in late ? [8,7]:[7,8] {
            if let ticket=try? gate.offer(epoch==7 ? a:b,s,epoch) {
                try gate.claim(ticket,s,confirmed:true,at:0.34)
                commits.append(ticket.action.target!)
                gate.sent();gate.finish(ticket.action.op,verified:true)
            }
        }
        #expect(commits==[s.elements.min{$0.center.x<$1.center.x}!.id])
    }
}
@Test func reject() throws {
    for raw in [#"{"op":"press","target":2,"shell":"ls"}"#,#"{"op":"press","target":1,"target":2}"#,#"{"op":"scroll","target":1,"amount":9999}"#,#"{"op":"key","target":1,"text":"cmd+q"}"#,#"{"op":"typeText","target":1,"text":"a\nb"}"#,"null","[]","{}"] {
        #expect(throws:(any Error).self){try Action.parse(raw)}
    }
    let s=Scene(0,seed:42).snapshot
    var g=Gate()
    #expect(g.hear(1,1)); #expect(!g.hear(1,1)); #expect(!g.hear(0,2))
    g.revoke(.planning)
    let t=try g.offer(Local.decide("点收藏",s),s,g.epoch)
    #expect(throws:Problem.self){try g.claim(t,s,confirmed:false,auto:true,at:1)}
    for i in 0..<7 {
        var changed=s
        switch i {
        case 0: changed.window+=1
        case 1: changed.focus=1
        case 2: changed.version+=1
        case 3: changed.display+=1
        case 4: changed.elements=[]
        case 5: changed.elements.indices.forEach{ changed.elements[$0].enabled=false }
        default: changed.pid+=1
        }
        #expect(throws:Problem.self){try g.claim(t,changed,confirmed:true,at:1)}
    }
    try g.claim(t,s,confirmed:true,at:1)
    #expect(throws:Problem.self){try g.claim(t,s,confirmed:true,at:1)}
    g.sent();g.finish(.press,verified:false)
    #expect(g.phase == .clarifying && g.history.isEmpty)
}
@Test func coordinates(){
    for scale in [1.0,1.5,2.0]{
        let frame=CGRect(x:-200,y:100,width:600/scale,height:400/scale)
        let r=visionRect(CGRect(x:0,y:0,width:0.1,height:0.5),in:frame)
        #expect(r.minX == -200 && r.maxY == frame.maxY)
    }
}
@Test func synthetic() throws {
    for i in 0..<60{
        let c=Scene(i,seed:42),s=c.snapshot
        let a=Local.decide(c.goal,s)
        try a.validate(s)
        #expect((a.op == .ask)==(40..<50).contains(i))
        #expect(try Action.parse(a.json)==a)
    }
}
