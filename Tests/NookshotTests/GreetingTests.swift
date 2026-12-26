import Testing

@testable import Nookshot

@Test func greetsByName() {
  #expect(greet("world") == "hello, world")
}
