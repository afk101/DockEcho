import XCTest
@testable import DockEcho

private actor WeatherReceiver {
    let matches: String
    let status: Int
    let offline: Bool
    private(set) var urls: [URL] = []
    private var pending: CheckedContinuation<Void, Never>?
    let waiting: XCTestExpectation?

    init(matches: String = "{}", status: Int = 200, offline: Bool = false, waiting: XCTestExpectation? = nil) {
        self.matches = matches
        self.status = status
        self.offline = offline
        self.waiting = waiting
    }

    func receive(_ url: URL) async throws -> (Data, URLResponse) {
        urls.append(url)
        if offline { throw URLError(.notConnectedToInternet) }
        if let waiting, urls.count == 1 {
            await withCheckedContinuation { continuation in
                pending = continuation
                waiting.fulfill()
            }
        }
        let json = url.path == "/v1/search" ? matches :
            #"{"current":{"temperature_2m":12.3,"apparent_temperature":10.8,"weather_code":2}}"#
        return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func release() {
        pending?.resume()
        pending = nil
    }
}

@MainActor
final class ToolWeatherTests: XCTestCase {
    private let two = """
        {"results":[
          {"id":1,"name":"青山","admin1":"甲省","country":"中国","latitude":30.5,"longitude":114.3},
          {"id":2,"name":"青山","admin1":"乙省","country":"中国","latitude":40.6,"longitude":109.8}
        ]}
        """
    private let one = #"{"results":[{"id":3,"name":"蓝城","latitude":11,"longitude":22}]}"#

    func testNoTrafficUntilSubmitThenSelectOnlyTheChosenCity() async throws {
        let receiver = WeatherReceiver(matches: two)
        let weather = ToolWeather(service: OpenMeteo(load: receiver.receive))
        weather.city = "  "
        weather.submit()
        weather.city = " 青山 & 北 "
        let initial = await receiver.urls
        XCTAssertTrue(initial.isEmpty)
        XCTAssertEqual(weather.state, .idle)
        weather.submit()
        await weather.request?.value
        guard case .choices(let cities) = weather.state else { return XCTFail("未等待同名城市选择") }
        XCTAssertEqual(cities.map(\.title), ["青山 · 甲省 · 中国", "青山 · 乙省 · 中国"])
        XCTAssertNotEqual(cities[0].coordinates, cities[1].coordinates)
        let first = await receiver.urls
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first[0].host, "geocoding-api.open-meteo.com")
        XCTAssertEqual(first[0].scheme, "https")
        XCTAssertEqual(parameters(first[0]), ["name": "青山 & 北", "count": "8", "language": "zh"])
        weather.choose(cities[1])
        await weather.request?.value
        let requests = await receiver.urls
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1].host, "api.open-meteo.com")
        XCTAssertEqual(requests[1].path, "/v1/forecast")
        XCTAssertEqual(parameters(requests[1]), [
            "latitude": "40.6", "longitude": "109.8", "temperature_unit": "celsius",
            "current": "temperature_2m,apparent_temperature,weather_code"
        ])
        guard case .result(let city, let conditions) = weather.state else { return XCTFail() }
        XCTAssertEqual(city, cities[1])
        XCTAssertEqual(conditions.temperature_2m, 12.3)
        XCTAssertEqual(conditions.apparent_temperature, 10.8)
        XCTAssertEqual(conditions.summary, "多云")
        weather.city = "不同的城市"
        weather.choose(cities[0])
        XCTAssertEqual(weather.state, .idle)
        XCTAssertNil(weather.request)
    }

    func testNetworkFailureOfflineMalformedAndNoMatches() async {
        for (receiver, hint) in [(WeatherReceiver(offline: true), "离线"), (WeatherReceiver(status: 503), "网络"),
                                 (WeatherReceiver(matches: "bad"), "网络"), (WeatherReceiver(), "没找到"),
                                 (WeatherReceiver(matches: one.replacingOccurrences(of: ":11", with: ":123")), "没找到")] {
            let weather = ToolWeather(service: OpenMeteo(load: receiver.receive))
            weather.city = "城市"
            weather.submit()
            await weather.request?.value
            guard case .error(let message) = weather.state else { return XCTFail() }
            XCTAssertTrue(message.contains(hint))
        }
    }

    func testCancelAndIgnoreALateResponseEvenAfterAnotherSearch() async throws {
        let waiting = expectation(description: "first geocoding request")
        let receiver = WeatherReceiver(matches: one, waiting: waiting)
        let weather = ToolWeather(service: OpenMeteo(load: receiver.receive))
        weather.city = "旧城市"
        weather.submit()
        let pending = try XCTUnwrap(weather.request)
        await fulfillment(of: [waiting], timeout: 2)
        weather.cancel()
        XCTAssertTrue(pending.isCancelled)
        XCTAssertEqual(weather.state, .idle)
        weather.city = "蓝城"
        weather.submit()
        await weather.request?.value
        let result = weather.state
        guard case .result(let city, _) = result else { return XCTFail() }
        XCTAssertEqual(city.name, "蓝城")
        await receiver.release()
        await pending.value
        XCTAssertEqual(weather.state, result)
        let requests = await receiver.urls
        XCTAssertEqual(requests.map(\.path), ["/v1/search", "/v1/search", "/v1/forecast"])
    }

    private func parameters(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
}
