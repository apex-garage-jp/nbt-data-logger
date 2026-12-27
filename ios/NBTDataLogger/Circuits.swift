import Foundation
import CoreLocation

/// 日本の主要サーキット。座標・ライン位置は概算で未検証。
/// 実走ログで補正すること。
enum Circuits {
    private static func c(_ id: String, _ name: String, _ lat: Double, _ lon: Double,
                          radius: Double = 3000) -> Circuit {
        // スタート/フィニッシュラインは中心付近に仮置き（要補正）
        let d = 0.00045
        return Circuit(
            id: id, name: name,
            center: GeoPoint(latitude: lat, longitude: lon),
            detectionRadiusM: radius,
            startFinishA: GeoPoint(latitude: lat - d, longitude: lon),
            startFinishB: GeoPoint(latitude: lat + d, longitude: lon),
            sectorLines: [
                (GeoPoint(latitude: lat, longitude: lon - d),
                 GeoPoint(latitude: lat, longitude: lon + d))
            ]
        )
    }

    static let all: [Circuit] = [
        c("tc1000", "筑波サーキット TC1000", 36.1517, 139.9217, radius: 2000),
        c("tc2000", "筑波サーキット TC2000", 36.1500, 139.9180, radius: 2500),
        c("fuji", "富士スピードウェイ", 35.3717, 138.9269, radius: 4000),
        c("suzuka", "鈴鹿サーキット", 34.8431, 136.5408, radius: 4000),
        c("okayama", "岡山国際サーキット", 34.9153, 134.2214),
        c("sugo", "スポーツランドSUGO", 38.1653, 140.7750),
        c("motegi", "モビリティリゾートもてぎ", 36.5319, 140.2286),
        c("autopolis", "オートポリス", 33.0319, 130.9736),
        c("central", "セントラルサーキット", 35.0139, 134.9181),
        c("sodegaura", "袖ヶ浦フォレストレースウェイ", 35.4364, 140.0786, radius: 2500),
        c("honjo", "本庄サーキット", 36.2139, 139.1681, radius: 2000),
        c("nikko", "日光サーキット", 36.6953, 139.7639, radius: 2000),
        c("ebisu", "エビスサーキット", 37.6389, 140.3889),
        c("tokachi", "十勝スピードウェイ", 42.7667, 143.1833),
        c("twinring", "ツインリンクもてぎ 北ショート", 36.5350, 140.2200, radius: 2000),
        c("meihan", "名阪スポーツランド", 34.6889, 135.9889, radius: 2000),
        c("yz", "YZサーキット", 35.3833, 137.5167, radius: 2000),
        c("mihama", "美浜サーキット", 34.7667, 136.9000, radius: 2000),
    ]

    static func nearest(to location: CLLocation) -> Circuit? {
        all
            .map { circuit -> (Circuit, CLLocationDistance) in
                let center = CLLocation(latitude: circuit.center.latitude,
                                        longitude: circuit.center.longitude)
                return (circuit, location.distance(from: center))
            }
            .filter { $0.1 <= $0.0.detectionRadiusM }
            .min { $0.1 < $1.1 }?
            .0
    }
}
