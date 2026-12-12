import SwiftUI

struct ToolCity: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let admin1: String?
    let admin2: String?
    let country: String?
    let latitude: Double
    let longitude: Double

    var title: String {
        [name, admin2, admin1, country].compactMap { $0 }.joined(separator: " · ")
    }

    var coordinates: String { "\(latitude)°, \(longitude)°" }
}

struct ToolConditions: Decodable, Equatable {
    let temperature_2m: Double
    let apparent_temperature: Double
    let weather_code: Int

    var summary: String {
        switch weather_code {
        case 0: return "晴"
        case 1, 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51...57: return "毛毛雨"
        case 61...67: return "雨"
        case 71...77, 85, 86: return "雪"
        case 80...82: return "阵雨"
        case 95, 96, 99: return "雷暴"
        default: return "当前气温"
        }
    }
}

/// City names and the selected city's coordinates go only to the two fixed HTTPS endpoints.
private final class NoWeatherRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct OpenMeteo {
    typealias Load = (URL) async throws -> (Data, URLResponse)
    private static let session = URLSession(configuration: .ephemeral)
    let load: Load

    init(load: @escaping Load = { url in
        let request = URLRequest(url: url, timeoutInterval: WeatherConstants.timeout)
        return try await session.data(for: request, delegate: NoWeatherRedirect())
    }) {
        self.load = load
    }

    func cities(named query: String) async throws -> [ToolCity] {
        struct Results: Decodable { let results: [ToolCity]? }
        let match: Results = try await read(WeatherConstants.search, [
            .init(name: "name", value: query), .init(name: "language", value: "zh"),
            .init(name: "count", value: String(WeatherConstants.resultLimit))
        ])
        var seen = Set<Int>()
        return (match.results ?? []).filter {
            !$0.name.isEmpty && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
                && seen.insert($0.id).inserted
        }
    }

    func conditions(in city: ToolCity) async throws -> ToolConditions {
        struct Report: Decodable { let current: ToolConditions }
        let report: Report = try await read(WeatherConstants.forecast, [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code"),
            .init(name: "temperature_unit", value: "celsius")
        ])
        return report.current
    }

    private func read<T: Decodable>(_ endpoint: String, _ parameters: [URLQueryItem]) async throws -> T {
        var parts = URLComponents(string: endpoint)
        parts?.queryItems = parameters
        guard let url = parts?.url else { throw URLError(.badURL) }
        try Task.checkCancellation()
        let (data, response) = try await load(url)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

@MainActor
final class ToolWeather: ObservableObject {
    enum State: Equatable {
        case idle, loading, choices([ToolCity]), result(ToolCity, ToolConditions), error(String)
    }

    @Published var city = "" { didSet { if city != oldValue { cancel() } } }
    @Published private(set) var state = State.idle
    private(set) var request: Task<Void, Never>?
    private let service: OpenMeteo
    var query: String { city.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(service: OpenMeteo = OpenMeteo()) { self.service = service }
    deinit { request?.cancel() }

    func submit() {
        guard !query.isEmpty else { return }
        start { [service, query] in
            let cities = try await service.cities(named: query)
            guard let first = cities.first else { return .error("没找到城市，请加上省份或国家后再试。") }
            guard cities.count == 1 else { return .choices(cities) }
            return .result(first, try await service.conditions(in: first))
        }
    }

    func choose(_ location: ToolCity) {
        guard case .choices(let candidates) = state, candidates.contains(location) else { return }
        start { [service] in .result(location, try await service.conditions(in: location)) }
    }

    func cancel() {
        request?.cancel()
        request = nil
        state = .idle
    }

    private func start(_ operation: @escaping () async throws -> State) {
        request?.cancel()
        state = .loading
        request = Task { [weak self] in
            let next: State
            do {
                next = try await operation()
            } catch let error as URLError where error.code == .notConnectedToInternet {
                next = .error("当前离线，联网后请重新查询。")
            } catch {
                next = .error("未能获取天气，请检查网络或稍后重试。")
            }
            guard !Task.isCancelled else { return }
            self?.state = next
            self?.request = nil
        }
    }
}

@MainActor
struct WeatherCard: View {
    @StateObject private var weather = ToolWeather()

    var body: some View {
        SettingsGroup("天气") {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
                HStack {
                    TextField("输入城市", text: $weather.city)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(weather.submit)
                    if weather.state == .loading {
                        ProgressView().controlSize(.small)
                        Button("取消", action: weather.cancel)
                    } else {
                        Button("查询", action: weather.submit).disabled(weather.query.isEmpty)
                    }
                }
                report
                Text("天气：[Open-Meteo](https://open-meteo.com/) · 地名：[GeoNames](https://www.geonames.org/)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
        .onDisappear(perform: weather.cancel)
    }

    @ViewBuilder private var report: some View {
        switch weather.state {
        case .idle, .loading:
            EmptyView()
        case .choices(let cities):
            Text("请选择城市").foregroundStyle(.secondary)
            ForEach(cities) { city in
                Button { weather.choose(city) } label: {
                    VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                        Text(city.title).foregroundStyle(Color.accentColor)
                        Text(city.coordinates).font(.caption).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        case .result(let city, let current):
            Text(city.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text("\(current.summary)  \(current.temperature_2m, specifier: "%.1f") °C · 体感 \(current.apparent_temperature, specifier: "%.1f") °C")
        case .error(let message):
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
