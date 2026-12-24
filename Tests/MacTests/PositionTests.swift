import Core
import Testing

@testable import Mac

@Test func sliderUsesActualRangeAndChecksResult() {
    let middle = Position.slider("50%", min: -20, max: 80)
    #expect(middle?.accepts(30) == true)
    #expect(middle?.accepts(50) == false)
    #expect(middle?.accepts(.nan) == false)
    #expect(Position.slider("1:30", min: 0, max: 180)?.accepts(90) == true)
    #expect(Position.slider("-1:00", min: 0, max: 180) == nil)
    #expect(Position.slider("1:30", min: 10, max: 10) == nil)
}

@Test func scrollDistanceUsesScrollableExtent() {
    let page = Position.scroll(Scroll(0, 1, 50), times: 2, from: 0.3, viewport: 200, document: 1000)
    #expect(page?.accepts(0.55) == true)
    #expect(page?.accepts(0.3) == false)
    let edge = Position.scroll(Scroll(-1, 0), times: 1, from: 0.1, viewport: 200, document: 300)
    #expect(edge?.accepts(0) == true)
    let unmeasured = Position.scroll(Scroll(0, -1), times: 1, from: 0.8, viewport: 200, document: nil)
    #expect(unmeasured?.accepts(0.8) == false)
    #expect(unmeasured?.accepts(0.9) == false)
    #expect(unmeasured?.accepts(0.5) == true)
    let top = Position.scroll(Scroll(0, -1, 0), times: 1, from: 0.9, viewport: 200, document: nil)
    #expect(top?.accepts(0) == true)
    #expect(top?.accepts(0.2) == false)
}
