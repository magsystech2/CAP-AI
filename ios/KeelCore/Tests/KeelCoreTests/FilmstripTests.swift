import Testing
@testable import KeelCore

@Test func everyClipHasAPicture() {
    for length in [0.03, 0.1, 0.25, 0.375, 0.5, 0.75, 0.76, 3, 60, 3600] {
        let moments = Filmstrip.moments(in: length)
        #expect(!moments.isEmpty && moments.count <= 101)
        #expect(moments.allSatisfy { $0 > 0 && $0 < length })
    }
    #expect(Filmstrip.moments(in: 0).isEmpty)
}

@Test func aPictureNeverComesFromANeighboringClip() {
    let times = [2.625, 3.125, 3.625] // the last of one clip, a quarter-second clip, the first of the next
    #expect(Filmstrip.nearest(times, to: 3.01, from: 3, length: 0.25) == 1)
    #expect(Filmstrip.nearest(times, to: 3.24, from: 3, length: 0.25) == 1)
    #expect(Filmstrip.nearest(times, to: 3.26, from: 3.25, length: 3) == 2)
    #expect(Filmstrip.nearest([2.625], to: 3.1, from: 3, length: 0.25) == nil)
}
