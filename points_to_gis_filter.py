#!/usr/bin/env python3
"""
points_to_gis_filter.py  --  like points_to_gis.py, but keeps only the rows
                             whose flag column says "no" (or another value)

    py -V:3.13 -m pip install geopandas pandas openpyxl
    py -V:3.13 points_to_gis_filter.py --input outside.xlsx --list-columns
    py -V:3.13 points_to_gis_filter.py --input outside.xlsx --flag-col "In sector" --out not_in_sector.gpkg
    py -V:3.13 points_to_gis_filter.py --input outside.xlsx --flag-col "In sector" ^
        --flag-value "no|n|0" --out not_in_sector.gpkg --check-against sectors.geojson

  --flag-col    REQUIRED: the column to filter on
  --flag-value  value(s) to keep, separated by | (default: no). Matching ignores
                capitals and surrounding spaces, so No, NO and " no " all count.
                Blank cells never count as "no" (blank is unknown, not no).

  --input       .xlsx / .xls / .csv with longitude and latitude in their own columns
  --out         output file; .gpkg -> GeoPackage, .geojson -> GeoJSON
                (default: same name as the input, .gpkg)
  --lon-col / --lat-col   column names, if not plainly named (lon, longitude, x ...)
  --sheet       Excel sheet (default: the first)
  --type-col + --keep "A|B"   keep only rows whose type is A or B
                (ignores capitals and surrounding spaces)
  --layer       layer name inside the GeoPackage (default: facilities)
  --check-against sectors.geojson   recommended: confirms the points fall near
                your sector layer, and swaps lon/lat if the swapped version fits
                better (needed where longitudes are under 90, e.g. Pakistan,
                because then a swap still looks like valid latitude)
  --swap        force a lon/lat swap

Every column of the input is kept as an attribute, so you can label and filter
in QGIS. Coordinates are written as WGS84 longitude/latitude (EPSG:4326).
Rows without usable coordinates are dropped and counted. If longitude and
latitude look swapped (latitude outside -90..90), the script swaps them and
says so. Runs locally; prints counts only.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np
import pandas as pd

try:
    import geopandas as gpd
except ImportError:
    sys.exit("Missing packages. Run:\n  py -V:3.13 -m pip install geopandas pandas openpyxl")

ENCODINGS = ("utf-8-sig", "utf-8", "cp1252", "latin-1")
LON_NAMES = ("lon", "long", "longitude", "lng", "x", "lon_dd", "longitude_dd")
LAT_NAMES = ("lat", "latitude", "y", "lat_dd", "latitude_dd")


def read_table(path: Path, sheet: str | None) -> pd.DataFrame:
    if path.suffix.lower() in (".xlsx", ".xlsm", ".xls"):
        return pd.read_excel(path, sheet_name=sheet if sheet else 0)
    for enc in ENCODINGS:
        try:
            return pd.read_csv(path, encoding=enc, low_memory=False)
        except UnicodeDecodeError:
            continue
    sys.exit(f"ERROR: could not read {path.name} with any common text encoding.")


def resolve(df: pd.DataFrame, name: str, option: str) -> str:
    if name in df.columns:
        return name
    key = str(name).strip().lower().replace(" ", "")
    hits = [c for c in df.columns if str(c).strip().lower().replace(" ", "") == key]
    if len(hits) == 1:
        return hits[0]
    sys.exit(f"ERROR: {option} '{name}' is not a column. Run with --list-columns to see the names.")


def find_col(df: pd.DataFrame, name: str | None, names: tuple[str, ...], what: str, option: str) -> str:
    if name:
        return resolve(df, name, option)
    hits = [c for c in df.columns if str(c).strip().lower() in names]
    if len(hits) == 1:
        return hits[0]
    sys.exit(f"ERROR: could not tell which column holds {what}; pass {option} (see --list-columns).")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--input", required=True, type=Path)
    ap.add_argument("--out", type=Path)
    ap.add_argument("--sheet")
    ap.add_argument("--lon-col")
    ap.add_argument("--lat-col")
    ap.add_argument("--flag-col", help="column to filter on (required unless --list-columns)")
    ap.add_argument("--flag-value", default="no", help='value(s) to keep, e.g. "no" or "no|n|0" (default: no)')
    ap.add_argument("--type-col")
    ap.add_argument("--keep", help='type values to keep, e.g. "Hospital|Clinic"')
    ap.add_argument("--layer", default="facilities")
    ap.add_argument("--check-against", type=Path, help="reference layer (e.g. the sectors GeoJSON)")
    ap.add_argument("--swap", action="store_true", help="swap longitude and latitude")
    ap.add_argument("--list-columns", action="store_true")
    args = ap.parse_args()

    if not args.input.exists():
        sys.exit(f"ERROR: {args.input} not found. Run from its folder or give the full path.")
    df = read_table(args.input, args.sheet)
    if args.list_columns:
        print(f"{len(df)} rows. Columns:")
        for c in df.columns:
            print("  ", c)
        return

    lon_c = find_col(df, args.lon_col, LON_NAMES, "longitude", "--lon-col")
    lat_c = find_col(df, args.lat_col, LAT_NAMES, "latitude", "--lat-col")
    print(f"Read {len(df)} rows")

    if not args.flag_col:
        sys.exit("ERROR: give --flag-col, the column holding the yes/no flag (see --list-columns).")
    fc = resolve(df, args.flag_col, "--flag-col")
    raw = df[fc]
    txt = raw.astype(str).str.strip().str.lower()
    # numbers stored as numbers: 0 -> "0", 0.0 -> "0"
    num = pd.to_numeric(raw, errors="coerce")
    txt = txt.where(num.isna(), num.map(lambda v: f"{v:g}"))
    blank = raw.isna() | txt.isin({"", "nan", "none", "null", "na", "n/a"})
    want = {v.strip().lower() for v in args.flag_value.split("|")}
    m = txt.isin(want) & ~blank
    print(f"  {fc}: {int(m.sum())} rows match '{args.flag_value}' | {int((~m & ~blank).sum())} other values |"
          f" {int(blank.sum())} blank")
    if not m.any():
        sys.exit("ERROR: no rows match --flag-value. Check how the column writes 'no' (e.g. N, 0, FALSE)"
                 " and pass those with --flag-value \"no|n|0|false\".")
    df = df[m].copy()

    if args.keep:
        if not args.type_col:
            sys.exit("ERROR: --keep needs --type-col naming the type column.")
        tc = resolve(df, args.type_col, "--type-col")
        vals = {v.strip().lower() for v in args.keep.split("|")}
        m = df[tc].astype(str).str.strip().str.lower().isin(vals)
        print(f"  kept by type: {int(m.sum())} of {len(df)}")
        if m.sum() == 0:
            sys.exit("ERROR: no rows match --keep; check spelling of the type values.")
        df = df[m].copy()

    lon = pd.to_numeric(df[lon_c].astype(str).str.strip().str.replace(",", ".", regex=False), errors="coerce")
    lat = pd.to_numeric(df[lat_c].astype(str).str.strip().str.replace(",", ".", regex=False), errors="coerce")
    ok = lon.notna() & lat.notna()
    print(f"  rows with numeric coordinates: {int(ok.sum())}  (dropped {int((~ok).sum())} blank or non-numeric)")

    # swapped columns? latitude must lie in -90..90
    bad_lat = ok & (lat.abs() > 90)
    if bad_lat.sum() > 0.5 * ok.sum() and (lon[ok].abs() <= 90).all():
        print("  NOTE: latitudes are outside -90..90 but longitudes are not: the columns look swapped; swapping.")
        lon, lat = lat, lon
    if args.swap:
        print("  --swap: swapping longitude and latitude")
        lon, lat = lat, lon
    if args.check_against:
        ref = gpd.read_file(args.check_against)
        ref = ref.to_crs(4326) if ref.crs is not None else ref.set_crs(4326)
        bx0, by0, bx1, by1 = ref.total_bounds
        pad = 0.5   # degrees, ~50 km
        def near(xs, ys):
            return (xs.between(bx0 - pad, bx1 + pad) & ys.between(by0 - pad, by1 + pad))[ok].mean()
        a, b = near(lon, lat), near(lat, lon)
        print(f"  share of points within ~50 km of the reference layer: {a:.0%} as given, {b:.0%} if swapped")
        if b > a and b > 0.5:
            print("  NOTE: swapped fits the reference layer better; swapping longitude and latitude.")
            lon, lat = lat, lon
        elif max(a, b) < 0.5:
            print("  WARNING: most points are far from the reference layer either way; check the coordinate columns.")
    out_of_range = ok & ((lat.abs() > 90) | (lon.abs() > 180))
    if out_of_range.any():
        print(f"  dropped {int(out_of_range.sum())} rows with coordinates out of range "
              "(projected metres, or degrees-minutes text?)")
    zero = ok & (lon == 0) & (lat == 0)
    if zero.any():
        print(f"  dropped {int(zero.sum())} rows at 0,0 (usually a missing-value placeholder)")
    keep = ok & ~out_of_range & ~zero
    if keep.sum() == 0:
        sys.exit("ERROR: no usable coordinates left.")

    attrs = df.loc[keep].copy()
    # GeoPackage/GeoJSON dislike mixed-type object columns; write them as text
    for c in attrs.columns:
        if attrs[c].dtype == object:
            attrs[c] = attrs[c].where(attrs[c].isna(), attrs[c].astype(str))
    attrs.columns = [str(c) for c in attrs.columns]
    g = gpd.GeoDataFrame(attrs, geometry=gpd.points_from_xy(lon[keep], lat[keep]), crs=4326)

    out = args.out or args.input.with_name(args.input.stem + "_no.gpkg")
    out.parent.mkdir(parents=True, exist_ok=True)
    ext = out.suffix.lower()
    if ext == ".gpkg":
        g.to_file(out, driver="GPKG", layer=args.layer)
    elif ext in (".geojson", ".json"):
        g.to_file(out, driver="GeoJSON")
    else:
        sys.exit("ERROR: --out must end in .gpkg or .geojson")

    x0, y0, x1, y1 = g.total_bounds
    print(f"\nWrote {len(g)} points to {out}")
    print(f"  spread: about {(x1 - x0) * 111 * np.cos(np.radians((y0 + y1) / 2)):.0f} km east-west, "
          f"{(y1 - y0) * 111:.0f} km north-south")
    print("  In QGIS: Layer > Add Layer > Add Vector Layer, or drag the file onto the map.")


if __name__ == "__main__":
    main()
