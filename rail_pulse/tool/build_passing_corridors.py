"""Build a compact, deduplicated passing-stations corridor index covering ALL 11,112 trains.

Uses data/indian_railway_data/trains.json (416,637 complete route entries including cabins,
huts, yards, halts, block huts) to build:
  1. Direct observed segment lookup (A>B -> [intermediate stations])
  2. Bidirectional railway track graph (8,539 nodes, 23,028 edges)
  3. Bounded BFS shortest-path fallback for any stop pair (A, B) in rail_pulse's trains.json
     whose exact train wasn't in the open dataset or had different halts.

Output:
  rail_pulse/assets/data/passing_stops.json
    {
      "meta": {...},
      "stations": [[code, name], ...],
      "corridors": { "A>B": [idx1, idx2, ...], ... }
    }
  (Reverse lookup B>A is handled automatically in Dart, cutting file size in half!)

Usage:
    python rail_pulse/tool/build_passing_corridors.py
"""

import json
from collections import Counter, defaultdict, deque
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OPEN_TRAINS = ROOT / "data" / "indian_railway_data" / "trains.json"
OPEN_STATIONS = ROOT / "data" / "indian_railway_data" / "stations.json"
APP_TRAINS = ROOT / "rail_pulse" / "assets" / "data" / "trains.json"
APP_OVERLAY = ROOT / "rail_pulse" / "assets" / "data" / "overlay.json"
OUT_PASSING = ROOT / "rail_pulse" / "assets" / "data" / "passing_stops.json"


def title_clean(name: str) -> str:
    out = []
    for w in name.strip().split():
        if len(w) <= 2 and w.isupper():
            out.append(w)
        else:
            out.append(w.capitalize())
    return " ".join(out)


def bfs_path(adj: dict[str, set[str]], start: str, goal: str, max_depth: int = 50) -> list[str] | None:
    if start == goal:
        return None
    if start not in adj or goal not in adj:
        return None
    q = deque([(start, 0)])
    parent = {start: None}
    while q:
        u, d = q.popleft()
        if d >= max_depth:
            continue
        for v in adj[u]:
            if v in parent:
                continue
            parent[v] = u
            if v == goal:
                path = []
                cur = u
                while cur is not None and cur != start:
                    path.append(cur)
                    cur = parent[cur]
                path.reverse()
                return path
            q.append((v, d + 1))
    return None


def main() -> None:
    print("Loading datasets...")
    open_tr = json.loads(OPEN_TRAINS.read_text(encoding="utf-8"))
    open_st = json.loads(OPEN_STATIONS.read_text(encoding="utf-8"))
    app_tr = json.loads(APP_TRAINS.read_text(encoding="utf-8"))
    overlay = json.loads(APP_OVERLAY.read_text(encoding="utf-8"))

    aliases = {k.upper(): v.upper() for k, v in (overlay.get("aliases") or {}).items()}
    rev_aliases = defaultdict(list)
    for new_c, old_c in aliases.items():
        rev_aliases[old_c].append(new_c)

    st_names = {}
    for s in open_st:
        c = (s.get("code") or "").strip().upper()
        n = (s.get("name") or "").strip()
        if c and n:
            st_names[c] = n

    # 1. Build track graph and direct observed stop-pair segments
    adj: dict[str, set[str]] = defaultdict(set)
    observed: dict[tuple[str, str], Counter] = defaultdict(Counter)

    for tr in open_tr:
        rt = tr.get("completeOrderedRoute") or []
        codes = []
        stop_indices = []
        for idx, s in enumerate(rt):
            c = (s.get("stationCode") or "").strip().upper()
            n = (s.get("stationName") or "").strip()
            if not c:
                continue
            if n and c not in st_names:
                st_names[c] = n
            codes.append(c)
            arr, dep = s.get("arrivalTime"), s.get("departureTime")
            is_stop = (idx == 0 or idx == len(rt) - 1 or not (arr and dep and arr == dep))
            if is_stop:
                stop_indices.append(len(codes) - 1)

        for i in range(len(codes) - 1):
            a, b = codes[i], codes[i + 1]
            if a != b:
                adj[a].add(b)
                adj[b].add(a)

        # Record observed segments between consecutive stops of this train
        for k in range(len(stop_indices) - 1):
            i1, i2 = stop_indices[k], stop_indices[k + 1]
            mid = tuple(codes[i1 + 1 : i2])
            if mid:
                a, b = codes[i1], codes[i2]
                if a != b:
                    observed[(a, b)][mid] += 1

    def resolve_graph_node(code: str) -> str | None:
        c = code.upper()
        if c in adj:
            return c
        a = aliases.get(c)
        if a and a in adj:
            return a
        for rc in rev_aliases.get(c, []):
            if rc in adj:
                return rc
        return None

    # 2. Collect all unique consecutive stop pairs from rail_pulse's 11,112 trains
    t_st = [s[0].upper() for s in app_tr["stations"]]
    unique_pairs: dict[tuple[str, str], int] = Counter()
    total_train_pairs = 0

    for tr in app_tr["trains"]:
        flat = tr[3]
        codes = [t_st[flat[i]] for i in range(0, len(flat), 4)]
        for i in range(len(codes) - 1):
            a, b = codes[i], codes[i + 1]
            if a != b:
                unique_pairs[(a, b)] += 1
                total_train_pairs += 1

    print(f"Unique consecutive stop pairs in app: {len(unique_pairs):,} (across {total_train_pairs:,} train-pairs)")

    # 3. Resolve every canonical unordered pair {a, b} once
    station_list = []
    station_idx = {}

    def get_idx(code: str) -> int:
        idx = station_idx.get(code)
        if idx is None:
            idx = len(station_list)
            station_idx[code] = idx
            station_list.append([code, title_clean(st_names.get(code, code))])
        return idx

    corridors: dict[str, list[int]] = {}
    resolved_cache: dict[tuple[str, str], list[str] | None] = {}

    direct_hits = 0
    bfs_hits = 0
    misses = 0
    covered_train_pairs = 0
    direct_adjacent_pairs = 0  # trains genuinely stop at adjacent stations with 0 passing stops

    for (a, b), count in unique_pairs.items():
        canon = (a, b) if a < b else (b, a)
        if canon in resolved_cache:
            if resolved_cache[canon]:
                covered_train_pairs += count
            elif resolved_cache[canon] == []:
                direct_adjacent_pairs += count
            continue

        ga, gb = resolve_graph_node(a), resolve_graph_node(b)
        if not ga or not gb:
            resolved_cache[canon] = None
            misses += 1
            continue

        mid = None
        def seq_score(seq: tuple[str, ...], cnt: int) -> tuple[int, int, int]:
            detail = 0
            for c in seq:
                n = st_names.get(c, "").upper()
                if any(k in n for k in ("CABIN", "HUT", "YARD", "BLOCK", "HALT")):
                    detail += 1
            return (detail, len(seq), cnt)

        candidates: list[tuple[tuple[int, int, int], list[str]]] = []
        if (ga, gb) in observed:
            for seq, cnt in observed[(ga, gb)].items():
                candidates.append((seq_score(seq, cnt), list(seq)))
        if (gb, ga) in observed:
            for seq, cnt in observed[(gb, ga)].items():
                rev = tuple(reversed(seq))
                candidates.append((seq_score(rev, cnt), list(rev)))

        if candidates:
            candidates.sort(key=lambda x: x[0], reverse=True)
            mid = candidates[0][1]
            direct_hits += 1
        elif gb in adj[ga]:
            # Physically adjacent stations — 0 intermediate stations
            mid = []
            direct_adjacent_pairs += count
        else:
            p = bfs_path(adj, ga, gb, max_depth=45)
            if p is not None:
                mid = p
                bfs_hits += 1
            else:
                misses += 1

        if mid is None:
            resolved_cache[canon] = None
            continue

        # Store in canonical direction (canon[0] > canon[1])
        if mid:
            store_mid = mid if (a == canon[0]) else list(reversed(mid))
            corridors[f"{canon[0]}>{canon[1]}"] = [get_idx(c) for c in store_mid]
            covered_train_pairs += count
        resolved_cache[canon] = mid

    # 4. Compute train-level coverage across ALL 11,112 trains
    trains_with_any = 0
    for tr in app_tr["trains"]:
        flat = tr[3]
        codes = [t_st[flat[i]] for i in range(0, len(flat), 4)]
        has = False
        for i in range(len(codes) - 1):
            a, b = codes[i], codes[i + 1]
            c0, c1 = (a, b) if a < b else (b, a)
            if f"{c0}>{c1}" in corridors:
                has = True
                break
        if has:
            trains_with_any += 1

    print(f"Resolved corridors (non-empty): {len(corridors):,}")
    print(f"  Direct observed hits:         {direct_hits:,}")
    print(f"  BFS track-graph hits:         {bfs_hits:,}")
    print(f"  Adjacent (0 mid stops):       {direct_adjacent_pairs:,} train-pairs")
    print(f"  Misses (station not in graph):{misses:,}")
    print(f"App train-pairs WITH passing stations: {covered_train_pairs:,} / {total_train_pairs:,} ({covered_train_pairs/total_train_pairs*100:.1f}%)")
    print(f"App trains WITH passing stations:      {trains_with_any:,} / {len(app_tr['trains']):,} ({trains_with_any/len(app_tr['trains'])*100:.1f}%)")
    print(f"Unique passing stations referenced:    {len(station_list):,}")

    payload = {
        "meta": {
            "source": "prasenjit-27/Indian-Railway-Data (corridor + BFS track graph)",
            "corridors": len(corridors),
            "stations": len(station_list),
            "trainsCovered": trains_with_any,
        },
        "stations": station_list,
        "corridors": corridors,
    }
    OUT_PASSING.write_text(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"Saved: {OUT_PASSING} ({OUT_PASSING.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
