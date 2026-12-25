# PortCompass

公共交通オープンデータ（ODPT）の公開 GBFS リアルタイムデータを活用し、シェアサイクル利用時の「出発地周辺の貸出在庫切れ」「目的地周辺の返却枠満車」を回避して最適な借返ポート・所要時間・料金を試算するとともに、基本料金（160円）圏内の回遊スポットを探索できる iOS ネイティブアプリ（非公式コンセプトプロトタイプ）です。

---

## スクリーンショット

<p align="center">
  <img src="docs/images/preview.png" width="300" alt="三段式ルート推奨とリアルタイム在庫表示" />
</p>

<!-- Tab 2 のスクリーンショットやデモ動画（.mp4）を追加する場合はここに追記 -->

---

## 開発背景と機能概要

日常のシェアサイクル利用において発生しやすい「ポートに着いたが自転車がない」「目的地近くで満車のため返却できない」「信号待ちで30分を超えて延長料金が発生する」「生活圏から乗換なしで直行できるお出かけ先を見つけにくい」といった課題に着目し、リアルタイム在庫と空間・経路計算を組み合わせた意思決定 UI を設計・実装しました。

### 実装済み機能

#### Tab 1：スマート経路・借返ポート推奨
- **リアルタイム借返ポート探索**：ODPT 公開 GBFS（`station_information.json` / `station_status.json`）から、貸出可能（`canRent`）・返却可能（`canReturn`）な候補ポートを空間フィルタリングで抽出。
- **三段式所要時間の算出**：「出発地 → 貸出ポート（徒歩）」「貸出 → 返却ポート（電動アシスト自転車：都心平均 12km/h）」「返却ポート → 目的地（徒歩）」＋「借返操作バッファ（2分）」を合算し、総所要時間が最短となる上位3案を提示。
- **都内料金試算と境界アラート**：30分以内 160円・以降15分ごと +160円（12時間上限 2,500円）の料金体系に基づき予想料金を算出。課金境界まで残り3分以内の場合は信号待ちによる延長リスクを警告表示。
- **在庫競合リスクの視覚化と公式アプリ連携**：「残り1台」「残り1枠」のポートを警告色で強調し、GBFS の `rental_uris.ios`（Deep Link）から公式アプリへ直接遷移可能。

#### Tab 2：160円探索圏（22分安心等時圏 × 返却枠保証スポット探索）
- **22分安心等時圏と圏外マスク描画**：30分基本料金枠から信号待ち・返却操作バッファ（8分）を差し引いた「片道22分到達圏」を OpenRouteService 等時圏 API（オフライン時は内蔵ポリゴン平行移動フォールバック）で算出し、Google Maps の `GMSPolygon.holes` による圏外減光マスクで可視化。
- **Ray Casting × 徒歩300mリアルタイム返却枠フィルタ**：多角形内外判定（Ray Casting 法）で等時圏内を厳密に切り出し、さらに周辺徒歩300m以内に現在返却可能な空枠（`canReturn`）があるスポットのみを抽出。
- **全国対応の客観基準シャード（第1層）＋ 自治体連携枠（第2層）の二層カタログ構成**：
  - **第1層（全国6広域シャード・非商業基準）**：ビルド時 Python ETL スクリプト（`Scripts/build_japan_spots.py`）により、OpenStreetMap から面積1ha以上の都市公園・文化財庭園、博物館・水族館・劇場、登録商店街・広域複合街区、Wikidata 登録社寺を全国統一の客観基準で抽出し、広域シャード単位でオンデマンド遅延ロード（`RegionalShardStore` actor）。
  - **第2層（自治体・地域提携レイヤー）**：自治体オープンデータや地域周遊選定スポットを別ファイル（`spots_partner_curated.json`）で物理分離し、UI 上で出典バッジを透明性をもって明示。
- **全国ポート検索・拠点切替**：全国 15,000 件超のキャッシュ済みポートに対する即時インクリメンタル検索および主要都市プリセットジャンプに対応。

---

## 技術スタックと設計上のこだわり

| 領域 | 採用技術・設計方針 |
| :--- | :--- |
| **言語 / 対応OS** | Swift 6 / iOS 17.0+ |
| **UIアーキテクチャ** | **UIKit 主骨格 ＋ SwiftUI 段階的ハイブリッド構成**<br>`UITabBarController`・地図描画・3段階スナップ式ボトムシート制御を UIKit で構築し、検索ヘッダーやカードリストを SwiftUI（`UIHostingController`）で統合。手勢競合を防ぎつつ既存の UIKit 資産から段階移行する実務構成を再現しています。 |
| **アーキテクチャ** | **MVVM + Repository（単方向依存）**<br>`@MainActor @Observable` ViewModel を UIKit / SwiftUI 双方で共有し、`withObservationTracking` により地図オーバーレイ・カメラ余白（Padding）と宣言的 UI を双方向同期。Domain 層は UI・地図 SDK 非依存の純粋な Swift で構成しています。 |
| **非同期・空間計算** | **Swift Concurrency (`actor` / `async let` / `TaskGroup`)**<br>`GBFSRepository`（TTL 差分更新）と `RegionalShardStore`（広域シャード遅延デコード）を `actor` で隔離。外接矩形（Bounding Box）一次フィルタと空間グリッド間引きにより、全国規模のデータでも滑らかな描画を維持しています。 |
| **地図 / 経路・等時圏** | Google Maps SDK for iOS（カスタム MapStyle・中抜きポリゴン・破線/実線オーバーレイ）<br>MapKit `MKDirections` / OpenRouteService Isochrones API（`cycling-electric`） |
| **色彩・UI設計** | **色彩検定1級の知見に基づく視覚階層設計**<br>`MapStyle.json` で第三者商業 POI や背景道路の彩度を抑制し、実色グレースケールの UI サーフェス上で在庫セマンティックカラー（安心緑・残り1枠アンバー）と同一トーンで統一した4分類カラー・2D正面シルエットアイコンが明確に識別できる配色としました。 |
| **単体テスト** | **Swift Testing (`@Suite` / `@Test` / `#expect`)**<br>料金境界計算、借返候補抽出、Ray Casting 多角形判定、GBFS 並列マージ・TTL キャッシュ制御の単体テストを実装。 |

---

## ディレクトリ構成

```text
PortCompass/
├── Scripts/
│   └── build_japan_spots.py        # 全国6広域シャード客観スポット生成 ETL スクリプト (Python 3 標準ライブラリのみ)
├── PortCompass/
│   ├── App/                        # AppDelegate, SceneDelegate, APIキー設定 (AppConfiguration)
│   ├── DesignSystem/               # 実色カラーパレット (AppColors) / 低彩度地図スタイル (MapStyle.json)
│   ├── Domain/                     # 純粋ビジネスロジック層（UI・地図SDK非依存）
│   │   ├── Models/                 # Station, RouteRecommendation, ExploreSpot (SpotSource 二層定義)
│   │   └── Services/               # FareCalculator, StationRecommender, GeoPolygonFilter (Ray Casting)
│   ├── Data/                       # データ取得・キャッシュ・カタログ層
│   │   ├── DTOs/                   # GBFS v2.3 / GeoJSON デコードモデル
│   │   ├── Network/                # URLSession 非同期通信プロトコル抽象化
│   │   ├── Repositories/           # GBFSRepository (actor), RoutingRepository, IsochroneRepository & RegionalShardStore
│   │   ├── SpotCatalog/            # 全国6広域客観スポットシャード JSON + 自治体周遊選定 JSON
│   │   └── SampleData/             # オフラインフォールバック用等時圏 GeoJSON
│   └── Features/                   # UIKit + SwiftUI ハイブリッド画面層
│       ├── MainTabBarController.swift
│       ├── SmartRoute/             # Tab 1: スマート経路・借返ポート推奨
│       └── Explore160/             # Tab 2: 160円探索圏（22分等時圏・多カテゴリ探索・全国拠点切替）
└── PortCompassTests/               # Swift Testing 単体テストスイート
```

---

## セットアップ・動作確認方法

1. Xcode 16 以降で `PortCompass.xcodeproj` を開きます（Swift Package Manager により `GoogleMaps` が自動解決されます）。
2. API キーの設定（`Secrets.plist` または `AppConfiguration.swift`）：
   - `GOOGLE_MAPS_API_KEY`：Maps SDK for iOS 用キーを設定します。
   - `OPENROUTESERVICE_API_KEY`（任意）：未設定の場合でも内蔵の22分等時圏ポリゴン自動平行移動フォールバックにより全機能が動作します。
3. シミュレータ（iPhone 16 Pro 等）を選択し、`Cmd + R` でビルド・実行します。
4. 単体テストは `Cmd + U` で実行できます。
5. （任意）全国スポットカタログを再生成する場合：
   ```bash
   python3 Scripts/build_japan_spots.py
   ```

---

## データ出典・免責事項

本アプリは、以下のオープンデータ・著作物を改変して利用しています（リアルタイム在庫のフィルタリング・等時圏空間抽出・所要時間および参考料金の試算等）。

1. **シェアサイクルリアルタイムデータ**
   - **提供者名**：OpenStreet株式会社 / 公共交通オープンデータ協議会
   - **名称**：OpenStreet（ハローサイクリング） バイクシェア関連情報（GBFS形式）
   - **ライセンス**：クリエイティブ・コモンズ・ライセンス 表示4.0国際（https://creativecommons.org/licenses/by/4.0/deed.ja）
   - **配布元**：https://ckan.odpt.org/dataset/c_bikeshare_gbfs-openstreet
2. **広域スポット地理情報データ（Tab 2 第1層カタログ）**
   - **出典**：© OpenStreetMap contributors（https://www.openstreetmap.org/copyright）
   - **ライセンス**：Open Data Commons Open Database License (ODbL)

※ 本アプリが利用する公共交通データは、公共交通オープンデータセンターにおいて提供されるものです。公共交通事業者により提供されたデータを元にしていますが、必ずしも正確・完全なものとは限りません。所要時間・料金は都内標準条件に基づく参考試算のため、実際の利用時は公式アプリの最新情報をご確認ください。  
※ 本アプリは個人の技術検証・ポートフォリオ目的で制作した非公式プロトタイプであり、OpenStreet株式会社および関連各社とは一切関係ありません。本アプリの表示内容について、OpenStreet株式会社・公共交通オープンデータ協議会等への直接のお問い合わせはご遠慮ください。
