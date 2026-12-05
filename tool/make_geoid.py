#!/usr/bin/env python3
"""Build assets/geoid/egm96_30min.bin, the geoid grid the app uses to turn
Android's GPS height (above the WGS84 ellipsoid) into height above sea level.

Source: the EGM96 15-minute geoid undulation grid (NGA/NASA, public domain) in
the GTX form distributed with PROJ:

    https://download.osgeo.org/proj/vdatum/egm96_15/egm96_15.gtx

    python3 tool/make_geoid.py egm96_15.gtx assets/geoid/egm96_30min.bin

Every second node is kept (30 arc-minutes), stored as centimetres in int16.
Against the full grid that costs 0.14 m RMS worldwide and at most about 1.2 m
in the Alps, far below what GPS altitude is good for; the file is 520 KB.

Output layout (little-endian): "GEOD", uint16 version = 1, uint16 rows,
uint16 columns, uint16 cells per degree, then rows * columns int16 values in
centimetres, row by row from 90 S northwards, each row from 180 W eastwards.
"""
import struct
import sys

KEEP_EVERY = 2

# NGA's own check values for EGM96 (latitude, east longitude, undulation in m).
CHECKS = [
    (38.6281550, 269.7791550, -31.628),
    (-14.6212170, 305.0211140, -2.969),
    (46.8743190, 102.4487290, -43.575),
    (-23.6174460, 133.8747120, 15.871),
    (38.6254730, 359.9995000, 50.066),
    (-0.4667440, 0.0023000, 17.329),
]


def bilinear(grid, rows, cols, per_degree, lat, lon):
    y = (lat + 90.0) * per_degree
    x = ((lon + 180.0) % 360.0) * per_degree
    iy = min(int(y), rows - 2)
    ix = int(x) % cols
    fy, fx = y - iy, x - int(x)
    ix1 = (ix + 1) % cols
    a, b = grid[iy * cols + ix], grid[iy * cols + ix1]
    c, d = grid[(iy + 1) * cols + ix], grid[(iy + 1) * cols + ix1]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def main():
    src, dst = sys.argv[1], sys.argv[2]
    raw = open(src, 'rb').read()
    lat0, lon0, dlat, dlon, rows, cols = struct.unpack('>ddddii', raw[:40])
    if (lat0, lon0, dlat, dlon, rows, cols) != (-90.0, -180.0, 0.25, 0.25, 721, 1440):
        sys.exit('unexpected grid: %r' % ((lat0, lon0, dlat, dlon, rows, cols),))
    full = struct.unpack('>%df' % (rows * cols), raw[40:])
    for lat, lon, want in CHECKS:
        got = bilinear(full, rows, cols, 4, lat, lon)
        if abs(got - want) > 0.1:
            sys.exit('source does not match NGA check value at %s, %s: %.3f, expected %.3f' % (lat, lon, got, want))

    out_rows = (rows - 1) // KEEP_EVERY + 1
    out_cols = cols // KEEP_EVERY
    cm = []
    for r in range(0, rows, KEEP_EVERY):
        for c in range(0, cols, KEEP_EVERY):
            cm.append(int(round(full[r * cols + c] * 100)))
    assert len(cm) == out_rows * out_cols and max(abs(v) for v in cm) < 32768
    worst = 0.0
    for lat, lon, want in CHECKS:
        got = bilinear(cm, out_rows, out_cols, 4 // KEEP_EVERY, lat, lon) / 100.0
        worst = max(worst, abs(got - want))
        print('%11.6f %11.6f  NGA %8.3f  this grid %8.3f' % (lat, lon, want, got))
    with open(dst, 'wb') as f:
        f.write(b'GEOD' + struct.pack('<HHHH', 1, out_rows, out_cols, 4 // KEEP_EVERY))
        f.write(struct.pack('<%dh' % len(cm), *cm))
    print('wrote %s: %d x %d, worst check difference %.2f m' % (dst, out_rows, out_cols, worst))


if __name__ == '__main__':
    main()
