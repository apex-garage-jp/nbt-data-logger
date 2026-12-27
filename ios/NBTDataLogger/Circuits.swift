import Foundation
import CoreLocation

/// 日本の主要サーキット15レイアウト。
/// 座標とスタート/フィニッシュラインは circuits.json（公開GPS検出ポイント由来）と同一。
/// セクターラインは実走ログで校正するまで空（仮ラインで誤判定しないため）。
/// セントラル・袖ヶ浦は中心座標のみ確認済みで、ライン位置・向きは未確認。
enum Circuits {
    private static func c(_ id: String, _ name: String,
                          center: (Double, Double), radius: Double,
                          startFinish: ((Double, Double), (Double, Double))) -> Circuit {
        Circuit(
            id: id, name: name,
            center: GeoPoint(latitude: center.0, longitude: center.1),
            detectionRadiusM: radius,
            startFinishA: GeoPoint(latitude: startFinish.0.0, longitude: startFinish.0.1),
            startFinishB: GeoPoint(latitude: startFinish.1.0, longitude: startFinish.1.1),
            sectorLines: []
        )
    }

    static let all: [Circuit] = [
        c("tc1000", "筑波サーキット TC1000", center: (36.15167, 139.92139), radius: 900,
          startFinish: ((36.150161, 139.924824), (36.150327, 139.924188))),
        c("tc2000", "筑波サーキット TC2000", center: (36.15167, 139.92139), radius: 900,
          startFinish: ((36.150901, 139.919372), (36.150789, 139.920026))),
        c("fuji", "富士スピードウェイ", center: (35.37167, 138.92667), radius: 1800,
          startFinish: ((35.374207, 138.929731), (35.373771, 138.930119))),
        c("suzuka", "鈴鹿サーキット", center: (34.843825, 136.534392), radius: 1800,
          startFinish: ((34.843322, 136.540725), (34.842976, 136.540221))),
        c("okayama", "岡山国際サーキット", center: (34.91556, 134.22194), radius: 1300,
          startFinish: ((34.914281, 134.218623), (34.914319, 134.219279))),
        c("sugo", "スポーツランドSUGO", center: (38.1423, 140.7777), radius: 1300,
          startFinish: ((38.142577, 140.777744), (38.142041, 140.77766))),
        c("motegi", "モビリティリゾートもてぎ", center: (36.53333, 140.22694), radius: 1600,
          startFinish: ((36.532874, 140.226433), (36.533136, 140.227021))),
        c("autopolis", "オートポリス", center: (33.037441, 130.975449), radius: 1600,
          startFinish: ((33.037662, 130.975634), (33.03722, 130.975264))),
        c("central", "セントラルサーキット", center: (35.024931, 134.922386), radius: 1100,
          startFinish: ((35.024931, 134.922057), (35.024931, 134.922715))),
        c("sodegaura", "袖ヶ浦フォレストレースウェイ", center: (35.394947, 140.088008), radius: 1000,
          startFinish: ((35.394947, 140.087677), (35.394947, 140.088339))),
        c("honjo", "本庄サーキット", center: (36.171307, 139.109375), radius: 700,
          startFinish: ((36.170309, 139.106319), (36.170849, 139.106331))),
        c("nikko", "日光サーキット", center: (36.662267, 139.862386), radius: 700,
          startFinish: ((36.662067, 139.862611), (36.662467, 139.862161))),
        c("ebisu-east", "エビスサーキット 東コース", center: (37.6447, 140.3712), radius: 1000,
          startFinish: ((37.644064, 140.370654), (37.644564, 140.37091))),
        c("ebisu-west", "エビスサーキット 西コース", center: (37.6447, 140.3712), radius: 1000,
          startFinish: ((37.640189, 140.372249), (37.639651, 140.372285))),
        c("tokachi", "十勝スピードウェイ", center: (42.63, 143.29167), radius: 1500,
          startFinish: ((42.630922, 143.292528), (42.630386, 143.292438))),
    ]

    /// 中心からの距離が検出半径内の候補から、スタート/フィニッシュライン中点に
    /// 最も近いものを選ぶ。筑波TC1000/TC2000やエビス東/西のように中心を共有する
    /// レイアウトを区別するため。
    static func nearest(to location: CLLocation) -> Circuit? {
        all
            .filter { circuit in
                let center = CLLocation(latitude: circuit.center.latitude,
                                        longitude: circuit.center.longitude)
                return location.distance(from: center) <= circuit.detectionRadiusM
            }
            .min { lhs, rhs in
                func distanceToStartFinishMidpoint(_ circuit: Circuit) -> CLLocationDistance {
                    let midpoint = CLLocation(
                        latitude: (circuit.startFinishA.latitude + circuit.startFinishB.latitude) / 2,
                        longitude: (circuit.startFinishA.longitude + circuit.startFinishB.longitude) / 2)
                    return location.distance(from: midpoint)
                }
                return distanceToStartFinishMidpoint(lhs) < distanceToStartFinishMidpoint(rhs)
            }
    }
}
