#!/usr/bin/env python3
"""
facility_type_rd.py  --  are facilities just inside sector borders a different
                         KIND (private vs public) from those just outside?

One row per facility (e.g. hospital). Outcome = 1 if the facility is private
(its government column says no), 0 if it is public. Regression-discontinuity form:

    Private_i = a + tau*Inside_i + b*Dist_i + g*(Inside_i x Dist_i) [+ city FE] + e_i
               for |Dist_i| <= band

  Dist  = signed distance (km) from the facility to the edge of the sector-covered
          area: + inside a sector, - outside. Only edges facing non-sector land
          count (edges two sectors share disappear when sectors are merged).
  tau   = jump in the probability that a facility is private, crossing from just
          outside to just inside a sector. Linear probability model.

    py -V:3.13 -m pip install geopandas pandas numpy shapely scipy pyogrio statsmodels matplotlib

    py -V:3.13 facility_type_rd.py --sectors sectors.geojson --points hospitals.shp --list-columns
    py -V:3.13 facility_type_rd.py --sectors sectors.geojson --points hospitals.shp ^
        --gov-col government --city-col CITY --label hospitals --plot

INPUTS
  --points      facility points: shapefile (.shp, with its .dbf/.shx/.prj beside
                it), GeoPackage (--layer), GeoJSON, or CSV/Excel with lon/lat
  --gov-col     yes/no column marking public (government) facilities
                (default: a column named "government"). Yes/Y/True/1 = public,
                No/N/False/0 = not public; blanks are dropped and counted.
  --outcome     private (default: 1 = not government) or public (1 = government)
  --type-col + --keep "Hospital|Clinic"   keep only these facility types
                (use it to drop labs, schools and other non-hospitals)
  --drop-col + --drop "yes"               drop rows where a column has these
                values (e.g. a military flag)

SPECIFICATIONS  (SEs clustered by border stretch, --segment-m, default 1000 m)
  main            HEADLINE: city fixed effects, straight line each side
  no_FE           no fixed effects
  segment_FE      border-stretch fixed effects (only stretches with facilities
                  on both sides contribute; often few with sparse facilities).
                  A check only: in testing it found false jumps ~10% of the
                  time at the 5% level, against ~6% for main.
  donut           drops facilities within --donut-m of the border
  band_half / band_double   half / double the band
  poly2 (or poly1)          the other polynomial order (--poly sets the main one)
  logit_AME       logit with city FE: average marginal effect of Inside, a check
                  on the linear model (needs statsmodels)
  placebo_inside / placebo_outside   fake border at the median distance within
                  each side; should be near zero
  city rows       main specification (without city FE) for each city

CONFIDENTIALITY: runs locally; outputs hold counts, codes and estimates, no
coordinates. city_k codes map to names in city_key.local.txt (keep local).

OUTPUTS (in --out, default output/type_rd_<label>)
  <label>_type_results.csv     tau (the jump): coef, se, 95% CI, p, stars, n, notes
  <label>_type_coefficients.csv  EVERY coefficient for every specification:
                               beta0 (intercept; with city FE the average over
                               cities, as reghdfe's _cons), tau, beta1, beta2
                               [beta3, beta4 with --poly 2], and beta1+beta2
                               (the slope inside), each with se, CI, p, stars
  <label>_type_regtable.csv    the same as a regression table: one column per
                               pooled specification, coefficient (stars) over
                               (se), plus N and fixed effects
  <label>_type_bins.csv        share private by distance bin (what the figure plots)
  <label>_type_rdplot[_city_k].png   with --plot: binned share with 95% CIs,
                               fitted lines each side, jump estimate
  <label>_type_facilities.csv  one row per facility: side, city, distance,
                               border stretch, outcome (no coordinates)
"""
from __future__ import annotations

import argparse
import sys
import warnings
from pathlib import Path

import numpy as np
import pandas as pd

try:
    import geopandas as gpd
    from shapely.geometry import LineString
    from shapely.ops import substring, unary_union
    from scipy import stats
except ImportError:
    sys.exit("Missing packages. Run:\n  py -V:3.13 -m pip install geopandas pandas numpy shapely scipy pyogrio statsmodels matplotlib")

ENCODINGS = ("utf-8-sig", "utf-8", "cp1252", "latin-1")
YES = {"yes", "y", "true", "t", "1", "1.0", "government", "public", "govt", "gov"}
NO = {"no", "n", "false", "f", "0", "0.0", "private"}


# ----------------------------------------------------------------------------- io
def resolve(df, name, option, where):
    if name in df.columns:
        return name
    key = str(name).strip().lower().replace(" ", "").replace("_", "")
    hits = [c for c in df.columns if str(c).strip().lower().replace(" ", "").replace("_", "") == key]
    if len(hits) == 1:
        print(f"  NOTE: {option} '{name}' matched column '{hits[0]}'.")
        return hits[0]
    # shapefiles cut column names to 10 characters
    hits = [c for c in df.columns if key.startswith(str(c).strip().lower()) and len(str(c)) == 10]
    if len(hits) == 1:
        print(f"  NOTE: {option} '{name}' matched shapefile column '{hits[0]}' (names are cut to 10 characters).")
        return hits[0]
    sys.exit(f"ERROR: {option} '{name}' is not a column in the {where} file. Run with --list-columns.")


def read_points(args):
    p = args.points
    if not p.exists():
        sys.exit(f"ERROR: {p} not found. Run from its folder or give the full path.")
    suf = p.suffix.lower()
    if suf in (".csv", ".txt", ".xlsx", ".xls", ".xlsm"):
        if suf in (".csv", ".txt"):
            df = None
            for enc in ENCODINGS:
                try:
                    df = pd.read_csv(p, encoding=enc, low_memory=False); break
                except UnicodeDecodeError:
                    continue
            if df is None:
                sys.exit(f"ERROR: could not decode {p.name}")
        else:
            df = pd.read_excel(p, sheet_name=args.sheet if args.sheet else 0)
        if args.list_columns:
            return df
        lon = resolve(df, args.lon_col or "longitude", "--lon-col", "points")
        lat = resolve(df, args.lat_col or "latitude", "--lat-col", "points")
        lo, la = pd.to_numeric(df[lon], errors="coerce"), pd.to_numeric(df[lat], errors="coerce")
        ok = lo.notna() & la.notna()
        print(f"  rows without usable coordinates (dropped): {int((~ok).sum())}")
        return gpd.GeoDataFrame(df[ok].copy(), geometry=gpd.points_from_xy(lo[ok], la[ok]), crs=4326)
    if suf == ".gpkg" and args.layer is None:
        try:
            import pyogrio
            layers = [str(r[0]) for r in pyogrio.list_layers(p)]
            if len(layers) > 1:
                sys.exit(f"ERROR: {p.name} has several layers; choose one with --layer: " + ", ".join(layers))
        except ImportError:
            pass
    return gpd.read_file(p, layer=args.layer) if args.layer else gpd.read_file(p)


def to_yesno(s: pd.Series) -> pd.Series:
    t = s.astype(str).str.strip().str.lower()
    out = pd.Series(np.nan, index=s.index)
    out[t.isin(YES)] = 1.0
    out[t.isin(NO)] = 0.0
    out[s.isna()] = np.nan
    return out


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


def distances_for_city(name, S_all, P, args, reach_m):
    """Signed distance (km) and border stretch for points near this city's sectors."""
    sc = S_all[S_all["_city"] == name]
    crs = sc.estimate_utm_crs()
    sc = sc.to_crs(crs)
    snap = args.snap_m
    covered = unary_union(sc.geometry.buffer(snap).values).buffer(-snap)
    reach = covered.buffer(reach_m)
    others = S_all.to_crs(crs)
    others = others[others.intersects(reach)]
    covered_all = unary_union(others.geometry.buffer(snap).values).buffer(-snap)
    pts = P.to_crs(crs)
    m = pts.within(reach).to_numpy()
    if not m.any():
        return pd.DataFrame({"pid": pd.Series(dtype="int64"), "dist_km": pd.Series(dtype="float64"),
                             "segment_local": pd.Series(dtype="int64"), "inside": pd.Series(dtype="int64")}), 0
    pr = pts[m]
    inside = pr.within(covered_all).to_numpy()
    segs = segments_of(covered.boundary, args.segment_m)
    sg = gpd.GeoDataFrame({"seg": np.arange(len(segs))}, geometry=segs, crs=crs)
    pp = gpd.GeoDataFrame({"pid": pr["_pid"].to_numpy()}, geometry=pr.geometry.values, crs=crs)
    nn = gpd.sjoin_nearest(pp, sg, how="left", distance_col="_d").drop_duplicates("pid")
    nn = nn.set_index("pid").loc[pr["_pid"].to_numpy()]
    d = nn["_d"].to_numpy() / 1000.0
    return pd.DataFrame({"pid": pr["_pid"].to_numpy(), "dist_km": np.where(inside, d, -d),
                         "segment_local": nn["seg"].to_numpy(), "inside": inside.astype(int)}), len(segs)


# ---------------------------------------------------------------------- estimation
def kernel_w(x, h, kind):
    if kind == "triangular":
        return np.clip(1 - np.abs(x) / h, 0, None)
    return np.ones_like(x)


def rd_ols(d, band, poly=1, fe=None, cut=0.0, kernel="uniform"):
    """y = tau*above + polynomial in x on each side [+ FE], |x| <= band.
    SEs clustered by border stretch (CR1); FE nested in clusters not counted in K."""
    dd = d.copy()
    dd["x"] = dd["dist_km"] - cut
    dd = dd[dd["x"].abs() <= band]
    dd["above"] = (dd["x"] > 0).astype(float)
    cols = ["above", "x", "x_above"]
    dd["x_above"] = dd["x"] * dd["above"]
    if poly >= 2:
        dd["x2"] = dd["x"] ** 2; dd["x2_above"] = dd["x2"] * dd["above"]; cols += ["x2", "x2_above"]
    if fe:
        dd = dd[dd.groupby(fe)["above"].transform("nunique") == 2]
    if dd["above"].nunique() < 2:
        raise ValueError("no facilities on one side")
    W = kernel_w(dd["x"].to_numpy(), band, kernel)
    Y = dd["y"].to_numpy(float); X = dd[cols].to_numpy(float); cl = dd["segment_id"].to_numpy()
    Y0, X0 = Y.copy(), X.copy()                     # before removing fixed effects (for beta0)
    if fe:
        g = dd[fe].to_numpy()
        sw = pd.Series(W).groupby(g).transform("sum").to_numpy()
        Y = Y - pd.Series(W * Y).groupby(g).transform("sum").to_numpy() / sw
        X = X - pd.DataFrame(W[:, None] * X).groupby(g).transform("sum").to_numpy() / sw[:, None]
        nfe = len(np.unique(g)); nested = pd.Series(cl).groupby(g).nunique().max() == 1
    else:
        X = np.column_stack([np.ones(len(X)), X]); cols = ["const"] + cols; nfe = 0; nested = True
    keep = X.std(axis=0) > 1e-12
    if not fe:
        keep[0] = True
    X = X[:, keep]; names = [c for c, k in zip(cols, keep) if k]
    rw = np.sqrt(W); Xw, Yw = X * rw[:, None], Y * rw
    XtX_inv = np.linalg.pinv(Xw.T @ Xw)
    b = XtX_inv @ Xw.T @ Yw
    e = Yw - Xw @ b
    G = len(np.unique(cl)); N, k = Xw.shape
    if G < 2:
        raise ValueError("fewer than 2 border stretches")
    K = k if nested else k + nfe
    meat = np.zeros((k, k))
    for idx in pd.Series(np.arange(N)).groupby(cl).indices.values():
        s_ = Xw[idx].T @ e[idx]; meat += np.outer(s_, s_)
    V = XtX_inv @ meat @ XtX_inv * (G / (G - 1)) * ((N - 1) / max(N - K, 1))
    i = names.index("above")
    se = float(np.sqrt(V[i, i])); df = G - 1
    tc = stats.t.ppf(0.975, df)
    ins = dd["above"] == 1

    # every coefficient of  y = b0 + tau*D + b1*X + b2*D*X [+ b3*X^2 + b4*D*X^2]
    def term(name, est, var):
        sd = float(np.sqrt(max(var, 0)))
        p_ = float(2 * stats.t.sf(abs(est / sd), df)) if sd > 0 else np.nan
        return dict(term=name, coef=float(est), se=sd, ci_lo=est - tc * sd, ci_hi=est + tc * sd, p=p_)
    terms = []
    if fe:   # intercept = average of the fixed effects (as reghdfe reports _cons)
        xbar = (W[:, None] * X0[:, [cols.index(n) for n in names]]).sum(0) / W.sum()
        b0 = (W * Y0).sum() / W.sum() - xbar @ b
        terms.append(term("beta0", b0, xbar @ V @ xbar))
    else:
        j = names.index("const"); terms.append(term("beta0", b[j], V[j, j]))
    for nm, lab in (("above", "tau"), ("x", "beta1"), ("x_above", "beta2"), ("x2", "beta3"), ("x2_above", "beta4")):
        if nm in names:
            j = names.index(nm); terms.append(term(lab, b[j], V[j, j]))
    if "x" in names and "x_above" in names:
        j1, j2 = names.index("x"), names.index("x_above")
        terms.append(term("slope_inside", b[j1] + b[j2], V[j1, j1] + V[j2, j2] + 2 * V[j1, j2]))
    return dict(coef=float(b[i]), se=se, ci_lo=b[i] - tc * se, ci_hi=b[i] + tc * se,
                p=float(2 * stats.t.sf(abs(b[i] / se), df)), band_km=band,
                n_in=int(ins.sum()), n_out=int((~ins).sum()),
                mean_in=float(dd.loc[ins, "y_raw"].mean()), mean_out=float(dd.loc[~ins, "y_raw"].mean()),
                clusters=G, terms=terms)


def rd_logit_ame(d, band, poly=1):
    """Logit with city FE; average marginal effect of crossing into a sector."""
    import statsmodels.api as sm
    dd = d[d["dist_km"].abs() <= band].copy()
    dd["above"] = (dd["dist_km"] > 0).astype(float)
    dd["x"] = dd["dist_km"]; dd["x_above"] = dd["x"] * dd["above"]
    cols = ["above", "x", "x_above"]
    var_c = dd.groupby("city_id")["y"].transform("nunique") > 1   # cities with no variation are perfectly predicted
    dd = dd[var_c]
    cd = pd.get_dummies(dd["city_id"], prefix="c", drop_first=True, dtype=float)
    X = sm.add_constant(pd.concat([dd[cols], cd], axis=1))
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        res = sm.Logit(dd["y"].to_numpy(float), X).fit(disp=0, cov_type="cluster",
                                                         cov_kwds={"groups": dd["segment_id"].to_numpy()})
    X1, X0 = X.copy(), X.copy()
    X1["above"] = 1.0; X0["above"] = 0.0
    X1["x_above"] = 0.0; X0["x_above"] = 0.0      # evaluated at the border (x = 0)
    X1["x"] = 0.0; X0["x"] = 0.0
    beta, V = res.params.to_numpy(), res.cov_params().to_numpy()
    def ame(bv):
        return float(np.mean(1 / (1 + np.exp(-X1.to_numpy() @ bv)) - 1 / (1 + np.exp(-X0.to_numpy() @ bv))))
    a = ame(beta)
    eps = 1e-6
    grad = np.array([(ame(beta + eps * np.eye(len(beta))[j]) - a) / eps for j in range(len(beta))])
    se = float(np.sqrt(grad @ V @ grad))
    ins = dd["above"] == 1
    pz = float(2 * stats.norm.sf(abs(a / se)))
    return dict(terms=[dict(term="tau", coef=a, se=se, ci_lo=a - 1.96 * se, ci_hi=a + 1.96 * se, p=pz)],
                coef=a, se=se, ci_lo=a - 1.96 * se, ci_hi=a + 1.96 * se, p=pz,
                band_km=band, n_in=int(ins.sum()), n_out=int((~ins).sum()),
                mean_in=float(dd.loc[ins, "y_raw"].mean()), mean_out=float(dd.loc[~ins, "y_raw"].mean()),
                clusters=dd["segment_id"].nunique())


def stars(p):
    if p is None or not np.isfinite(p):
        return ""
    return "***" if p < 0.01 else "**" if p < 0.05 else "*" if p < 0.10 else ""


def pfmt(p):
    return "p < 0.001" if p < 0.001 else f"p {p:.3f}"


def bh(p):
    p = np.asarray(p, float); o = np.argsort(p)[::-1]; m = len(p)
    adj = np.empty(m); run = 1.0
    for k, i in enumerate(o):
        run = min(run, p[i] * m / (m - k)); adj[i] = run
    return adj


def binned(D, edges):
    rows = []
    b = np.clip(np.searchsorted(edges, D["dist_km"].to_numpy(), side="left") - 1, 0, len(edges) - 2)
    D = D.assign(_b=b)
    for bi, iv in enumerate(pd.IntervalIndex.from_breaks(edges)):
        g = D[D["_b"] == bi]
        n = len(g)
        if n == 0:
            continue
        m = g["y_raw"].mean()
        cl = g["segment_id"].to_numpy(); G = len(np.unique(cl)); se = np.nan
        if G > 1:
            s_ = pd.Series(g["y_raw"].to_numpy() - m).groupby(cl).sum().to_numpy()
            se = np.sqrt((s_ ** 2).sum() * G / (G - 1)) / n
        rows.append(dict(bin_mid_km=iv.mid, share=m, ci95=1.96 * se, facilities=n, stretches=G))
    return pd.DataFrame(rows)


# --------------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sectors", required=True, type=Path)
    ap.add_argument("--points", required=True, type=Path)
    ap.add_argument("--layer"); ap.add_argument("--sheet")
    ap.add_argument("--lon-col"); ap.add_argument("--lat-col")
    ap.add_argument("--gov-col", default="government", help="yes/no column marking public facilities")
    ap.add_argument("--outcome", choices=["private", "public"], default="private")
    ap.add_argument("--type-col"); ap.add_argument("--keep", help='types to keep, e.g. "Hospital|Clinic"')
    ap.add_argument("--drop-col"); ap.add_argument("--drop", help='values of --drop-col to drop, e.g. "yes"')
    ap.add_argument("--city-col", help="sector column naming the city")
    ap.add_argument("--label", default="hospitals")
    ap.add_argument("--band-km", type=float, default=1.5, help="bandwidth each side, km (default 1.5)")
    ap.add_argument("--poly", type=int, choices=[1, 2], default=1, help="1 = straight line each side, 2 = quadratic")
    ap.add_argument("--kernel", choices=["uniform", "triangular"], default="uniform")
    ap.add_argument("--donut-m", type=float, default=100)
    ap.add_argument("--segment-m", type=float, default=1000, help="border stretch length for clustering, m (default 1000)")
    ap.add_argument("--snap-m", type=float, default=1.0)
    ap.add_argument("--min-side", type=int, default=10, help="flag estimates with fewer facilities on a side")
    ap.add_argument("--bins-per-side", type=int, default=8)
    ap.add_argument("--plot", action="store_true")
    ap.add_argument("--list-columns", action="store_true")
    ap.add_argument("--out", type=Path)
    args = ap.parse_args()
    out = args.out or Path("output") / f"type_rd_{args.label}"

    S = gpd.read_file(args.sectors)
    if args.list_columns:
        print(f"SECTORS ({len(S)} rows)"); [print("  ", c) for c in S.columns if c != "geometry"]
        P = read_points(args)
        print(f"POINTS ({len(P)} rows)"); [print("  ", c) for c in P.columns if c != "geometry"]
        return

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

    # ---- facilities
    P = read_points(args)
    print(f"FACILITIES: {len(P)} rows in {args.points.name}")
    if P.crs is None:
        print("  NOTE: no coordinate system in the points file; assuming longitude/latitude (EPSG:4326).")
        P = P.set_crs(4326)
    P = P[P.geometry.notna() & ~P.geometry.is_empty].copy()
    nonpt = ~P.geom_type.isin(["Point"])
    if nonpt.any():
        print(f"  NOTE: {int(nonpt.sum())} features are not single points; using one interior point each.")
        P.loc[nonpt, "geometry"] = P.loc[nonpt].geometry.representative_point()
    if args.keep:
        if not args.type_col:
            sys.exit("ERROR: --keep needs --type-col.")
        tc = resolve(P, args.type_col, "--type-col", "points")
        vals = {v.strip().lower() for v in args.keep.split("|")}
        m = P[tc].astype(str).str.strip().str.lower().isin(vals)
        print(f"  kept by type: {int(m.sum())} of {len(P)}")
        P = P[m].copy()
    if args.drop:
        if not args.drop_col:
            sys.exit("ERROR: --drop needs --drop-col.")
        dc = resolve(P, args.drop_col, "--drop-col", "points")
        vals = {v.strip().lower() for v in args.drop.split("|")}
        m = P[dc].astype(str).str.strip().str.lower().isin(vals)
        print(f"  dropped by {dc}: {int(m.sum())}")
        P = P[~m].copy()
    gc = resolve(P, args.gov_col, "--gov-col", "points")
    gov = to_yesno(P[gc])
    bad = P[gc].notna() & gov.isna()
    print(f"  {gc}: yes={int((gov == 1).sum())}  no={int((gov == 0).sum())}  blank={int(P[gc].isna().sum())}"
          f"  unreadable={int(bad.sum())}")
    if bad.any():
        print("  NOTE: values other than yes/no were dropped; check the column's spelling of yes/no.")
    P = P[gov.notna()].copy()
    P["_public"] = gov[gov.notna()].to_numpy()
    if P["_public"].nunique() < 2:
        sys.exit("ERROR: every facility has the same government value; nothing to compare.")
    P["_pid"] = np.arange(len(P))
    sb = S.to_crs(4326).total_bounds; pb = P.to_crs(4326)
    near = (pb.geometry.x.between(sb[0] - .5, sb[2] + .5) & pb.geometry.y.between(sb[1] - .5, sb[3] + .5)).mean()
    if near < 0.5:
        print(f"  WARNING: only {near:.0%} of facilities lie within ~50 km of the sectors (coordinate system? swapped lon/lat?).")

    # ---- signed distances, city by city (a facility near two cities keeps the nearer)
    cities = sorted(S["_city"].unique())
    code = {c: k + 1 for k, c in enumerate(cities)}
    reach_m = max(args.band_km * 2, 0.5) * 1000
    parts, base = [], 0
    for c in cities:
        t, nseg = distances_for_city(c, S, P, args, reach_m)
        t["city_id"] = code[c]
        t["segment_id"] = t.pop("segment_local") + base
        base += nseg
        parts.append(t)
    F = pd.concat(parts, ignore_index=True)
    # cities with no facilities nearby contribute empty tables; keep every column numeric
    F = F.astype({"pid": "int64", "dist_km": "float64", "segment_id": "int64", "inside": "int64", "city_id": "int64"})
    if F.empty:
        sys.exit("ERROR: no facilities lie near any sector edge. Check that both files cover the same area.")
    none_near = sorted(set(code.values()) - set(F["city_id"].unique()))
    if none_near:
        print(f"  NOTE: no facilities near the sector edge in {len(none_near)} cities: "
              + ", ".join(f"city_{k}" for k in none_near))
    F = F.loc[F.groupby("pid")["dist_km"].apply(lambda s: s.abs().idxmin())].reset_index(drop=True)
    F["y_raw"] = P.set_index("_pid").loc[F["pid"], "_public"].to_numpy().astype(float)
    F["y"] = F["y_raw"] if args.outcome == "public" else 1 - F["y_raw"]
    F["y_raw"] = F["y"]
    F["kind"] = np.where(F["inside"] == 1, "inside", "outside")
    lab_y = "public" if args.outcome == "public" else "private"

    inb = F["dist_km"].abs() <= args.band_km
    print(f"\nFACILITIES WITHIN {args.band_km:g} km OF A SECTOR EDGE: {int(inb.sum())}"
          f" ({int((inb & (F.inside == 1)).sum())} inside, {int((inb & (F.inside == 0)).sum())} outside)")
    for kind in ("outside", "inside"):
        q = F[inb & (F.kind == kind)]
        if len(q):
            print(f"  {kind:<8} share {lab_y}: {q.y.mean():.3f}  ({int(q.y.sum())} of {len(q)})")
    if F.loc[inb, "y"].sum() < 20 or (1 - F.loc[inb, "y"]).sum() < 20:
        print(f"  NOTE: fewer than 20 {lab_y} or non-{lab_y} facilities in the band; estimates will be imprecise.")

    # ---- estimates
    other = 2 if args.poly == 1 else 1
    rows, trows = [], []
    def add(spec, level, group, fn):
        try:
            r = fn()
            for t in r.pop("terms", []):
                trows.append(dict(level=level, group=group, spec=spec, **t))
            notes = []
            if min(r["n_in"], r["n_out"]) < args.min_side:
                notes.append("few facilities on a side")
            if r["clusters"] < 20:
                notes.append("few border stretches")
            rows.append(dict(level=level, group=group, spec=spec, **r, note="; ".join(notes)))
        except Exception as e:
            rows.append(dict(level=level, group=group, spec=spec, note=f"could not estimate ({e})"))
    multi = len(cities) > 1
    cfe = "city_id" if multi else None
    h, k_ = args.band_km, args.kernel
    add("main", "pooled", "all", lambda: rd_ols(F, h, args.poly, fe=cfe, kernel=k_))
    add("no_FE", "pooled", "all", lambda: rd_ols(F, h, args.poly, fe=None, kernel=k_))
    add("segment_FE", "pooled", "all", lambda: rd_ols(F, h, args.poly, fe="segment_id", kernel=k_))
    add("donut", "pooled", "all", lambda: rd_ols(F[F.dist_km.abs() >= args.donut_m / 1000], h, args.poly, fe=cfe, kernel=k_))
    add("band_half", "pooled", "all", lambda: rd_ols(F, h / 2, args.poly, fe=cfe, kernel=k_))
    add("band_double", "pooled", "all", lambda: rd_ols(F, h * 2, args.poly, fe=cfe, kernel=k_))
    add(f"poly{other}", "pooled", "all", lambda: rd_ols(F, h, other, fe=cfe, kernel=k_))
    add("logit_AME", "pooled", "all", lambda: rd_logit_ame(F, h, args.poly))
    for kind in ("inside", "outside"):
        s_ = F[F.kind == kind]
        cut = float(s_.loc[s_.dist_km.abs() <= h, "dist_km"].median()) if len(s_) else 0.0
        add(f"placebo_{kind}", "pooled", "all", lambda s_=s_, cut=cut: rd_ols(s_, h, args.poly, fe=cfe, cut=cut, kernel=k_))
    if multi:
        for c, k in code.items():
            add("main", "city", f"city_{k}", lambda k=k: rd_ols(F[F.city_id == k], h, args.poly, fe=None, kernel=k_))
    R = pd.DataFrame(rows)
    for c in ("coef", "se", "ci_lo", "ci_hi", "p", "band_km", "n_in", "n_out", "mean_in", "mean_out", "clusters", "note"):
        if c not in R:
            R[c] = np.nan
    R["stars"] = R["p"].map(stars)
    R["q_bh"] = np.nan
    m = (R.level == "city") & R.p.notna()
    if m.any():
        R.loc[m, "q_bh"] = bh(R.loc[m, "p"])
    R.insert(0, "amenity", args.label)
    R["outcome"] = lab_y
    R["unit"] = f"probability a facility is {lab_y}, inside minus outside (percentage points / 100)"
    R = R[["amenity", "outcome", "level", "group", "spec", "coef", "se", "ci_lo", "ci_hi", "p", "stars", "q_bh",
           "band_km", "n_in", "n_out", "mean_in", "mean_out", "clusters", "unit", "note"]]

    fit = "straight-line" if args.poly == 1 else "quadratic"
    print(f"\nJUMP IN P({lab_y.upper()}) AT THE SECTOR EDGE, inside minus outside  ({fit} fit, {args.kernel} kernel,"
          f" band +/-{h:g} km)")
    print(f"  {'spec':<16} {'coef':>10} {'se':>7}   {'95% CI':<19} {'p':>6}   {'in':>5} {'out':>5}  note")
    for _, r in R[R.level == "pooled"].iterrows():
        if pd.notna(r.coef):
            print(f"  {r.spec:<16} {r.coef:+7.3f}{r.stars:<3} {r.se:7.3f}   [{r.ci_lo:+.3f}, {r.ci_hi:+.3f}]  {r.p:6.3f}"
                  f"   {int(r.n_in):>5} {int(r.n_out):>5}  {r.note}")
        else:
            print(f"  {r.spec:<16} {r.note}")
    cr = R[(R.level == "city") & R.coef.notna()]
    if len(cr):
        print(f"  by city: {len(cr)} of {len(cities)} estimable (see results file)")
    hd = R[(R.level == "pooled") & (R.spec == "main")].iloc[0]
    if pd.notna(hd.coef):
        print(f"\nHEADLINE: facilities just inside sectors are {100 * hd.coef:+.1f} percentage points"
              f" {'more' if hd.coef > 0 else 'less'} likely to be {lab_y} than those just outside"
              f" ({stars(hd.p) or 'not significant'}; 95% CI {100 * hd.ci_lo:+.1f} to {100 * hd.ci_hi:+.1f}; {pfmt(hd.p)})")
    print("  Stars: *** p<0.01, ** p<0.05, * p<0.10. Placebos should be near zero.")

    # ---- outputs
    out.mkdir(parents=True, exist_ok=True)
    L = args.label
    R.to_csv(out / f"{L}_type_results.csv", index=False)

    # ---- all coefficients: long file + regression-style table
    labels = {"tau": "tau: Inside (D)", "beta1": "beta1: Distance (X)", "beta2": "beta2: Inside x Distance (D*X)",
              "beta3": "beta3: Distance^2", "beta4": "beta4: Inside x Distance^2",
              "slope_inside": "beta1+beta2: slope inside", "beta0": "beta0: Intercept"}
    T = pd.DataFrame(trows)
    if len(T):
        T["stars"] = T["p"].map(stars)
        T["label"] = T["term"].map(labels)
        T.insert(0, "amenity", L)
        T.to_csv(out / f"{L}_type_coefficients.csv", index=False)
        order = ["tau", "beta1", "beta2", "beta3", "beta4", "slope_inside", "beta0"]
        pooled_specs = [sp for sp in R.loc[R.level == "pooled", "spec"] if (T.spec == sp).any()]
        tab = []
        for term_ in order:
            if not ((T.term == term_) & (T.level == "pooled")).any():
                continue
            r1, r2 = [labels[term_]], [""]
            for sp in pooled_specs:
                q = T[(T.level == "pooled") & (T.spec == sp) & (T.term == term_)]
                if len(q):
                    q = q.iloc[0]; r1.append(f"{q.coef:.4f}{q.stars}"); r2.append(f"({q.se:.4f})")
                else:
                    r1.append(""); r2.append("")
            tab += [r1, r2]
        for lab_, col in (("N inside", "n_in"), ("N outside", "n_out"), ("Border stretches", "clusters"),
                          ("Band (km)", "band_km")):
            row_ = [lab_]
            for sp in pooled_specs:
                v = R.loc[(R.level == "pooled") & (R.spec == sp), col].iloc[0]
                row_.append("" if pd.isna(v) else (f"{v:g}" if col == "band_km" else f"{int(v)}"))
            tab.append(row_)
        fe_lab = {"main": "City", "segment_FE": "Border stretch", "no_FE": "No", "logit_AME": "City (logit)"}
        tab.append(["Fixed effects"] + [fe_lab.get(sp, "City" if multi else "No") for sp in pooled_specs])
        pd.DataFrame(tab, columns=["term"] + pooled_specs).to_csv(out / f"{L}_type_regtable.csv", index=False)

        print(f"\nALL COEFFICIENTS, main specification:  {lab_y.capitalize()}_i = beta0 + tau*D_i + beta1*X_i"
              f" + beta2*D_i*X_i{' + beta3*X_i^2 + beta4*D_i*X_i^2' if args.poly == 2 else ''} + e_i")
        print(f"  {'term':<34} {'coef':>10} {'se':>8}   {'95% CI':<21} {'p':>6}")
        for _, q in T[(T.level == "pooled") & (T.spec == "main")].set_index("term").reindex(order).dropna(subset=["coef"]).iterrows():
            print(f"  {q.label:<34} {q.coef:+8.4f}{q.stars:<3}{q.se:7.4f}   [{q.ci_lo:+.4f}, {q.ci_hi:+.4f}]  {q.p:6.3f}")
        print("  X = signed distance in km (+ inside, - outside). beta1 = change in P per km on the outside;"
              "\n  beta1+beta2 = change per km on the inside; beta0 = P just outside the border"
              + (" (average over cities)." if multi else "."))
    F[["kind", "city_id", "dist_km", "segment_id", "y"]].rename(columns={"y": lab_y}).to_csv(
        out / f"{L}_type_facilities.csv", index=False)
    (out / "city_key.local.txt").write_text("\n".join(f"city_{k}\t{c}" for c, k in code.items()), encoding="utf-8")
    edges = np.linspace(-h, h, 2 * args.bins_per_side + 1)
    groups = [("all", "all cities", F)] + ([(f"city_{k}", f"city_{k}", F[F.city_id == k]) for k in code.values()]
                                          if multi else [])
    allb = []
    for gname, label, D in groups:
        D = D[D.dist_km.abs() <= h]
        if len(D) < 2 * args.min_side or D.kind.nunique() < 2:
            continue
        B = binned(D, edges)
        allb.append(B.assign(group=gname))
        if not args.plot:
            continue
        import matplotlib; matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        fig, ax = plt.subplots(figsize=(8, 5))
        for side, col in ((B.bin_mid_km < 0, "#777777"), (B.bin_mid_km > 0, "#1f5fa8")):
            ax.errorbar(B.bin_mid_km[side], B.share[side], yerr=B.ci95[side], fmt="o", capsize=3, color=col)
        for sgn, col in ((-1, "#777777"), (1, "#1f5fa8")):
            w = D[np.sign(D.dist_km) == sgn]
            if len(w) > args.poly + 1:
                cf = np.polyfit(w.dist_km, w.y_raw, args.poly)
                xs = np.linspace(0, sgn * h, 40)
                ax.plot(xs, np.polyval(cf, xs), color=col, lw=1.5)
        ax.axvline(0, color="gray", linestyle="--", linewidth=1)
        ax.set_xlim(-h * 1.05, h * 1.05)
        ax.set_xlabel("Distance from the sector edge (km)   outside  <  0  <  inside")
        ax.set_ylabel(f"Share of {L} that are {lab_y}")
        ax.set_title(f"{L.capitalize()}: share {lab_y} at sector borders - {label}\n"
                     f"({int((D.kind == 'inside').sum())} inside, {int((D.kind == 'outside').sum())} outside, "
                     f"within {h:g} km)")
        e = R[(R.spec == "main") & (R.group == gname)]
        if len(e) and pd.notna(e.coef.iloc[0]):
            e = e.iloc[0]
            ax.text(0.01, 0.98, f"Jump at the edge: {e.coef:+.3f}{e.stars}  ({fit} fit)\n"
                    f"se {e.se:.3f}  |  95% CI {e.ci_lo:+.3f} to {e.ci_hi:+.3f}  |  {pfmt(e.p)}",
                    transform=ax.transAxes, ha="left", va="top", fontsize=10,
                    bbox=dict(boxstyle="round", facecolor="white", edgecolor="0.7"))
        ax.text(0.99, 0.01, "95% CI, SEs clustered by border stretch", transform=ax.transAxes,
                ha="right", va="bottom", fontsize=7, color="gray")
        lo, hi = ax.get_ylim()
        ax.set_ylim(max(-0.05, lo), min(1.05, hi) + 0.15 * (min(1.05, hi) - max(-0.05, lo)))
        fig.tight_layout()
        fig.savefig(out / f"{L}_type_rdplot{'' if gname == 'all' else '_' + gname}.png", dpi=150)
        plt.close(fig)
    if allb:
        pd.concat(allb).to_csv(out / f"{L}_type_bins.csv", index=False)
    print(f"\nWritten to {out}: {L}_type_results.csv, {L}_type_coefficients.csv, {L}_type_regtable.csv,"
          f" {L}_type_bins.csv, {L}_type_facilities.csv"
          + (f", {L}_type_rdplot*.png" if args.plot else "") + "  (city_key.local.txt: keep local)")


if __name__ == "__main__":
    main()
