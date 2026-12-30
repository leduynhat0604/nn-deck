import CoreLocation
import Foundation
import Observation

/// Thời tiết ngoài trời tại vị trí hiện tại, lấy từ Open-Meteo. Chỉ gửi đi toạ độ đã làm tròn khoảng 10 km.
@MainActor
@Observable
final class Weather: NSObject, CLLocationManagerDelegate {
    struct Now: Equatable { var temperature: Double, feels: Double, high: Double?, low: Double?, code: Int, day: Bool, at: Date }
    private(set) var now: Now?
    private(set) var place: String?
    private(set) var problem: String?
    private(set) var needsPermission = false
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var loading = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    func refresh() {
        if let n = now, Date().timeIntervalSince(n.at) < 900 { return }
        switch manager.authorizationStatus {
        case .notDetermined: needsPermission = true
        case .denied, .restricted: needsPermission = false; problem = "Chưa cho phép vị trí. Mở Cài đặt của iPhone, chọn NN Deck rồi bật Vị trí."
        default: needsPermission = false; if !loading { loading = true; manager.requestLocation() }
        }
    }
    func allow() { manager.requestWhenInUseAuthorization() }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { Task { @MainActor in self.refresh() } }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
        Task { @MainActor in self.loading = false; if self.now == nil { self.problem = "Chưa xác định được vị trí. Sẽ thử lại." } }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let c = l.last?.coordinate else { return }
        let lat = (c.latitude * 10).rounded() / 10, lon = (c.longitude * 10).rounded() / 10
        Task { @MainActor in await self.load(lat, lon) }
    }

    private struct Reply: Decodable {
        struct Current: Decodable { var temperature_2m: Double, apparent_temperature: Double, weather_code: Int, is_day: Int }
        struct Daily: Decodable { var temperature_2m_max: [Double?], temperature_2m_min: [Double?] }
        var current: Current, daily: Daily
    }

    private func load(_ lat: Double, _ lon: Double) async {
        defer { loading = false }
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [.init(name: "latitude", value: String(format: "%.1f", lat)), .init(name: "longitude", value: String(format: "%.1f", lon)),
                        .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day"),
                        .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"), .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "1")]
        do {
            let (d, r) = try await URLSession.shared.data(from: u.url!)
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let w = try JSONDecoder().decode(Reply.self, from: d)
            now = Now(temperature: w.current.temperature_2m, feels: w.current.apparent_temperature, high: w.daily.temperature_2m_max.first ?? nil,
                      low: w.daily.temperature_2m_min.first ?? nil, code: w.current.weather_code, day: w.current.is_day == 1, at: Date())
            problem = nil
        } catch { if now == nil { problem = "Chưa lấy được thời tiết. Kiểm tra Internet." } }
        if let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon)).first { place = p.locality ?? p.administrativeArea }
    }

    static func look(_ code: Int, day: Bool) -> (String, String) {
        switch code {
        case 0, 1: (day ? "Trời nắng" : "Trời quang", day ? "sun.max.fill" : "moon.stars.fill")
        case 2: ("Có mây", day ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: ("Nhiều mây", "cloud.fill")
        case 45, 48: ("Sương mù", "cloud.fog.fill")
        case 51...57: ("Mưa phùn", "cloud.drizzle.fill")
        case 61...67, 80...82: ("Mưa", "cloud.rain.fill")
        case 71...77, 85, 86: ("Tuyết", "cloud.snow.fill")
        case 95...99: ("Giông", "cloud.bolt.rain.fill")
        default: ("", "thermometer.medium")
        }
    }
}
