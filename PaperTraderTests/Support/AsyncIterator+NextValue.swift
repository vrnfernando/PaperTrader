import XCTest

extension AsyncThrowingStream.Iterator {
    /// The next element, failing the test if the stream ended instead.
    mutating func nextValue(file: StaticString = #filePath, line: UInt = #line) async throws -> Element {
        let element = try await next()
        return try XCTUnwrap(element, "Stream finished early", file: file, line: line)
    }
}

extension AsyncStream.Iterator {
    /// The next element, failing the test if the stream ended instead.
    mutating func nextValue(file: StaticString = #filePath, line: UInt = #line) async throws -> Element {
        let element = await next()
        return try XCTUnwrap(element, "Stream finished early", file: file, line: line)
    }
}
