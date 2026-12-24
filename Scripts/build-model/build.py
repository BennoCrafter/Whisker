"""Builds mx-master-4.usdz from the raw scan "Logitech MX Master 4 3D Scan" by Noah (CC BY-NC 4.0).

  https://www.printables.com/model/1750909-logitech-mx-master-4-3d-scan

  uv venv --python 3.12 /tmp/mx-venv
  uv pip install --python /tmp/mx-venv/bin/python -r requirements.txt
  /tmp/mx-venv/bin/python -I build.py "mx master 4 scan.obj" mx-master-4.usdz

Works in millimetres, Y up, front +Z, thumb side +X; the USDZ is in metres.
"""
import sys
import numpy as np
import pymeshlab
import scipy.sparse as sp
from meshoptimizer import SIMPLIFY_LOCK_BORDER, simplify
from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdUtils
from scipy.interpolate import PchipInterpolator, RBFInterpolator, splev, splprep
from scipy.ndimage import gaussian_filter1d
from scipy.optimize import least_squares
from scipy.sparse.csgraph import connected_components
from scipy.sparse.linalg import cg
from scipy.spatial import cKDTree

SEAM = 0.2         # half width of the dark seam strip
SEAM_DEPTH = 0.45
RIPPLE, RIPPLE_PERIOD, RIPPLE_CENTRE = .09, 2.1, (-1, -7.5)  # haptic panel; centre in side view (-z, y)
WHEEL_X = -9.85    # centre plane of the scroll wheel and of the left/right split

# --- guide curves, traced on a curvature map of the scan and snapped to the seams below ---
# side view: (-z, y)
CREASE_THUMB = [(-61.5, -12.4), (-55, -10), (-48, -7.6), (-40, -4.7), (-32, -1.7), (-27, .4), (-23, 1.6), (-18, 3.6),
                (-12, 5.6), (-7, 7.5), (0, 10.2), (4, 11.8), (10, 13.5), (12.5, 14.4), (15, 15), (18, 16.6)]
PANEL = [(-13.5, -6.5), (-12.3, -4.6), (-8, -2.8), (0, .3), (8, 3.5), (15, 5.9), (19.5, 7.2), (23, 7.2), (27, 5.5), (33, 1.5),
         (39, -2.5), (43, -6), (44, -8.5), (42.5, -11), (37, -13.4), (30, -15.3), (20, -16.7), (8, -17), (-3, -16.9), (-6.6, -16.3),
         (-8.6, -14.5), (-11, -11)]
# (-z, y) of the two cap centres, and radius
GESTURE = (-18.3, -2.05), (-10, 1.1), 1.8
SIDE_PAIR = (-5.1, 3.2), (14.3, 10.2), 1.85
SIDE_SPLIT = 4.75, 6.75
# pinky view: (z, y)
CREASE_PINKY = [(21.5, -3.8), (24, -6), (28, -7.4), (36, -10.2), (44, -13.2), (50, -14.9), (54, -14.9), (58, -14)]
# front view: (x, y)
CREASE_FRONT = [(-36, -14.4), (-30, -14.8), (-20, -14.4), (-8, -13.6), (4, -12.8), (10, -12.1)]
# top view: (-x, z)
REAR_SEAM = [(-14.4, 9.9), (-13.6, 11.8), (-11, 13.6), (-5, 14.5), (0, 15.3), (5, 16.2), (10, 17.3), (15, 17.9), (20, 18.5),
             (25, 19.2), (32, 20), (38, 20.5)]
# corners of straight-sided outlines, rounded by rounded()
WHEEL_WELL = [(5.45, 25.6), (14.25, 25.2), (14.25, 44), (5.45, 44)]
MODE = [(6.3, 5), (13, 5.2), (13, 14.6), (6.3, 13.9)]
# bottom view: (x, z)
FEET = [[(-33.5, 32.6), (6.3, 28.4), (6.3, 46), (3, 47.2), (-8, 46.3), (-22, 43.3), (-30, 39.5), (-33.5, 35)],
        [(-36, -24), (-16, -27.2), (-14.3, -28.5), (-13.3, -32), (-9.3, -35), (-5.3, -32), (-3, -30), (6, -32), (6, -45), (3, -49),
         (-4, -50.6), (-14, -49.6), (-24, -45), (-31, -37), (-35, -29)],
        [(20, -3.2), (29, -2.9), (36.4, -18), (36.4, -22), (29.5, -30.2), (19.5, -31.2)]]

VIEWS = {'thumb': ((0, 0, -1), (0, 1, 0), (1, 0, 0)), 'pinky': ((0, 0, 1), (0, 1, 0), (-1, 0, 0)),
         'front': ((1, 0, 0), (0, 1, 0), (0, 0, 1)), 'top': ((-1, 0, 0), (0, 0, 1), (0, 1, 0))}

# name: sRGB colour, metallic, roughness
MATERIALS = {
    'shell': ('#4b4d50', 0, .56), 'button': ('#55575b', 0, .5), 'sideButton': ('#64666a', 0, .42), 'panel': ('#37383b', 0, .85),
    'wheel': ('#b9bbbf', 1, .3), 'base': ('#3c3d40', 0, .7), 'foot': ('#222224', 0, .5), 'seam': ('#0a0a0b', 0, .95)}
PARTS = {'control_0050': 'button', 'control_0051': 'button', 'control_0052': 'wheel', 'control_0053': 'sideButton',
         'control_0056': 'sideButton', 'control_00C3': 'sideButton', 'control_00C4': 'sideButton', 'control_01A0': 'panel',
         'thumbWheel': 'wheel', 'body': 'shell', 'base': 'base', 'feet': 'foot', 'seams': 'seam'}


def load(path):
    v, f = [], []
    for line in open(path, 'rb'):  # pymeshlab's OBJ reader breaks on decimals in some locales
        if line.startswith(b'v '):
            v.append(line.split()[1:4])
        elif line.startswith(b'f '):
            f.append([p.split(b'/')[0] for p in line.split()[1:4]])
    v, f = np.array(v, float), np.array(f, int) - 1
    v = np.c_[v[:, 0], v[:, 2], -v[:, 1]]
    v -= (v.min(0) + v.max(0)) / 2
    ms = pymeshlab.MeshSet()
    ms.add_mesh(pymeshlab.Mesh(v, f))
    ms.meshing_isotropic_explicit_remeshing(targetlen=pymeshlab.PureValue(.35), iterations=6, checksurfdist=False)
    m = ms.current_mesh()
    return m.vertex_matrix(), m.face_matrix().astype(int)


def adjacency(f, n):
    i, j = f.ravel(), f[:, [1, 2, 0]].ravel()
    a = sp.coo_matrix((np.ones(len(i)), (i, j)), (n, n)).tocsr()
    return ((a + a.T) > 0).astype(float)


def averaging(f, n, keep=0.):
    a = adjacency(f, n) + sp.eye(n) * max(keep, 1e-9)
    return sp.diags(1 / a.sum(1).A1) @ a


def fair(v, f, lam):
    """Bi-Laplacian smoothing: removes noise finer than ~0.35 * lam**.25 mm without shrinking curved surfaces."""
    lap = averaging(f, len(v)) - sp.eye(len(v))
    a = sp.eye(len(v)) + lam * (lap.T @ lap)
    out = []
    for k in range(3):
        x, info = cg(a, v[:, k], x0=v[:, k], rtol=1e-6, maxiter=5000)
        assert info == 0, 'smoothing did not converge'
        out.append(x)
    return np.stack(out, 1)


def normals(v, f):
    t = v[f]
    c = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])
    n = np.zeros_like(v)
    for k in range(3):
        np.add.at(n, f[:, k], c)
    return n / np.maximum(np.linalg.norm(n, axis=1), 1e-12)[:, None]


def curvature(v, f, n):
    """Cotangent mean curvature; negative in valleys."""
    w, i, j, area = [], [], [], np.zeros(len(v))
    for k in range(3):
        a, b, c = f[:, k], f[:, (k + 1) % 3], f[:, (k + 2) % 3]
        p, q = v[a] - v[c], v[b] - v[c]
        cr = np.maximum(np.linalg.norm(np.cross(p, q), axis=1), 1e-9)
        cot = (p * q).sum(1) / cr / 2
        w += [cot, cot]; i += [a, b]; j += [b, a]
        np.add.at(area, c, cr / 6)
    a = sp.coo_matrix((np.concatenate(w), (np.concatenate(i), np.concatenate(j))), (len(v),) * 2).tocsr()
    h = (((sp.diags(a.sum(1).A1) - a) @ v) * n).sum(1) / area / 2
    smooth = averaging(f, len(v), 1)
    return smooth @ (smooth @ (smooth @ h))


class View:
    """Orthographic lookup of the frontmost surface."""

    def __init__(self, name, v, n, h):
        r, u, w = (np.array(a, float) for a in VIEWS[name])
        k = n @ w > .03
        self.p, self.h, self.depth = v[k], h[k], v[k] @ w
        self.tree = cKDTree(np.c_[v[k] @ r, v[k] @ u])

    def at(self, q):
        d, i = self.tree.query(q, 12)
        z = self.depth[i]
        w = np.where((d < .8) & (z > z.max(-1, keepdims=True) - 1), 1 / (d + .05) ** 2, 0) + 1e-12
        w /= w.sum(-1, keepdims=True)
        return (w * self.h[i]).sum(-1), (w[..., None] * self.p[i]).sum(-2)


def snap(view, pts, closed=False, reach=.9, smooth=4):
    """Dense smooth curve through pts, moved sideways into the valley. Returns 2D and 3D points."""
    p = np.array(pts, float)
    if closed:
        p = np.r_[p, p[:1]]
    tck, _ = splprep(p.T, s=0, per=closed, k=3)
    fine = np.stack(splev(np.linspace(0, 1, 4000), tck), 1)
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(fine, axis=0), axis=1))]
    t = np.linspace(0, s[-1], int(s[-1] / .2), endpoint=not closed)
    c = np.stack([np.interp(t, s, fine[:, k]) for k in (0, 1)], 1)
    mode = 'wrap' if closed else 'nearest'
    offs = np.linspace(-reach, reach, 37)
    for _ in range(2):
        d = np.roll(c, -1, 0) - np.roll(c, 1, 0) if closed else np.gradient(c, axis=0)
        n = np.c_[-d[:, 1], d[:, 0]] / np.linalg.norm(d, axis=1)[:, None]
        h, _ = view.at(c[:, None] + n[:, None] * offs[None, :, None])
        h = gaussian_filter1d(h, smooth, axis=0, mode=mode) + .02 * (offs / reach) ** 2
        c = c + n * gaussian_filter1d(offs[h.argmin(1)], smooth, mode=mode)[:, None]
    c = gaussian_filter1d(c, 2, axis=0, mode=mode)
    return c, view.at(c)[1]


def rounded(corners, sigma):
    q = np.array(corners, float)
    q = np.r_[q, q[:1]]
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(q, axis=0), axis=1))]
    t = np.arange(0, s[-1], .1)
    return gaussian_filter1d(np.stack([np.interp(t, s, q[:, k]) for k in (0, 1)], 1), sigma / .1, axis=0, mode='wrap')


def polygon_sdf(poly, q):
    """Signed distance in 2D, negative inside."""
    a, b = poly, np.roll(poly, -1, 0)
    out = np.full(len(q), 99.)
    near = np.all((q > poly.min(0) - 3) & (q < poly.max(0) + 3), axis=1)
    for chunk in np.array_split(np.flatnonzero(near), max(1, near.sum() // 20000)):
        p = q[chunk][:, None]
        e = b - a
        t = np.clip(((p - a) * e).sum(-1) / np.maximum((e * e).sum(-1), 1e-12), 0, 1)
        d = np.linalg.norm(p - a - t[..., None] * e, axis=-1).min(1)
        x, y = p[..., 0], p[..., 1]
        cross = ((a[:, 1] > y) != (b[:, 1] > y)) & (x < e[:, 0] * (y - a[:, 1]) / np.where(e[:, 1] == 0, 1e-12, e[:, 1]) + a[:, 0])
        out[chunk] = np.where(cross.sum(1) % 2, -d, d)
    return out


def capsule_sdf(cap, q):
    a, b, r = np.array(cap[0]), np.array(cap[1]), cap[2]
    t = np.clip((q - a) @ (b - a) / ((b - a) @ (b - a)), 0, 1)
    return np.linalg.norm(q - a - t[:, None] * (b - a), axis=1) - r


class Cutter:
    """Mesh that is split exactly along zero lines of functions on its vertices."""

    def __init__(self, v, f):
        self.v, self.f, self.locked = v, f, np.zeros(len(v), bool)

    def cut(self, fn, gate=lambda v: np.ones(len(v), bool)):
        v, f = self.v, self.f
        phi, g = fn(v), gate(v)
        e = np.unique(np.sort(np.r_[f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]], 1), axis=0)
        e = e[g[e].all(1)]
        c = e[phi[e[:, 0]] * phi[e[:, 1]] < 0]
        # move vertices that almost touch the line onto it, to avoid slivers
        t = phi[c[:, 0]] / (phi[c[:, 0]] - phi[c[:, 1]])
        for i, j, s in ((c[:, 0], c[:, 1], t), (c[:, 1], c[:, 0], 1 - t)):
            k = (s < .2) & ~self.locked[i]
            u, first = np.unique(i[k], return_index=True)
            v[u] = v[i] [k][first] + s[k][first, None] * (v[j][k][first] - v[i][k][first])
            phi[u] = 0
        self.locked[phi == 0] |= g[phi == 0]
        c = c[phi[c[:, 0]] * phi[c[:, 1]] < 0]
        t = phi[c[:, 0]] / (phi[c[:, 0]] - phi[c[:, 1]])
        n = len(v)
        self.phi = np.r_[phi, np.zeros(len(c))]
        self.v = np.r_[v, v[c[:, 0]] + t[:, None] * (v[c[:, 1]] - v[c[:, 0]])]
        self.locked = np.r_[self.locked, np.ones(len(c), bool)]
        self.split(c, n)

    def split(self, c, n):
        f = self.f
        key = c[:, 0] * n + c[:, 1]
        order = np.argsort(key)
        def mid(a, b):
            k = np.minimum(a, b) * n + np.maximum(a, b)
            pos = np.minimum(np.searchsorted(key[order], k), len(key) - 1)
            return np.where(key[order][pos] == k, n + order[pos], -1)
        m = np.stack([mid(f[:, k], f[:, (k + 1) % 3]) for k in range(3)], 1)
        count = (m >= 0).sum(1)
        out = [f[count == 0]]
        for k in range(3):
            a, b, c_ = f[:, k], f[:, (k + 1) % 3], f[:, (k + 2) % 3]
            one = (count == 1) & (m[:, k] >= 0)
            x = m[one, k]
            out += [np.c_[a[one], x, c_[one]], np.c_[x, b[one], c_[one]]]
            two = (count == 2) & (m[:, k] < 0)  # edge ab uncut, cuts on bc and ca
            x, y = m[two, (k + 1) % 3], m[two, (k + 2) % 3]
            out += [np.c_[a[two], b[two], x], np.c_[a[two], x, y], np.c_[y, x, c_[two]]]
        assert count.max(initial=0) < 3
        self.f = np.concatenate(out)


def lathe(profile, teeth, depth, step=4):
    """Closed solid around the X axis. profile: (x, radius, knurl 0..1). Returns vertices and faces."""
    m = teeth * step
    ang = np.arange(m) * 2 * np.pi / m
    wave = np.array([0, 1, 1, 0])[np.arange(m) % step]
    v = np.concatenate([np.c_[np.full(m, x), (r - k * depth * wave) * np.cos(ang), (r - k * depth * wave) * np.sin(ang)] for x, r, k in profile])
    i = np.arange(m); j = (i + 1) % m
    f = []
    for a in range(len(profile) - 1):
        a0, b0 = a * m, (a + 1) * m
        f += [np.c_[a0 + i, a0 + j, b0 + i], np.c_[a0 + j, b0 + j, b0 + i]]
    f = np.concatenate(f)
    for ring, x in ((0, profile[0][0]), (len(profile) - 1, profile[-1][0])):
        v = np.r_[v, [[x, 0, 0]]]
        cap = np.c_[ring * m + j, ring * m + i, np.full(m, len(v) - 1)]
        f = np.r_[f, cap if ring == 0 else cap[:, ::-1]]
    return v, f


def crease_normals(v, f, angle=35):
    """Splits vertices so edges sharper than angle stay sharp."""
    t = v[f]
    fn = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])
    unit = fn / np.maximum(np.linalg.norm(fn, axis=1), 1e-12)[:, None]
    corner_v, corner_f = f.ravel(), np.repeat(np.arange(len(f)), 3)
    around = [[] for _ in v]
    for c, i in enumerate(corner_v):
        around[i].append(corner_f[c])
    n = np.zeros((len(corner_v), 3))
    for c, i in enumerate(corner_v):
        fs = np.array(around[i])
        n[c] = fn[fs[unit[fs] @ unit[corner_f[c]] > np.cos(np.radians(angle))]].sum(0)
    n /= np.maximum(np.linalg.norm(n, axis=1), 1e-12)[:, None]
    _, first, inv = np.unique(np.c_[corner_v, np.round(n, 3)], axis=0, return_index=True, return_inverse=True)
    return v[corner_v[first]], inv.reshape(-1, 3), n[first]


def build(path):
    raw, f = load(path)
    light = fair(raw, f, 10)
    n = normals(light, f)
    h = curvature(light, f, n)
    views = {k: View(k, light, n, h) for k in VIEWS}

    crease = np.concatenate([snap(views[k], c)[1] for k, c in
                             (('thumb', CREASE_THUMB), ('front', CREASE_FRONT), ('pinky', CREASE_PINKY))])[::4]
    height = RBFInterpolator(crease[:, [0, 2]], crease[:, 1], smoothing=.5)
    seam = snap(views['top'], REAR_SEAM, reach=.6, smooth=8)[0]
    seam = seam[np.r_[True, np.diff(np.maximum.accumulate(seam[:, 0])) > 0]]
    rear = PchipInterpolator(*seam.T)
    well, mode = rounded(WHEEL_WELL, .7), rounded(MODE, 1.1)
    feet = [rounded(p, 1) for p in FEET]
    panel = snap(views['thumb'], PANEL, True)[0]

    # heavy smoothing on flat areas, light smoothing around features, medium on the rippled panel
    mid = fair(raw, f, 3000)
    act = np.abs(light - mid).max(1)
    blur = averaging(f, len(raw), 1)
    for _ in range(30):
        act = np.maximum(blur @ act, act * .9)
    k = np.clip((act - .02) / .05, 0, 1)[:, None]
    v = fair(raw, f, 6000) * (1 - k) + light * k
    # the panel's ripples are ~0.01 mm deep in the scan, too weak to use: rebuild them around their scanned centre
    side_xy = np.c_[-v[:, 2], v[:, 1]]
    inside = np.clip((-polygon_sdf(panel, side_xy) - 1.5) / 3, 0, 1) * (v[:, 0] > 8) * (v[:, 1] > -20)
    origin = views['thumb'].at(np.array([RIPPLE_CENTRE], float))[1][0]
    rho = np.linalg.norm(v - origin, axis=1)
    fade = np.clip((rho - 2) / 4, 0, 1) * np.clip((30 - rho) / 14, 0, 1)
    v += (inside * fade * RIPPLE * np.cos(2 * np.pi * rho / RIPPLE_PERIOD))[:, None] * n

    # thumb roller: fit a cylinder to the scanned roller
    def thumb(v): return np.c_[-v[:, 2], v[:, 1]]
    def top(v): return np.c_[-v[:, 0], v[:, 2]]
    def above(v): return v[:, 1] - height(v[:, [0, 2]])
    axis0 = np.array([0, np.sin(np.radians(19.5)), -np.cos(np.radians(19.5))])
    s = v @ axis0
    pick = (v[:, 0] > 15.2) & (above(v) > 1) & (((s > -2) & (s < 5)) | ((s > 8) & (s < 15)))
    pts = v[pick]
    def cyl(p):
        a = np.array([p[0], p[1], -1]); a /= np.linalg.norm(a)
        c = np.array([p[2], p[3], 0])
        return a, c, p[4]
    def res(p):
        a, c, r = cyl(p)
        d = pts - c
        return np.linalg.norm(d - (d @ a)[:, None] * a, axis=1) - r
    fit = least_squares(res, [0, .354, 14, 16, 6], loss='soft_l1', f_scale=.05)
    axis, centre, roller_r = cyl(fit.x)
    s0, s1 = -3.75, 16.75
    print('roller radius', roller_r, 'axis', axis, 'rms', np.sqrt((res(fit.x) ** 2).mean()))
    # scroll wheel: circle through the two scanned rims
    w = light[(np.abs(np.abs(light[:, 0] - WHEEL_X) - 2.2) < .4) & (light[:, 2] > 27.5) & (light[:, 2] < 42.5) & (light[:, 1] > 2) & (n[:, 1] > .2)]
    cfit = least_squares(lambda p: np.hypot(w[:, 2] - p[0], w[:, 1] - p[1]) - p[2], [31, -3.4, 12.7], loss='soft_l1', f_scale=.05)
    wheel_c, wheel_r = np.array([WHEEL_X, cfit.x[1], cfit.x[0]]), cfit.x[2]
    print('wheel centre', wheel_c, 'radius', wheel_r, 'median error', np.median(np.abs(cfit.fun)))

    mesh = Cutter(v, f)
    along = lambda v: v @ axis
    zone = lambda v: (v[:, 0] > 14.4) & (v[:, 1] > 3) & (v[:, 2] < 14) & (v[:, 2] > -20)
    c14 = lambda v: v[:, 0] - 14.4
    rear_f = lambda v: v[:, 2] - rear(np.clip(-v[:, 0], seam[0, 0], seam[-1, 0]))
    side = lambda v: v[:, 0] > 8
    split_n = np.array(SIDE_PAIR[1]) - SIDE_PAIR[0]; split_n /= np.linalg.norm(split_n)
    split_f = lambda v: (thumb(v) - SIDE_SPLIT) @ split_n
    sdf = {'well': lambda v: polygon_sdf(well, top(v)), 'mode': lambda v: polygon_sdf(mode, top(v)),
           'panel': lambda v: polygon_sdf(panel, thumb(v)), 'gesture': lambda v: capsule_sdf(GESTURE, thumb(v)),
           'pair': lambda v: capsule_sdf(SIDE_PAIR, thumb(v)), 'foot': lambda v: np.minimum.reduce([polygon_sdf(p, v[:, [0, 2]]) for p in feet])}
    under = lambda v: v[:, 1] < -23
    upper = lambda v: v[:, 1] > -5
    mesh.cut(above, lambda v: v[:, 2] > -20)
    mesh.cut(c14, lambda v: (v[:, 1] > 10) & (v[:, 2] < 12) & (v[:, 2] > -13))
    mesh.cut(lambda v: along(v) - s0, lambda v: zone(v) | (np.abs(c14(v)) < 1e-6))
    mesh.cut(lambda v: along(v) - s1, lambda v: zone(v) | (np.abs(c14(v)) < 1e-6))
    mesh.cut(rear_f, lambda v: (v[:, 0] < 14.4 + 1e-6) & (v[:, 1] > -8))
    mesh.cut(lambda v: v[:, 0] - WHEEL_X, lambda v: v[:, 2] > 16)
    mesh.cut(sdf['well'], upper)
    mesh.cut(sdf['mode'], upper)
    mesh.cut(sdf['panel'], side)
    mesh.cut(sdf['gesture'], side)
    mesh.cut(sdf['pair'], side)
    mesh.cut(split_f, lambda v: side(v) & (capsule_sdf(SIDE_PAIR, thumb(v)) < 1e-6))
    mesh.cut(lambda v: v[:, 1] + 23.7)
    mesh.cut(sdf['foot'], under)

    def classify(c):
        label = np.full(len(c), 'body', dtype=object)
        shell = (above(c) > 0) & (c[:, 2] > -20)
        front = np.where(c[:, 0] > 14.4, along(c) < s0, rear_f(c) > 0)
        label[shell & front & (c[:, 0] > WHEEL_X)] = 'control_0050'
        label[shell & front & (c[:, 0] < WHEEL_X)] = 'control_0051'
        label[shell & (c[:, 0] > 14.4) & (along(c) > s0) & (along(c) < s1)] = 'rollerBed'
        label[upper(c) & (sdf['well'](c) < 0)] = 'well'
        label[upper(c) & (sdf['mode'](c) < 0)] = 'control_00C4'
        label[side(c) & (sdf['panel'](c) < 0) & (above(c) < 0) & (c[:, 1] > -20)] = 'control_01A0'
        label[side(c) & (sdf['gesture'](c) < 0)] = 'control_00C3'
        pair = side(c) & (sdf['pair'](c) < 0)
        label[pair & (split_f(c) < 0)] = 'control_0056'  # front of the pair: forward
        label[pair & (split_f(c) > 0)] = 'control_0053'  # rear of the pair: back
        low = c[:, 1] < -23.7
        label[low] = 'base'
        label[low & (sdf['foot'](c) < 0)] = 'feet'
        return label
    label = classify(mesh.v[mesh.f].mean(1))
    for name in np.unique(label):  # absorb stray islands, such as the sensor hole above the base plane
        idx = np.flatnonzero(label == name)
        fs = mesh.f[idx]
        _, comp = connected_components(adjacency(fs, len(mesh.v)), directed=False)
        size = np.bincount(comp[fs[:, 0]])
        if name not in ('base', 'feet'):
            stray = idx[comp[fs[:, 0]] != size.argmax()]
            if len(stray):
                print('absorbed', name, len(stray))
                label[stray] = 'base' if name == 'body' else 'body'
    clickable = {p for p in PARTS if p.startswith('control')} | {'rollerBed'}

    # border edges = shared by two labels, at least one of them a control
    e = np.sort(np.r_[mesh.f[:, [0, 1]], mesh.f[:, [1, 2]], mesh.f[:, [2, 0]]], 1)
    lab = np.tile(label, 3)
    order = np.lexsort(e.T)
    e, lab = e[order], lab[order]
    pair = (e[:-1] == e[1:]).all(1) & (lab[:-1] != lab[1:])
    pair &= np.isin(lab[:-1], list(clickable)) | np.isin(lab[1:], list(clickable))
    border = e[:-1][pair]
    a, b = mesh.v[border[:, 0]], mesh.v[border[:, 1]]
    dense = np.concatenate([a + (b - a) * t for t in np.linspace(0, 1, 9)])
    tree = cKDTree(dense)
    dist = lambda v: tree.query(v)[0]
    mesh.cut(lambda v: dist(v) - SEAM)
    v, f = mesh.v, mesh.f
    label = classify(v[f].mean(1))
    d = dist(v)
    strip = (mesh.phi[f] <= 0).all(1)
    sunk = v.copy()

    vn = normals(v, f)
    ids = lambda name: np.setdiff1d(f[label == name], f[label != name])
    # sink the scanned wheel and roller under the rebuilt ones
    i = ids('well')
    ring = v[np.unique(f[(label == 'control_0050') | (label == 'control_0051')])]
    near = ring[np.abs(polygon_sdf(well, top(ring)) - 2) < .8]
    basis = lambda p: np.c_[np.ones(len(p)), p[:, 0], p[:, 2], p[:, 0] ** 2, p[:, 2] ** 2]
    plane = np.linalg.lstsq(basis(near), near[:, 1], rcond=None)[0]
    deep = np.clip(-polygon_sdf(well, top(v[i])) * 4, .3, 3.5)
    sunk[i, 1] = np.minimum(v[i, 1], basis(v[i]) @ plane - deep)
    i = ids('rollerBed')
    rel = v[i] - centre
    ax = rel @ axis
    rad = rel - ax[:, None] * axis
    r = np.linalg.norm(rad, axis=1)
    edge = np.minimum(d[i] * 3, 1)
    sunk[i] = centre + ax[:, None] * axis + rad / r[:, None] * np.minimum(r, roller_r - .9 * edge)[:, None]

    strip &= ~np.isin(label, ['well', 'rollerBed'])
    dark = strip | np.isin(label, ['well', 'rollerBed'])
    on = np.setdiff1d(np.unique(border), [])
    sunk[on] -= vn[on] * SEAM_DEPTH
    label[dark] = 'seams'

    smooth_f = f[~dark]
    vn = normals(v, smooth_f)
    avg = averaging(smooth_f, len(v), 2)
    for _ in range(4):
        vn = avg @ vn
    dark_n = normals(sunk, f[dark])

    parts = {}
    for name in PARTS:
        if name in ('control_0052', 'thumbWheel'):
            continue
        fs = f[label == name]
        assert len(fs), name
        used, inv = np.unique(fs, return_inverse=True)
        p = sunk[used].astype(np.float32)
        nrm = (dark_n if name == 'seams' else vn)[used]
        idx = inv.astype(np.uint32).ravel()
        out = np.zeros_like(idx)
        extent = float((p.max(0) - p.min(0)).max())
        fine = .006 if name == 'control_01A0' else .012
        count = simplify(out, idx, p, target_index_count=0, target_error=fine / extent, options=SIMPLIFY_LOCK_BORDER)
        keep, inv = np.unique(out[:count], return_inverse=True)
        parts[name] = p[keep], inv.reshape(-1, 3), nrm[keep], None

    # rebuilt wheel and roller, both knurled, modelled around X then placed
    def bevelled(x0, x1, r, k, c=.35):
        return [(x0, r - c, 0), (x0 + c, r, 0), (x0 + c + .05, r, k), (x1 - c - .05, r, k), (x1 - c, r, 0), (x1, r - c, 0)]
    half = 3.7
    prof = bevelled(-half, -.95, wheel_r, 1) + bevelled(-.95, .95, wheel_r - .55, 0, .1)[1:-1] + bevelled(.95, half, wheel_r, 1)
    prof = [(-half, 6, 0)] + prof + [(half, 6, 0)]
    wv, wf = lathe(prof, 110, .22)
    wv, wf, wn = crease_normals(wv, wf)
    parts['control_0052'] = wv, wf, wn, wheel_c

    length = s1 - s0 - .5
    lo, hi = -length / 2, length / 2
    prof = bevelled(lo, -.55, roller_r, 1, .25) + bevelled(-.55, .55, roller_r - .35, 0, .1)[1:-1] + bevelled(.55, hi, roller_r, 1, .25)
    rv, rf = lathe(prof, 72, .16)
    y = np.cross([1, 0, 0], axis); y /= np.linalg.norm(y)
    rot = np.stack([axis, y, np.cross(axis, y)])
    rv, rf, rn = crease_normals(rv @ rot, rf)
    middle = centre + axis * ((s0 + s1) / 2 - centre @ axis)
    parts['thumbWheel'] = rv, rf, rn, middle
    return parts


def write(parts, out):
    layer = out.removesuffix('.usdz') + '.usdc'
    stage = Usd.Stage.CreateNew(layer)
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(stage, 1)
    root = UsdGeom.Xform.Define(stage, '/MXMaster4')
    stage.SetDefaultPrim(root.GetPrim())
    root.GetPrim().SetCustomDataByKey('credit', '"Logitech MX Master 4 3D Scan" by Noah, printables.com/model/1750909, CC BY-NC 4.0, modified')
    for name, (colour, metallic, rough) in MATERIALS.items():
        mat = UsdShade.Material.Define(stage, f'/MXMaster4/Materials/{name}')
        sh = UsdShade.Shader.Define(stage, f'/MXMaster4/Materials/{name}/surface')
        sh.CreateIdAttr('UsdPreviewSurface')
        srgb = np.array([int(colour[i:i + 2], 16) / 255 for i in (1, 3, 5)])
        linear = np.where(srgb <= .04045, srgb / 12.92, ((srgb + .055) / 1.055) ** 2.4)
        sh.CreateInput('diffuseColor', Sdf.ValueTypeNames.Color3f).Set(Gf.Vec3f(*map(float, linear)))
        sh.CreateInput('metallic', Sdf.ValueTypeNames.Float).Set(metallic)
        sh.CreateInput('roughness', Sdf.ValueTypeNames.Float).Set(rough)
        mat.CreateSurfaceOutput().ConnectToSource(sh.ConnectableAPI(), 'surface')
    total = 0
    for name, material in PARTS.items():
        v, f, n, pivot = parts[name]
        n = n / np.maximum(np.linalg.norm(n, axis=1), 1e-12)[:, None]
        m = UsdGeom.Mesh.Define(stage, f'/MXMaster4/{name}')
        pts = (np.asarray(v) / 1000).astype(np.float32)
        m.CreatePointsAttr(pts)
        m.CreateNormalsAttr(n.astype(np.float32))
        m.SetNormalsInterpolation('vertex')
        m.CreateFaceVertexIndicesAttr(f.ravel().astype(np.int32))
        m.CreateFaceVertexCountsAttr(np.full(len(f), 3, np.int32))
        m.CreateSubdivisionSchemeAttr('none')
        m.CreateExtentAttr(np.stack([pts.min(0), pts.max(0)]))
        if pivot is not None:
            m.AddTranslateOp().Set(Gf.Vec3d(*map(float, pivot / 1000)))
        UsdShade.MaterialBindingAPI.Apply(m.GetPrim()).Bind(UsdShade.Material.Get(stage, f'/MXMaster4/Materials/{material}'))
        print(f'{name:14}{len(f):8}')
        total += len(f)
    print('triangles', total)
    stage.Save()
    assert UsdUtils.CreateNewUsdzPackage(layer, out)


if __name__ == '__main__':
    write(build(sys.argv[1]), sys.argv[2])
