# PortCompass

公共交通オープンデータ（ODPT）の公開 GBFS リアルタイムデータを活用し、シェアサイクル利用時の「出発地周辺の貸出在庫切れ」「目的地周辺の返却枠満車」を回避して最適な借返ポートと総所要時間・料金を試算する iOS ネイティブアプリ（非公式コンセプトプロトタイプ）です。

---

## スクリーンショット

<p align="center">
  <img src="docs/images/preview.png" width="300" alt="三段式ルート推奨とリアルタイム在庫表示" />
</p>

---

## 開発背景と機能概要

日常のシェアサイクル利用において発生しやすい「ポートに着いたが自転車がない」「目的地近くで満車のため返却できない」「信号待ちで30分を超えて延長料金が発生する」といった課題に着目し、リアルタイム在庫と経路・料金計算を組み合わせた意思決定UIを設計・実装しました。

### 実装済み機能（Tab 1：スマート経路・借返ポート推奨）
- **リアルタイム借返ポート探索**：ODPT 公開 GBFS（`station_information.json` / `station_status.json`）から、貸出可能（`canRent`）・返却可能（`canReturn`）な候補ポートを空間フィルタリングで抽出。
- **三段式所要時間の算出**：「出発地 → 貸出ポート（徒歩）」「貸出 → 返却ポート（電動アシスト自転車：都心平均 12km/h）」「返却ポート → 目的地（徒歩）」＋「借返操作バッファ（2分）」を合算し、総所要時間が最短となる上位3案を提示。
- **都内料金試算と境界アラート**：30分以内 160円・以降15分ごと +160円（12時間上限 2,500円）の料金体系に基づき予想料金を算出。課金境界まで残り3分以内の場合は信号待ちによる延長リスクを警告表示。
- **在庫競合リスクの視覚化**：移動中の在庫切れ・満車リスクが高い「残り1台」「残り1枠」のポートを警告ステータス（Warning セマンティックカラー）で強調。
- **公式アプリ連携**：GBFS の `rental_uris.ios`（Deep Link）を用い、選択した貸出ポートを公式アプリで直接開く導線を搭載。

### 開発予定（Tab 2：160円探索圏）
- 拠点ポートから基本料金（30分・160円）内で無理なく到達でき、かつ周辺徒歩300m以内に返却可能なポートが存在するスポットを抽出する「22分安心等時圏」探索機能（実装予定）。

---

## 技術スタックと設計上のこだわり

| 領域 | 採用技術・設計方針 |
| :--- | :--- |
| **言語 / 対応OS** | Swift 6 / iOS 17.0+ |
| **UIアーキテクチャ** | **UIKit 主骨格 ＋ SwiftUI 段階的ハイブリッド構成**<br>`UITabBarController` および地図描画層を UIKit で構築し、検索ヘッダー・推奨ルートカードを SwiftUI（`UIHostingController`）で統合。既存の UIKit ベース資産を活かしつつ SwiftUI へ段階移行する実務構成を再現しています。 |
| **アーキテクチャ** | **MVVM + Repository（単方向依存）**<br>`@MainActor @Observable` ViewModel を UIKit / SwiftUI 双方で共有し、`withObservationTracking` により地図描画と宣言的UIを同期。Domain 層は UIKit / GoogleMaps に一切依存しない純粋な Swift で構成しています。 |
| **非同期・パフォーマンス** | **Swift Concurrency (`actor` / `async let`)**<br>`GBFSRepository` を `actor` として実装。初回は静的情報と在庫情報を並列取得し、TTL 経過後は在庫情報のみ差分取得。全国 15,000 件超のポートに対し、緯度経度の外接矩形（Bounding Box）による一次フィルタリングを行い、描画負荷とフレーム落ちを抑制しています。 |
| **地図 / 経路検索** | Google Maps SDK for iOS（地図描画・カスタム破線/実線オーバーレイ）<br>MapKit `MKLocalSearchCompleter` / `MKDirections`（住所サジェスト・一般道ルート形状取得） |
| **色彩・UI設計** | **色彩検定1級の知見に基づく視覚階層設計**<br>`MapStyle.json` により地図上の非関連要素（商業POI・道路背景）を低彩度化し、実色グレースケールの UI サーフェスと高視認性セマンティックカラー（安心緑・残り1枠アンバー警告・自転車ルートコバルトブルー）を明確に分離しました。 |
| **単体テスト** | **Swift Testing (`@Suite` / `@Test` / `#expect`)**<br>料金計算境界、貸出・返却不可ポート除外と所要時間ソート、GBFS 並列マージ・TTL キャッシュ制御に対する自動単体テストを実装。 |

---

## ディレクトリ構成

```text
PortCompass/
├── App/                        # AppDelegate, SceneDelegate, APIキー設定
├── DesignSystem/               # 実色カラーパレット (AppColors) / 低彩度地図スタイル (MapStyle.json)
├── Domain/                     # 純粋ビジネスロジック層（UI・地図SDK非依存）
│   ├── Models/                 # Station (在庫健全性判定), RouteRecommendation
│   └── Services/               # FareCalculator (料金・境界警告), StationRecommender (候補抽出)
├── Data/                       # データ取得・キャッシュ層
│   ├── DTOs/                   # GBFS v2.3 JSON デコードモデル（Bool / 0・1 両対応）
│   ├── Network/                # URLSession 非同期通信プロトコル抽象化
│   └── Repositories/           # GBFSRepository (actor), RoutingRepository
├── Features/                   # UIKit + SwiftUI ハイブリッド画面層
│   ├── MainTabBarController.swift
│   ├── SmartRoute/             # Tab 1: スマート経路（ViewController + @Observable VM + SwiftUI Views）
│   └── Explore160/             # Tab 2: 160円探索圏（順次実装予定）
└── PortCompassTests/           # Swift Testing 単体テストスイート
```

---

## セットアップ・動作確認方法

1. Xcode 16 以降で `PortCompass.xcodeproj` を開きます（Swift Package Manager により `GoogleMaps` が自動解決されます）。
2. シミュレータ（iPhone 16 Pro 等）を選択し、`Cmd + R` でビルド・実行します。
   - 検索バー下部のクイック試算チップ（`大塚駅 → 池袋駅` / `上野駅 → 秋葉原駅`）をタップすると、リアルタイムGBFS在庫を用いたルート推奨・地図描画を即座に確認できます。
3. 単体テストは `Cmd + U` で実行できます（外部通信を行わないモック注入構成のためオフラインでも高速に完了します）。

> **APIキーのセキュリティ設定について**  
> デモ実行の利便性のため `AppConfiguration.swift` に Google Maps API キーを同梱している場合、Google Cloud 側で **本アプリの Bundle ID（`com.syuu.PortCompass`）制限** および **無料枠対象 SKU（Maps SDK for iOS）のみの API 制限** を適用し、不正利用・課金リスクを遮断しています。

---

## データ出典・免責事項

本アプリは、以下の著作物を改変して利用しています（リアルタイム在庫のフィルタリング・所要時間および参考料金の試算等）。

- **コンテンツ等の提供者名**：OpenStreet株式会社 / 公共交通オープンデータ協議会
- **コンテンツ等の名称**：OpenStreet（ハローサイクリング） バイクシェア関連情報（GBFS形式）
- **ライセンス**：クリエイティブ・コモンズ・ライセンス 表示4.0国際（https://creativecommons.org/licenses/by/4.0/deed.ja）
- **配布元**：https://ckan.odpt.org/dataset/c_bikeshare_gbfs-openstreet

※ 本アプリが利用する公共交通データは、公共交通オープンデータセンターにおいて提供されるものです。公共交通事業者により提供されたデータを元にしていますが、必ずしも正確・完全なものとは限りません。所要時間・料金は都内標準条件に基づく参考試算のため、実際の利用時は公式アプリの最新情報をご確認ください。  
※ 本アプリは個人の技術検証・ポートフォリオ目的で制作した非公式プロトタイプであり、OpenStreet株式会社が提供・公認するものではありません。本アプリの表示内容について、OpenStreet株式会社および公共交通オープンデータ協議会等への直接のお問い合わせはご遠慮ください。
