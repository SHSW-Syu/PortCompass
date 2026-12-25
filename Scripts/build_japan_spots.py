#!/usr/bin/env python3
from __future__ import annotations

"""
日本全国の客観基準（第1層：非商業）スポットカタログ生成・増分補完スクリプト
- 既存シャード内の未カバー都市（ポート密集かつスポット未取得セル）を自動検出して増分マージ
- Overpass公式 /api/status でスロット冷却時間を事前確認し 429/504 を回避
"""

import json
import math
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

GBFS_STATION_INFO_URL = (
    "https://api-public.odpt.org/api/v4/gbfs/hellocycling/station_information.json"
)

PRIMARY_OVERPASS_URL = "https://overpass-api.de/api/interpreter"
PRIMARY_STATUS_URL = "https://overpass-api.de/api/status"
BACKUP_OVERPASS_URLS = [
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
]

REGIONS = [
    ("kanto", 34.80, 37.20, 138.30, 141.00),
    ("kansai", 33.40, 35.85, 134.10, 136.60),
    ("chubu", 34.50, 38.60, 135.90, 139.20),
    ("hokkaido_tohoku", 36.80, 45.65, 139.00, 145.90),
    ("chugoku_shikoku", 32.70, 35.70, 130.80, 134.90),
    ("kyushu_okinawa", 24.00, 34.10, 122.90, 132.10),
]

NOISE_KEYWORDS = (
    "児童遊園", "小公園", "街区公園", "ポケットパーク", "遊び場", "ちびっこ",
    "ドッグラン", "駐車場", "駐輪場", "墓地", "霊園", "斎場", "ごみ",
    "コンビニ", "セブン-イレブン", "ローソン", "ファミリーマート", "ミニストップ",
    "スターバックス", "ドトール", "タリーズ", "マクドナルド", "サイゼリヤ",
    "まいばすけっと", "マルエツ", "オーケー", "業務スーパー", "ドラッグ", "薬局",
    "パチンコ", "カラオケ", "コインランドリー", "分教会", "出張所", "詰所",
    "テニスコート", "野球場", "球技場", "ゲートボール"
)

SHOPPING_STREET_TOKENS = (
    "商店街", "商店会", "銀座", "仲見世", "横丁", "市場", "アーケード", "モール", "通り", "中華街"
)

GENERIC_VIEWPOINT_NAMES = {"展望台", "展望所", "見晴台", "見晴らし台", "展望デッキ", "展望広場"}


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6_371_000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def fetch_gbfs_stations() -> list[tuple[float, float]]:
    print("[1/3] ODPT GBFS から全国ポート座標を取得中...")
    req = urllib.request.Request(
        GBFS_STATION_INFO_URL,
        headers={"User-Agent": "PortCompass-SpotCatalogBuilder/1.2"},
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        payload = json.loads(resp.read().decode("utf-8"))
    stations = payload.get("data", {}).get("stations", [])
    coords = [
        (float(s["lat"]), float(s["lon"]))
        for s in stations
        if "lat" in s and "lon" in s
    ]
    print(f"      取得完了: 全国 {len(coords):,} ポート")
    return coords


class StationSpatialIndex:
    def __init__(self, coords: list[tuple[float, float]], cell_deg: float = 0.01) -> None:
        self.cell_deg = cell_deg
        self.grid: dict[tuple[int, int], list[tuple[float, float]]] = {}
        for lat, lon in coords:
            key = (int(math.floor(lat / cell_deg)), int(math.floor(lon / cell_deg)))
            self.grid.setdefault(key, []).append((lat, lon))

    def has_station_within(self, lat: float, lon: float, max_meters: float = 850.0) -> bool:
        cx = int(math.floor(lat / self.cell_deg))
        cy = int(math.floor(lon / self.cell_deg))
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for slat, slon in self.grid.get((cx + dx, cy + dy), ()):
                    if haversine_m(lat, lon, slat, slon) <= max_meters:
                        return True
        return False


def build_uncovered_tiles(
    stations: list[tuple[float, float]],
    existing_spots: list[dict],
    region_box: tuple[float, float, float, float],
    check_cell_deg: float = 0.08,
    query_tile_deg: float = 0.32,
    pad_deg: float = 0.025,
) -> list[tuple[float, float, float, float]]:
    """
    8km四方セル単位で「ポートが密集しているのにスポットが未取得」の都市域だけを抽出し、
    約30km四方の軽量クエリタイルにまとめる
    """
    min_lat, max_lat, min_lon, max_lon = region_box

    spot_counts: dict[tuple[int, int], int] = {}
    for s in existing_spots:
        key = (int(math.floor(s["lat"] / check_cell_deg)), int(math.floor(s["lon"] / check_cell_deg)))
        spot_counts[key] = spot_counts.get(key, 0) + 1

    station_cells: dict[tuple[int, int], list[tuple[float, float]]] = {}
    for lat, lon in stations:
        if min_lat <= lat <= max_lat and min_lon <= lon <= max_lon:
            key = (int(math.floor(lat / check_cell_deg)), int(math.floor(lon / check_cell_deg)))
            station_cells.setdefault(key, []).append((lat, lon))

    uncovered_points: list[tuple[float, float]] = []
    for cell_key, pts in station_cells.items():
        existing_cnt = spot_counts.get(cell_key, 0)
        if not existing_spots:
            uncovered_points.extend(pts)
        elif (len(pts) >= 8 and existing_cnt == 0) or (len(pts) >= 40 and existing_cnt < 3):
            uncovered_points.extend(pts)

    if not uncovered_points:
        return []

    tile_buckets: dict[tuple[int, int], list[tuple[float, float]]] = {}
    for lat, lon in uncovered_points:
        tkey = (int(math.floor(lat / query_tile_deg)), int(math.floor(lon / query_tile_deg)))
        tile_buckets.setdefault(tkey, []).append((lat, lon))

    tiles: list[tuple[float, float, float, float]] = []
    for pts in tile_buckets.values():
        lats = [p[0] for p in pts]
        lons = [p[1] for p in pts]
        tiles.append((
            max(min_lat, min(lats) - pad_deg),
            min(max_lat, max(lats) + pad_deg),
            max(min_lon, min(lons) - pad_deg),
            min(max_lon, max(lons) + pad_deg),
        ))
    return tiles


def wait_for_overpass_slot() -> None:
    """Overpass主サーバーの空きスロットを確認し、クールダウン中なら指定秒数だけ待機する"""
    try:
        req = urllib.request.Request(
            PRIMARY_STATUS_URL,
            headers={"User-Agent": "PortCompass-SpotCatalogBuilder/1.2"},
        )
        with urllib.request.urlopen(req, timeout=8) as resp:
            status_text = resp.read().decode("utf-8")

        for line in status_text.splitlines():
            if "slots available now" in line or "slot available now" in line:
                if not line.strip().startswith("0 "):
                    return

        waits = [int(m) for m in re.findall(r"in (\d+) seconds", status_text)]
        positive_waits = [w for w in waits if w > 0]
        if positive_waits:
            wait_s = min(45, min(positive_waits) + 1)
            print(f"        [スロット待機] Overpassクールダウン解消まで {wait_s}s 待機...")
            time.sleep(wait_s)
    except Exception:
        time.sleep(2.0)


def build_exact_index_ql(bbox: tuple[float, float, float, float]) -> str:
    s, n, w, e = bbox
    b = f"{s:.4f},{w:.4f},{n:.4f},{e:.4f}"
    return f"""
[out:json][timeout:45];
(
  way["leisure"="park"]["name"]({b});
  relation["leisure"="park"]["name"]({b});
  way["leisure"="garden"]["name"]({b});
  relation["leisure"="garden"]["name"]({b});
  nwr["tourism"="museum"]["name"]({b});
  nwr["tourism"="gallery"]["name"]({b});
  nwr["tourism"="aquarium"]["name"]({b});
  nwr["tourism"="zoo"]["name"]({b});
  nwr["tourism"="theme_park"]["name"]({b});
  nwr["tourism"="viewpoint"]["name"]({b});
  nwr["tourism"="attraction"]["wikidata"]["name"]({b});
  nwr["historic"="castle"]["name"]({b});
  nwr["amenity"="place_of_worship"]["wikidata"]["name"]({b});
  nwr["amenity"="theatre"]["name"]({b});
  nwr["amenity"="arts_centre"]["name"]({b});
  nwr["amenity"="public_bath"]["wikidata"]["name"]({b});
  way["highway"="pedestrian"]["name"]({b});
  relation["highway"="pedestrian"]["name"]({b});
  way["highway"="living_street"]["name"]({b});
  way["highway"="footway"]["wikidata"]["name"]({b});
  way["highway"="unclassified"]["wikidata"]["name"]({b});
  way["landuse"="retail"]["name"]({b});
  relation["landuse"="retail"]["name"]({b});
  nwr["shop"="mall"]["wikidata"]["name"]({b});
  nwr["shop"="department_store"]["wikidata"]["name"]({b});
);
out tags center bb qt;
""".strip()


def query_overpass_tile(bbox: tuple[float, float, float, float]) -> list[dict]:
    ql = build_exact_index_ql(bbox)
    data = urllib.parse.urlencode({"data": ql}).encode("utf-8")

    # 主サーバー（スロット確認付きで最大2回試行）
    for attempt in range(2):
        wait_for_overpass_slot()
        try:
            req = urllib.request.Request(
                PRIMARY_OVERPASS_URL,
                data=data,
                headers={"User-Agent": "PortCompass-SpotCatalogBuilder/1.2"},
            )
            with urllib.request.urlopen(req, timeout=50) as resp:
                result = json.loads(resp.read().decode("utf-8"))
                return result.get("elements", [])
        except Exception as exc:
            wait_s = 6 * (attempt + 1)
            print(f"        [主ノード再試行] ({exc}) -> {wait_s}s 待機")
            time.sleep(wait_s)

    # バックアップミラー
    for endpoint in BACKUP_OVERPASS_URLS:
        try:
            req = urllib.request.Request(
                endpoint,
                data=data,
                headers={"User-Agent": "PortCompass-SpotCatalogBuilder/1.2"},
            )
            with urllib.request.urlopen(req, timeout=50) as resp:
                result = json.loads(resp.read().decode("utf-8"))
                return result.get("elements", [])
        except Exception as exc:
            host = urllib.parse.urlparse(endpoint).netloc
            print(f"        [ミラー失敗] {host} ({exc})")
            time.sleep(2.0)

    return []


def estimate_footprint_ha(elem: dict, center_lat: float) -> float:
    bounds = elem.get("bounds")
    if not bounds:
        return 0.0
    h_m = (bounds["maxlat"] - bounds["minlat"]) * 111_000.0
    w_m = (bounds["maxlon"] - bounds["minlon"]) * 111_000.0 * max(0.2, math.cos(math.radians(center_lat)))
    return max(0.0, (h_m * w_m * 0.72) / 10_000.0)


def make_short_label(name: str) -> str:
    clean = name.split("（")[0].split("(")[0].strip()
    for suffix in ("商店街振興組合", "商店街", "商店会", "ミュージアム"):
        if len(clean) > 8 and clean.endswith(suffix) and len(clean) - len(suffix) >= 3:
            clean = clean[: -len(suffix)]
            break
    return clean if len(clean) <= 8 else clean[:7] + "…"


def format_area_suffix(tags: dict) -> str:
    city = tags.get("addr:city", "").strip()
    ward = tags.get("addr:ward", tags.get("addr:suburb", "")).strip()
    area = f"{city}{ward}" if (city and ward and not city.endswith(ward)) else (city or ward)
    return f" ｜ {area}" if area else ""


def classify_element(elem: dict, station_index: StationSpatialIndex) -> dict | None:
    tags = elem.get("tags") or {}
    name = tags.get("name:ja", tags.get("name", "")).strip()
    if not name or len(name) < 2:
        return None
    if any(token in name for token in NOISE_KEYWORDS):
        return None

    if "lat" in elem and "lon" in elem:
        lat, lon = float(elem["lat"]), float(elem["lon"])
    elif "center" in elem:
        lat, lon = float(elem["center"]["lat"]), float(elem["center"]["lon"])
    else:
        return None

    if not station_index.has_station_within(lat, lon, max_meters=850.0):
        return None

    has_wikidata = "wikidata" in tags
    has_wikipedia = "wikipedia" in tags
    has_heritage = "heritage" in tags or "designation" in tags
    area_ha = estimate_footprint_ha(elem, lat)
    area_suffix = format_area_suffix(tags)

    leisure = tags.get("leisure", "")
    tourism = tags.get("tourism", "")
    amenity = tags.get("amenity", "")
    historic = tags.get("historic", "")
    shop = tags.get("shop", "")
    highway = tags.get("highway", "")
    landuse = tags.get("landuse", "")

    category = None
    qualification = None

    if leisure in ("park", "garden"):
        if has_heritage and ("庭園" in name or "園" in name):
            category = "park"
            qualification = f"文化財・名勝庭園{area_suffix}"
        elif leisure == "garden" and has_wikidata and area_ha >= 0.30:
            category = "park"
            qualification = f"庭園・植物園{area_suffix}"
        elif area_ha >= 10.0:
            category = "park"
            qualification = f"広域都市公園（10ha以上）{area_suffix}"
        elif area_ha >= 1.0:
            category = "park"
            qualification = f"都市公園（1ha以上）{area_suffix}"
        else:
            return None

    elif highway in ("pedestrian", "living_street", "footway", "unclassified") and (
        any(k in name for k in SHOPPING_STREET_TOKENS)
    ):
        category = "shopping"
        qualification = f"登録商店街・歩行者商業街区{area_suffix}"
    elif landuse == "retail" and (
        has_wikidata or any(k in name for k in SHOPPING_STREET_TOKENS)
    ):
        category = "shopping"
        qualification = f"地域商業街区・商店街{area_suffix}"
    elif shop in ("mall", "department_store") and has_wikidata:
        category = "shopping"
        qualification = f"広域複合商業拠点{area_suffix}"

    elif tourism in ("aquarium", "zoo", "theme_park"):
        category = "leisure"
        label_map = {
            "aquarium": "水族館・博物館相当施設",
            "zoo": "動物園・博物館相当施設",
            "theme_park": "広域遊園・テーマパーク",
        }
        qualification = f"{label_map[tourism]}{area_suffix}"
    elif amenity in ("theatre", "arts_centre") and (
        has_wikidata or area_ha >= 0.12 or "劇場" in name or "ホール" in name
    ):
        category = "leisure"
        qualification = f"劇場・文化芸術ホール{area_suffix}"
    elif amenity == "public_bath" and has_wikidata:
        category = "leisure"
        qualification = f"地域温浴・天然温泉施設{area_suffix}"

    elif tourism in ("museum", "gallery"):
        category = "sightseeing"
        label = "美術館・文化施設" if ("美術館" in name or tourism == "gallery") else "博物館・文化施設"
        qualification = f"{label}{area_suffix}"
    elif historic == "castle" and (has_wikidata or "城" in name):
        category = "sightseeing"
        qualification = f"城郭・歴史史跡{area_suffix}"
    elif tourism == "viewpoint" and (
        has_wikidata or (name not in GENERIC_VIEWPOINT_NAMES and len(name) >= 4)
    ):
        category = "sightseeing"
        qualification = f"展望施設・景勝地{area_suffix}"
    elif amenity == "place_of_worship" and has_wikidata:
        category = "sightseeing"
        qualification = f"歴史社寺・文化名所{area_suffix}"
    elif tourism == "attraction" and has_wikidata:
        if any(k in name for k in SHOPPING_STREET_TOKENS) or any(k in name for k in ("赤レンガ", "タウン", "シティ")):
            category = "shopping"
            qualification = f"広域商業・回遊街区{area_suffix}"
        else:
            category = "sightseeing"
            qualification = f"地域ランドマーク・名所{area_suffix}"

    if not category or not qualification:
        return None

    score = (
        (4.0 if has_wikipedia else 0.0)
        + (3.0 if has_wikidata else 0.0)
        + (2.0 if has_heritage else 0.0)
        + (1.0 if "name:en" in tags else 0.0)
        + min(2.5, area_ha / 8.0)
    )

    return {
        "name": name,
        "shortLabel": make_short_label(name),
        "category": category,
        "lat": round(lat, 6),
        "lon": round(lon, 6),
        "qualification": qualification,
        "sourceType": "publicStandard",
        "_score": score,
    }


def deduplicate_and_thin(candidates: list[dict], min_same_cat_dist_m: float = 320.0) -> list[dict]:
    candidates.sort(key=lambda x: x.get("_score", 5.0), reverse=True)
    seen_names: set[str] = set()
    accepted_by_cat: dict[str, list[tuple[float, float]]] = {}
    output: list[dict] = []

    for item in candidates:
        norm_name = item["name"]
        if norm_name in seen_names:
            continue

        cat = item["category"]
        lat, lon = item["lat"], item["lon"]
        cat_pts = accepted_by_cat.setdefault(cat, [])
        if any(haversine_m(lat, lon, plat, plon) < min_same_cat_dist_m for plat, plon in cat_pts):
            continue

        seen_names.add(norm_name)
        cat_pts.append((lat, lon))
        clean_item = {k: v for k, v in item.items() if not k.startswith("_")}
        output.append(clean_item)

    return output


def print_city_verification(all_spots: list[dict]) -> None:
    cities = [
        ("大塚・東京", 35.7356, 139.7250),
        ("横浜", 35.4550, 139.6315),
        ("名古屋", 35.1709, 136.8815),
        ("京都", 35.0037, 135.7681),
        ("大阪", 34.6937, 135.5023),
        ("福岡", 33.5902, 130.4017),
        ("札幌", 43.0618, 141.3545),
    ]
    print("\n--- 主要7都市（約4km圏内）の客観スポット収録チェック ---")
    for city_name, clat, clon in cities:
        cnt = sum(
            1 for s in all_spots
            if abs(s["lat"] - clat) < 0.036 and abs(s["lon"] - clon) < 0.045
        )
        print(f"  {city_name:10s} -> {cnt:3d} 件")


def main() -> None:
    force_rebuild = "--force" in sys.argv
    repo_root = Path(__file__).resolve().parent.parent
    out_dir = repo_root / "PortCompass" / "Data" / "SpotCatalog"
    out_dir.mkdir(parents=True, exist_ok=True)

    stations = fetch_gbfs_stations()
    station_index = StationSpatialIndex(stations)

    print("[2/3] 未カバーのポート密集都市を検出し、増分パッチを取得中...")
    all_final_spots: list[dict] = []

    for region_name, min_lat, max_lat, min_lon, max_lon in REGIONS:
        out_file = out_dir / f"spots_{region_name}.json"
        existing_spots: list[dict] = []
        if out_file.exists() and out_file.stat().st_size > 10 and not force_rebuild:
            existing_spots = json.loads(out_file.read_text("utf-8"))

        missing_tiles = build_uncovered_tiles(
            stations,
            existing_spots,
            (min_lat, max_lat, min_lon, max_lon),
        )

        if not missing_tiles:
            print(f"  -> {region_name}: 主要ポート都市すべてカバー済み ({len(existing_spots):,} 件) - スキップ")
            all_final_spots.extend(existing_spots)
            continue

        print(f"  -> {region_name}: 未カバー都市タイル {len(missing_tiles)} 件を増分取得中（既存 {len(existing_spots):,} 件）...")
        new_candidates: list[dict] = []

        for idx, tile in enumerate(missing_tiles, start=1):
            t0 = time.time()
            elements = query_overpass_tile(tile)
            added = 0
            for elem in elements:
                parsed = classify_element(elem, station_index)
                if parsed:
                    new_candidates.append(parsed)
                    added += 1
            elapsed = time.time() - t0
            print(f"      パッチ [{idx}/{len(missing_tiles)}] 完了 ({elapsed:.1f}s) - 候補 +{added} 件")
            time.sleep(1.2)

        merged_spots = deduplicate_and_thin(existing_spots + new_candidates)
        with open(out_file, "w", encoding="utf-8") as f:
            json.dump(merged_spots, f, ensure_ascii=False, indent=2)

        diff = len(merged_spots) - len(existing_spots)
        print(f"     更新完了: {out_file.name} ({len(merged_spots):,} 件 / +{diff:,} 件追加)")
        all_final_spots.extend(merged_spots)

    print(f"\n[3/3] 全国カタログ同期完了（全国合計 {len(all_final_spots):,} 件）")
    print_city_verification(all_final_spots)


if __name__ == "__main__":
    main()
