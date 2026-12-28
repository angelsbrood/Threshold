import Errands
import Mask
import Testing

@Test func aDeedNamesAPlaceOnTheRealPage() {
    #expect(Deed.write("Dana", place: 3) != .write("Robin", place: 3))
}
