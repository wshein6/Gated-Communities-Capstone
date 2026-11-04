#!/usr/bin/env python3
"""
inout_points_rd.py  --  density RD for facilities (hospitals, universities ...)
                        inside vs outside city-sector borders

All facilities are points in ONE file (GPKG / GeoJSON / CSV / Excel), some
inside sectors, some outside. The sectors are polygons in a GeoJSON.

    py -V:3.13 -m pip install geopandas pandas numpy shapely scipy pyogrio openpyxl matplotlib

    py -V:3.13 inout_points_rd.py --sectors sectors.geojson --points hospitals.gpkg --list-columns
    py -V:3.13 inout_points_rd.py --sectors sectors.geojson --points hospitals.gpkg ^
        --city-col CITY --label hospitals --plot

    universities, same script:
    py -V:3.13 inout_points_rd.py --sectors sectors.geojson --points universities.gpkg ^
        --city-col CITY --label universities --plot
    ...or, if one file holds several kinds, filter it:
        --points facilities.gpkg --type-col TYPE --keep "University|College" --label universities

WHAT IT ESTIMATES
  The land on both sides of the edge of the sector-covered area is cut into
  small square cells (--cell-m, default 200 m); cells crossing the edge are
  split into an inside piece and an outside piece. Each piece gets
    facilities per km2 = facility points in it / its area
  and a signed distance to the edge (+ inside, - outside), measured from the
  piece's interior point. Only edges facing non-sector land count: edges two
  sectors share disappear when the sectors are merged.

  Local linear RD in that distance, uniform kernel, |distance| <= band,
  weighted by land area (so the result is facilities per km2 of LAND, not an
  average over pieces of different size). The jump at 0 = facilities per km2
  just inside minus just outside.

SPECIFICATIONS  (SEs clustered by ~500 m stretch of border)
  segment_FE        HEADLINE: fixed effect per border stretch, so land inside
                    is compared with land outside along the same stretch
  segment_FE_donut  drops land within --donut-m of the edge (points geocoded
                    to the nearest road can land on the wrong side)
  city_FE           city instead of border-stretch fixed effects
  band_half / band_double   same as segment_FE with half / double the band
  placebo_inside / placebo_outside   a fake border at the median distance
                    within one side; should be near zero
  city rows         segment_FE separately for each city

CONFIDENTIALITY
  Runs locally. Console and files hold counts, codes and estimates only, no
  coordinates. city_k codes map to names in city_key.local.txt (keep it local).

OUTPUTS  (in --out, default output/inout_points_<label>)
  results.csv          estimates
  raw_density.csv      facilities, land area and facilities per km2 within the
                       band on each side (no fixed effects, no fitting)
  bins.csv             facilities per km2 by distance bin (what the figure plots)
  units.csv            one row per land piece: side, city, distance, area,
                       count (no coordinates)
  rdplot.png, rdplot_city_k.png   with --plot
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np
import pandas as pd

try:
    import geopandas as gpd
    import shapely
    from shapely import box
    from shapely.geometry import LineString
    from shapely.ops import substring, unary_union
    from scipy import stats
except ImportError:
    sys.exit("Missing packages. Run:\n  py -V:3.13 -m pip install geopandas pandas numpy shapely scipy pyogrio openpyxl matplotlib")

ENCODINGS = ("utf-8-sig", "utf-8", "cp1252", "latin-1")
LON_NAMES = ("lon", "long", "longitude", "lng", "x")
LAT_NAMES = ("lat", "latitude", "y")


# ----------------------------------------------------------------------------- io
def resolve(df, name, option, where):
    if name in df.columns:
        return name
    key = str(name).strip().lower().replace(" ", "")
    hits = [c for c in df.columns if str(c).strip().lower().replace(" ", "") == key]
    if len(hits) == 1:
        print(f"  NOTE: {option} '{name}' matched column '{hits[0]}' (capitals/spaces differ).")
        return hits[0]
    sys.exit(f"ERROR: {option} '{name}' is not a column in the {where} file. Run with --list-columns.")


def list_layers(path: Path):
    try:
        import pyogrio
        return [str(r[0]) for r in pyogrio.list_layers(path)]
    except Exception:
        return []


def read_points(args) -> gpd.GeoDataFrame:
    p = args.points
    if not p.exists():
        sys.exit(f"ERROR: {p} not found. Run from its folder or give the full path.")
    suf = p.suffix.lower()
    if suf in (".xlsx", ".xls", ".xlsm", ".csv", ".txt"):
        if suf == ".csv" or suf == ".txt":
            df = None
            for enc in ENCODINGS:
                try:
                    df = pd.read_csv(p, encoding=enc, low_memory=False)
                    break
                except UnicodeDecodeError:
                    continue
            if df is None:
                sys.exit(f"ERROR: could not decode {p.name}")
        else:
            df = pd.read_excel(p, sheet_name=args.sheet if args.sheet else 0)
        if args.list_columns:
            return df
        lon_c = resolve(df, args.lon_col, "--lon-col", "points") if args.lon_col else \
            next((c for c in df.columns if str(c).strip().lower() in LON_NAMES), None)
        lat_c = resolve(df, args.lat_col, "--lat-col", "points") if args.lat_col else \
            next((c for c in df.columns if str(c).strip().lower() in LAT_NAMES), None)
        if lon_c is None or lat_c is None:
            sys.exit("ERROR: could not find longitude/latitude columns; pass --lon-col and --lat-col.")
        lo = pd.to_numeric(df[lon_c], errors="coerce")
        la = pd.to_numeric(df[lat_c], errors="coerce")
        ok = lo.notna() & la.notna() & ~((lo == 0) & (la == 0))
        print(f"  rows without usable coordinates (dropped): {int((~ok).sum())}")
        return gpd.GeoDataFrame(df[ok].copy(), geometry=gpd.points_from_xy(lo[ok], la[ok]), crs=4326)
    layers = list_layers(p)
    if args.layer is None and len(layers) > 1:
        sys.exit(f"ERROR: {p.name} has {len(layers)} layers; choose one with --layer. Layers: " + ", ".join(layers))
    g = gpd.read_file(p, layer=args.layer) if args.layer else gpd.read_file(p)
    return g


# ----------------------------------------------------------------------- geometry
def segments_of(boundary, seg_m):
    out = []
    for ln in (boundary.geoms if hasattr(boundary, "geoms") else [boundary]):
        if not isinstance(ln, LineString) or ln.length == 0:
            continue
        n = max(1, int(round(ln.length / seg_m)))
        step = ln.length / n
        out += [substring(ln, i * step, (i + 1) * step) for i in range(n)]
    return out


def build_city(name, S_all, P, args):
    sc = S_all[S_all["_city"] == name]
    crs = sc.estimate_utm_crs()
    sc = sc.to_crs(crs)
    snap = args.snap_m
    covered = unary_union(sc.geometry.buffer(snap).values).buffer(-snap)
    reach = covered.buffer(args.buffer_m)
    others = S_all.to_crs(crs)
    others = others[others.intersects(reach)]
    covered_all = unary_union(others.geometry.buffer(snap).values).buffer(-snap)
    ring = reach.difference(covered_all)
    edge = covered.boundary
    shapely.prepare(covered); shapely.prepare(ring)

    # grid over the zone, split at the edge
    side = args.cell_m
    x0, y0, x1, y1 = reach.bounds
    gx, gy = np.meshgrid(np.arange(x0, x1, side), np.arange(y0, y1, side))
    cells = box(gx.ravel(), gy.ravel(), gx.ravel() + side, gy.ravel() + side)
    pieces, kinds = [], []
    for zone, kind in ((covered, "inside"), (ring, "outside")):
        hit = cells[shapely.intersects(cells, zone)]
        part = shapely.intersection(hit, zone)
        part = part[shapely.area(part) >= args.min_piece * side * side]
        pieces.append(part); kinds += [kind] * len(part)
    pieces = np.concatenate(pieces)
    pg = gpd.GeoDataFrame({"kind": kinds}, geometry=pieces, crs=crs)
    rp = pg.geometry.representative_point()
    d = rp.distance(edge).to_numpy() / 1000.0
    pg["dist_km"] = np.where(pg["kind"] == "inside", d, -d)
    pg["area_km2"] = pg.area.to_numpy() / 1e6

    # facility points
    pts = P.to_crs(crs)
    in_reach = pts.within(reach)
    in_sec = pts.within(covered_all) & in_reach
    j = gpd.sjoin(pts[in_reach], pg[["geometry"]], how="inner", predicate="within")
    cnt = j.groupby("index_right").size()
    pg["count"] = 0.0
    pg.loc[cnt.index, "count"] = cnt.to_numpy()
    acct = dict(in_zone=int(in_reach.sum()), in_sectors=int(in_sec.sum()),
                outside=int((in_reach & ~in_sec).sum()), placed=int(j.index.nunique()))

    # border stretches for fixed effects / clustering
    segs = segments_of(edge, args.segment_m)
    sg = gpd.GeoDataFrame({"seg": np.arange(len(segs))}, geometry=segs, crs=crs)
    ug = gpd.GeoDataFrame({"i": np.arange(len(pg))}, geometry=rp.values, crs=crs)
    nn = gpd.sjoin_nearest(ug, sg, how="left").drop_duplicates("i").sort_values("i")
    pg["segment_local"] = nn["seg"].to_numpy()
    return pd.DataFrame(pg.drop(columns="geometry")), len(segs), acct


# ---------------------------------------------------------------------- estimation
def local_linear(d, band, fe="segment_id", cut=0.0):
    """density = tau*above + b1*x + b2*x*above + FE, |x| <= band, weighted by area.
    SEs clustered by border stretch; FE nested in clusters are not counted in K."""
    dd = d.copy()
    dd["x"] = dd["dist_km"] - cut
    dd = dd[dd["x"].abs() <= band]
    dd["above"] = (dd["x"] > 0).astype(float)
    dd["x_above"] = dd["x"] * dd["above"]
    dd = dd[dd.groupby(fe)["above"].transform("nunique") == 2]
    if dd.empty:
        raise ValueError("no group has land on both sides")
    xcols = ["above", "x", "x_above"]
    fe_v = dd[fe].to_numpy(); cl = dd["segment_id"].to_numpy()
    Y = dd["density"].to_numpy(float); X = dd[xcols].to_numpy(float); W = dd["area_km2"].to_numpy(float)
    sw = pd.Series(W).groupby(fe_v).transform("sum").to_numpy()
    Yd = Y - pd.Series(W * Y).groupby(fe_v).transform("sum").to_numpy() / sw
    Xd = X - pd.DataFrame(W[:, None] * X).groupby(fe_v).transform("sum").to_numpy() / sw[:, None]
    rw = np.sqrt(W)
    Xd, Yd = Xd * rw[:, None], Yd * rw
    XtX_inv = np.linalg.pinv(Xd.T @ Xd)
    b = XtX_inv @ Xd.T @ Yd
    e = Yd - Xd @ b
    G = len(np.unique(cl)); N, k = Xd.shape
    if G < 2:
        raise ValueError("fewer than 2 border stretches")
    nested = pd.Series(cl).groupby(fe_v).nunique().max() == 1
    K = k if nested else k + len(np.unique(fe_v))
    meat = np.zeros((k, k))
    for idx in pd.Series(np.arange(N)).groupby(cl).indices.values():
        s_ = Xd[idx].T @ e[idx]
        meat += np.outer(s_, s_)
    V = XtX_inv @ meat @ XtX_inv * (G / (G - 1)) * ((N - 1) / max(N - K, 1))
    se = float(np.sqrt(V[0, 0]))
    ins = dd["above"] == 1
    return dict(est=float(b[0]), se=se, p=float(2 * stats.t.sf(abs(b[0] / se), G - 1)), band_km=band,
                land_out_km2=float(dd.loc[~ins, "area_km2"].sum()), land_in_km2=float(dd.loc[ins, "area_km2"].sum()),
                fac_out=int(dd.loc[~ins, "count"].sum()), fac_in=int(dd.loc[ins, "count"].sum()), clusters=G)


def run_spec(U, spec, level, group, args, band=None, fe="segment_id", cut=0.0, sub=None):
    d = U if sub is None else U[sub]
    row = dict(level=level, group=group, spec=spec)
    try:
        r = local_linear(d, band or args.band_km, fe=fe, cut=cut)
    except Exception as e:
        return {**row, "note": f"could not estimate ({e})"}
    notes = []
    if r["fac_in"] + r["fac_out"] < args.min_facilities:
        notes.append("few facilities in band")
    if r["clusters"] < 20:
        notes.append("few border stretches")
    return {**row, **r, "note": "; ".join(notes)}


def bh(p):
    p = np.asarray(p, float); o = np.argsort(p)[::-1]; m = len(p)
    adj = np.empty(m); run = 1.0
    for k, i in enumerate(o):
        run = min(run, p[i] * m / (m - k)); adj[i] = run
    return adj


def binned(D, edges):
    rows = []
    D = D.assign(bin=pd.cut(D["dist_km"], edges))
    for iv, g in D.groupby("bin", observed=True):
        a = g["area_km2"].to_numpy(); c = g["count"].to_numpy()
        if a.sum() <= 0:
            continue
        m = c.sum() / a.sum()
        cl = g["segment_id"].to_numpy(); G = len(np.unique(cl))
        se = np.nan
        if G > 1:   # linearised SE of a ratio (facilities / land), clustered by border stretch
            s_ = pd.Series(c - m * a).groupby(cl).sum().to_numpy()
            se = np.sqrt((s_ ** 2).sum() * G / (G - 1)) / a.sum()
        rows.append(dict(bin_mid_km=iv.mid, per_km2=m, ci95=1.96 * se, facilities=int(c.sum()),
                         land_km2=a.sum(), pieces=len(g), stretches=G))
    return pd.DataFrame(rows)


# --------------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sectors", required=True, type=Path, help="sector polygons (GeoJSON / GPKG)")
    ap.add_argument("--points", required=True, type=Path, help="facility points (GPKG / GeoJSON / CSV / Excel)")
    ap.add_argument("--layer", help="layer inside the points GPKG (needed if it has several)")
    ap.add_argument("--sheet", help="Excel sheet, if --points is an Excel file")
    ap.add_argument("--lon-col"); ap.add_argument("--lat-col")
    ap.add_argument("--type-col", help="points column with the facility type (to filter)")
    ap.add_argument("--keep", help='type values to keep, e.g. "Hospital|Clinic"')
    ap.add_argument("--label", default="facilities", help="name for this amenity in outputs (e.g. hospitals)")
    ap.add_argument("--city-col", help="sector column naming the city")
    ap.add_argument("--cell-m", type=float, default=200, help="grid cell side, m (default 200)")
    ap.add_argument("--band-km", type=float, default=1.0, help="RD band each side, km (default 1)")
    ap.add_argument("--buffer-m", type=float, default=2000, help="how far outside to look, m (raised to fit the band)")
    ap.add_argument("--donut-m", type=float, default=100, help="donut half-width, m (default 100)")
    ap.add_argument("--segment-m", type=float, default=500, help="border stretch length, m (default 500)")
    ap.add_argument("--snap-m", type=float, default=1.0, help="close slivers between sectors up to this width, m")
    ap.add_argument("--min-piece", type=float, default=0.1, help="drop edge pieces smaller than this share of a cell")
    ap.add_argument("--min-facilities", type=int, default=20, help="flag estimates resting on fewer facilities")
    ap.add_argument("--bins-per-side", type=int, default=10)
    ap.add_argument("--plot", action="store_true")
    ap.add_argument("--list-columns", action="store_true")
    ap.add_argument("--out", type=Path)
    args = ap.parse_args()
    out = args.out or Path("output") / f"inout_points_{args.label}"

    S = gpd.read_file(args.sectors)
    if args.list_columns:
        print(f"SECTORS ({len(S)} rows)"); [print("  ", c) for c in S.columns if c != "geometry"]
        if args.points.suffix.lower() in (".gpkg",):
            lays = list_layers(args.points)
            if len(lays) > 1:
                print(f"POINTS layers: {', '.join(lays)}  (choose with --layer)")
        P = read_points(args)
        print(f"POINTS ({len(P)} rows)"); [print("  ", c) for c in P.columns if c != "geometry"]
        return
    if args.band_km * 1000 > args.buffer_m:
        print(f"NOTE: raising --buffer-m to {args.band_km * 2000:.0f} m to fit the band and the figure.")
        args.buffer_m = args.band_km * 2000

    # ---- sectors
    if S.crs is None:
        S = S.set_crs(4326)
    S = S[S.geometry.notna() & ~S.geometry.is_empty]
    S = S[S.geom_type.isin(["Polygon", "MultiPolygon"])].copy()
    S["geometry"] = S.geometry.make_valid()
    if args.city_col:
        args.city_col = resolve(S, args.city_col, "--city-col", "sectors")
        S["_city"] = S[args.city_col].astype(str)
    else:
        S["_city"] = "all"
    print(f"\nSECTORS: {len(S)} polygons")

    # ---- points
    P = read_points(args)
    print(f"POINTS: {len(P)} rows in {args.points.name}" + (f" (layer {args.layer})" if args.layer else ""))
    if P.crs is None:
        print("  NOTE: points file has no coordinate system; assuming longitude/latitude (EPSG:4326).")
        P = P.set_crs(4326)
    P = P[P.geometry.notna() & ~P.geometry.is_empty].copy()
    nonpt = ~P.geom_type.isin(["Point"])
    if nonpt.any():
        print(f"  NOTE: {int(nonpt.sum())} features are not single points (e.g. campus polygons or multipoints);"
              " using one interior point for each.")
        P.loc[nonpt, "geometry"] = P.loc[nonpt].geometry.representative_point()
    if args.keep:
        if not args.type_col:
            sys.exit("ERROR: --keep needs --type-col.")
        tc = resolve(P, args.type_col, "--type-col", "points")
        vals = {v.strip().lower() for v in args.keep.split("|")}
        m = P[tc].astype(str).str.strip().str.lower().isin(vals)
        print(f"  kept by type: {int(m.sum())} of {len(P)}")
        if not m.any():
            sys.exit("ERROR: no points match --keep; check the spelling of the values.")
        P = P[m].copy()
    # sanity: are the points near the sectors at all? (catches swapped lon/lat)
    sb = S.to_crs(4326).total_bounds; pb = P.to_crs(4326)
    near = (pb.geometry.x.between(sb[0] - .5, sb[2] + .5) & pb.geometry.y.between(sb[1] - .5, sb[3] + .5)).mean()
    if near < 0.5:
        print(f"  WARNING: only {near:.0%} of points lie within ~50 km of the sectors. Check the points' coordinate"
              " system, or whether longitude and latitude were swapped when the file was made.")
    xy = np.round(np.c_[pb.geometry.x, pb.geometry.y], 6)
    dup = pd.DataFrame(xy).duplicated().sum()
    if dup:
        print(f"  NOTE: {int(dup)} points share exact coordinates with another point (kept; check for duplicates).")

    # ---- land pieces, city by city
    cities = sorted(S["_city"].unique())
    code = {c: k + 1 for k, c in enumerate(cities)}
    parts, base = [], 0
    tot = dict(in_zone=0, in_sectors=0, outside=0, placed=0)
    print(f"\nBUILDING LAND PIECES ({len(cities)} cities, {args.cell_m:.0f} m cells, zone {args.buffer_m:.0f} m)")
    for c in cities:
        u, nseg, acct = build_city(c, S, P, args)
        u["city_id"] = code[c]
        u["segment_id"] = u.pop("segment_local") + base
        base += nseg
        parts.append(u)
        for k in tot:
            tot[k] += acct[k]
        print(f"  city_{code[c]}: land {u.loc[u.kind=='inside','area_km2'].sum():7.1f} km2 inside |"
              f" {u.loc[u.kind=='outside','area_km2'].sum():7.1f} km2 outside | facilities {acct['in_sectors']} in, "
              f"{acct['outside']} out | {nseg} border stretches")
    U = pd.concat(parts, ignore_index=True)
    U["density"] = U["count"] / U["area_km2"]
    print(f"\nFACILITY ACCOUNTING: {len(P)} points | {tot['in_zone']} within the zone "
          f"({tot['in_sectors']} inside sectors, {tot['outside']} outside) | {tot['placed']} placed in land pieces")
    if tot["in_zone"] - tot["placed"] > 0.02 * max(tot["in_zone"], 1):
        print(f"  NOTE: {tot['in_zone'] - tot['placed']} points in the zone fell in dropped edge slivers"
              " (lower --min-piece to keep them).")

    # ---- raw densities within the band
    inb = U["dist_km"].abs() <= args.band_km
    raw = []
    print(f"\nWITHIN {args.band_km:g} km OF THE EDGE (raw, no fitting)")
    for kind in ("outside", "inside"):
        q = U[inb & (U.kind == kind)]
        f_, a_ = q["count"].sum(), q["area_km2"].sum()
        raw.append(dict(side=kind, facilities=int(f_), land_km2=a_, per_km2=f_ / a_ if a_ else np.nan))
        print(f"  {kind:<8} {int(f_):>6} {args.label} on {a_:9.1f} km2 = {f_ / a_ if a_ else float('nan'):7.3f} per km2")

    # ---- estimates
    rows = [run_spec(U, "segment_FE", "pooled", "all", args),
            run_spec(U, "segment_FE_donut", "pooled", "all", args, sub=U["dist_km"].abs() >= args.donut_m / 1000)]
    if len(cities) > 1:
        rows.append(run_spec(U, "city_FE", "pooled", "all", args, fe="city_id"))
    rows += [run_spec(U, "band_half", "pooled", "all", args, band=args.band_km / 2),
             run_spec(U, "band_double", "pooled", "all", args, band=args.band_km * 2)]
    for kind in ("inside", "outside"):
        s_ = U["kind"] == kind
        rows.append(run_spec(U, f"placebo_{kind}", "pooled", "all", args,
                             cut=float(U.loc[s_ & inb, "dist_km"].median()), sub=s_))
    if len(cities) > 1:
        for c, k in code.items():
            rows.append(run_spec(U, "segment_FE", "city", f"city_{k}", args, sub=U["city_id"] == k))
    R = pd.DataFrame(rows)
    for c in ("est", "se", "p", "band_km", "fac_out", "fac_in", "land_out_km2", "land_in_km2", "clusters", "note"):
        if c not in R:
            R[c] = np.nan
    R.insert(0, "amenity", args.label)
    R["q_bh"] = np.nan
    m = (R.level == "city") & R.p.notna()
    if m.any():
        R.loc[m, "q_bh"] = bh(R.loc[m, "p"])
    R = R[["amenity", "level", "group", "spec", "est", "se", "p", "q_bh", "band_km", "fac_out", "fac_in",
           "land_out_km2", "land_in_km2", "clusters", "note"]]

    print(f"\nJUMP IN {args.label.upper()} PER KM2 AT THE SECTOR EDGE (inside minus outside)")
    for _, r in R[R.level == "pooled"].iterrows():
        if pd.notna(r.est):
            print(f"  {r.spec:<18} {r.est:+8.3f}  (se {r.se:.3f}, p {r.p:.3f})  facilities in band: "
                  f"{int(r.fac_out)} out | {int(r.fac_in)} in   {r.note}")
        else:
            print(f"  {r.spec:<18} {r.note}")
    cr = R[(R.level == "city") & R.est.notna()]
    if len(cr):
        print(f"  by city: {len(cr)} of {len(cities)} estimable; see results.csv")

    # ---- outputs
    out.mkdir(parents=True, exist_ok=True)
    R.to_csv(out / "results.csv", index=False)
    pd.DataFrame(raw).assign(amenity=args.label, band_km=args.band_km).to_csv(out / "raw_density.csv", index=False)
    U[["kind", "city_id", "dist_km", "area_km2", "count", "density", "segment_id"]].to_csv(out / "units.csv", index=False)
    (out / "city_key.local.txt").write_text("\n".join(f"city_{k}\t{c}" for c, k in code.items()), encoding="utf-8")
    window = args.band_km * 2
    edges = np.linspace(-window, window, 2 * args.bins_per_side + 1)
    groups = [("all", "all cities", U)] + ([(f"city_{k}", f"city_{k}", U[U.city_id == k]) for k in code.values()]
                                           if len(cities) > 1 else [])
    allbins = []
    for gname, label, D in groups:
        Bn = binned(D, edges)
        if Bn.empty:
            continue
        allbins.append(Bn.assign(group=gname))
        if not args.plot:
            continue
        import matplotlib; matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        fig, ax = plt.subplots(figsize=(8, 5))
        for side, col in ((Bn.bin_mid_km < 0, "#777777"), (Bn.bin_mid_km > 0, "#1f5fa8")):
            ax.errorbar(Bn.bin_mid_km[side], Bn.per_km2[side], yerr=Bn.ci95[side], fmt="o", capsize=3, color=col)
        for sgn, col in ((-1, "#777777"), (1, "#1f5fa8")):
            w = D[(np.sign(D.dist_km) == sgn) & (D.dist_km.abs() <= args.band_km)]
            if len(w) > 2 and w["area_km2"].sum() > 0:
                c1, c0 = np.polyfit(w.dist_km, w.density, 1, w=np.sqrt(w.area_km2))
                xs = np.linspace(0, sgn * args.band_km, 20)
                ax.plot(xs, c0 + c1 * xs, color=col, lw=1.5)
        ax.axvline(0, color="gray", linestyle="--", linewidth=1)
        ax.axvspan(-args.band_km, args.band_km, color="0.93", zorder=0)
        ax.set_xlabel("Distance from the sector edge (km)   outside  <  0  <  inside")
        ax.set_ylabel(f"{args.label} per km2")
        ax.set_title(f"{args.label} at sector borders - {label}\n"
                     f"({int(D['count'].sum())} {args.label}, {D.segment_id.nunique()} border stretches)")
        e = R[(R.spec == "segment_FE") & (R.group == gname)]
        if len(e) and pd.notna(e.est.iloc[0]):
            ax.text(0.01, 0.98, f"jump (segment_FE): {e.est.iloc[0]:+.3f} per km2  (se {e.se.iloc[0]:.3f}, p {e.p.iloc[0]:.3f})",
                    transform=ax.transAxes, ha="left", va="top", fontsize=9)
        ax.text(0.99, 0.01, "95% CI, SEs clustered by border stretch; shaded = estimation band",
                transform=ax.transAxes, ha="right", va="bottom", fontsize=7, color="gray")
        fig.tight_layout()
        fig.savefig(out / f"rdplot{'' if gname == 'all' else '_' + gname}.png", dpi=150)
        plt.close(fig)
    if allbins:
        pd.concat(allbins).to_csv(out / "bins.csv", index=False)

    print(f"\nWritten to {out}: results.csv, raw_density.csv, bins.csv, units.csv"
          + (", rdplot*.png" if args.plot else "") + "  (city_key.local.txt: keep local)")
    print("Read segment_FE first. Support: donut, city_FE and both band variations similar; placebos near zero.")


if __name__ == "__main__":
    main()
